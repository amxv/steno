"""Run after 'just release' on macOS. Uses a temporary home, a folder that stands in for /Applications and a
local release fixture. The updates start from the published 0.6.0 and its own updater, fetched once with gh."""
import atexit
import hashlib
import itertools
import json
import os
from pathlib import Path
import plistlib
import shlex
import shutil
import subprocess
import tempfile
import time


ROOT = Path(__file__).resolve().parents[2]
INSTALLER = ROOT / "docs/public/install.sh"
ARCHIVE = ROOT / ".build/release/steno-macos-arm64.zip"
BUILT = ROOT / ".build/steno.app"
VERSION = plistlib.loads((BUILT / "Contents/Info.plist").read_bytes())["CFBundleShortVersionString"]
LABEL = "com.amxv.steno.update"
HELPER = "Contents/Resources/install.sh"
# The last release that installed to /Applications.
PUBLISHED = "0.6.0"
PUBLISHED_SHA256 = "1ca6dcba8e454a5f6cb0292b1cfe8b9e8ef682a43dc62b75d2eacebbf4ade181"
# The release that follows, made from this build.
NEXT = "0.99.0"


def read_version(app):
    return plistlib.loads((app / "Contents/Info.plist").read_bytes())["CFBundleShortVersionString"]


def set_version(app, version):
    """Simulate another release, signed by the same local packaging identity."""
    info = app / "Contents/Info.plist"
    data = plistlib.loads(info.read_bytes())
    data["CFBundleShortVersionString"] = version
    info.write_bytes(plistlib.dumps(data))
    subprocess.run([ROOT / "scripts/sign.sh", app], check=True)


def copy(source, target):
    target.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(["cp", "-Rc", source, target], check=True)


def published(scratch):
    folder = ROOT / ".build/published" / PUBLISHED
    archive = folder / ARCHIVE.name
    if not archive.exists():
        folder.mkdir(parents=True, exist_ok=True)
        subprocess.run(["gh", "release", "download", "v" + PUBLISHED, "-R", "amxv/steno", "-p", ARCHIVE.name, "-D", folder], check=True)
    assert hashlib.sha256(archive.read_bytes()).hexdigest() == PUBLISHED_SHA256
    subprocess.run(["ditto", "-x", "-k", archive, scratch], check=True)
    return scratch / "steno.app"


def next_release(scratch):
    app = scratch / "steno.app"
    copy(BUILT, app)
    set_version(app, NEXT)
    subprocess.run(["ditto", "-c", "-k", "--keepParent", app, scratch / ARCHIVE.name], check=True)
    return app, scratch / ARCHIVE.name


class Sandbox:
    def __init__(self, scratch, archive=ARCHIVE, version=VERSION, applications=None):
        scratch = scratch / "test & folder"
        scratch.mkdir()
        self.scratch = scratch
        # As with the real ones, the path of the old folder ends the path of the new one.
        self.applications = applications or scratch / "Applications"
        self.applications.mkdir(exist_ok=True)
        self.home = Path(f"{scratch}/home{self.applications.parent}")
        self.home.mkdir(parents=True)
        self.app = self.home / "Applications/steno.app"
        self.old = self.applications / "steno.app"
        self.legacy = self.home / ".local/bin/steno.app"
        self.helper = self.app / HELPER
        self.command = self.home / ".local/bin/steno"
        self.plist = self.home / f"Library/LaunchAgents/{LABEL}.plist"
        self.mocks = scratch / "bin"
        self.mocks.mkdir()
        self.metadata = scratch / "release.json"
        self.downloaded = scratch / "downloads"
        # The mocked launchd keeps the loaded job's helper path here.
        self.agent_state = scratch / "loaded"
        self.opened = scratch / "opened"
        self.serve(archive, version)
        self.env = dict(os.environ, HOME=str(self.home), STENO_APPLICATIONS_DIR=str(self.applications),
                        PATH=f"{self.mocks}:/usr/bin:/bin:/usr/sbin:/sbin")
        for name in ("STENO_UPDATE_INTERVAL", "STENO_COMMAND_DIR", "STENO_BUNDLE_ID"):
            self.env.pop(name, None)
        self.processes = []

        # Mock only the network, app launch and launchd registration.
        self.mock("curl", f"""
case "${{@: -3:1}}" in
    https://api.github.com/repos/amxv/steno/releases/latest)
        [[ -z "${{PRIVATE:-}}" && -z "${{OFFLINE:-}}" ]] && cp {q(self.metadata)} "${{@: -1}}";;
    https://github.com/amxv/steno/releases/download/v*/{ARCHIVE.name})
        echo asset >> {q(self.downloaded)}
        cp {q(archive)} "${{@: -1}}";;
    *) exit 2;;
esac""")
        self.mock("gh", f"""
[[ -z "${{OFFLINE:-}}" ]] || exit 1
case "${{@: -1}}" in
    repos/amxv/steno/releases/latest) cat {q(self.metadata)};;
    repos/amxv/steno/releases/assets/123) cat {q(archive)};;
    *) exit 2;;
esac""")
        self.mock("open", '[[ "$1" == -g && -d "$2" ]]')
        self.mock("launchctl", f"""
case "$1" in
    print) test -f {q(self.agent_state)}; printf 'arguments = {{\\n\\t\\t/bin/bash\\n\\t\\t%s\\n\\t\\t--update\\n}}\\n' "$(cat {q(self.agent_state)})";;
    enable|disable) exit 0;;
    bootstrap) test ! -f {q(self.agent_state)}; plutil -extract ProgramArguments.1 raw "$3" > {q(self.agent_state)};;
    bootout) /bin/rm {q(self.agent_state)};;
    *) exit 2;;
esac""")

    def serve(self, archive, version):
        asset = {"name": ARCHIVE.name, "id": 123, "digest": "sha256:" + hashlib.sha256(archive.read_bytes()).hexdigest()}
        self.release = {"tag_name": "v" + version, "draft": False, "prerelease": False, "assets": [asset]}
        self.metadata.write_text(json.dumps(self.release))

    def mock(self, name, script):
        path = self.mocks / name
        path.write_text("#!/bin/bash\nset -eu\n" + script + "\n")
        path.chmod(0o755)

    def run(self, *args, script=INSTALLER, expect_success=True):
        result = subprocess.run(["/bin/bash", script, *args], env=self.env, capture_output=True, text=True)
        assert (result.returncode == 0) == expect_success, (args, result.returncode, result.stdout, result.stderr)
        return result.stdout + result.stderr

    def install_old(self, bundle, place=None, loaded=True):
        """An install at an old place, with its command and its update job, on an interval the user chose."""
        place = place or self.old
        copy(bundle, place)
        subprocess.run([place / "Contents/MacOS/steno", "--install-command"], env=self.env, check=True, capture_output=True)
        assert self.command_leads_to(place)
        self.plist.parent.mkdir(parents=True, exist_ok=True)
        self.plist.write_bytes(plistlib.dumps({
            "Label": LABEL, "ProgramArguments": ["/bin/bash", str(place / HELPER), "--update"], "StartInterval": 43200}))
        if loaded:
            self.agent_state.write_text(str(place / HELPER) + "\n")
        self.settings = self.home / "Library/Application Support/steno/settings.json"
        self.settings.parent.mkdir(parents=True, exist_ok=True)
        self.settings.write_text("the user's")

    def command_leads_to(self, app):
        return shlex.quote(str(app / "Contents/MacOS/steno")) in self.command.read_text()

    def run_job(self):
        """What launchd does with the loaded job."""
        return self.run("--update", script=self.agent_state.read_text().strip())

    def log_in(self):
        """launchd loads the saved job."""
        self.agent_state.write_text(self.job()["ProgramArguments"][1] + "\n")

    def job(self):
        return plistlib.loads(self.plist.read_bytes())

    def start(self, app):
        """The real binary, waiting. This command reads nothing of the user's, and no test lets it finish."""
        process = subprocess.Popen([app / "Contents/MacOS/steno", "--probe-focus", "--delay", "36000"])
        self.processes.append(process)
        atexit.register(process.kill)
        time.sleep(0.5)
        assert recognized(process)
        return process

    def kept(self):
        """Replaced bundles that something still runs from."""
        return [p for folder in (self.app.parent, self.applications) if folder.exists() for p in folder.glob(".steno-replaced-*")]

    def leftovers(self):
        places = [self.app, self.old, self.legacy]
        return [p for place in places if place.parent.exists() for p in place.parent.iterdir()
                if p not in (self.app, self.command, *self.kept())]

    def check_moved(self, version, link=None, kept=0):
        """Everything points at ~/Applications. Only the link stays while something runs from the old place."""
        assert len(self.kept()) == kept, self.kept()
        assert self.app.is_dir() and not self.app.is_symlink() and read_version(self.app) == version
        assert self.leftovers() == ([link] if link else []), self.leftovers()
        if link:
            assert os.readlink(link) == str(self.app)
        assert self.command_leads_to(self.app)
        assert self.job()["ProgramArguments"] == ["/bin/bash", str(self.helper), "--update"] and self.job()["StartInterval"] == 43200
        assert self.settings.read_text() == "the user's"

    def close(self):
        for process in self.processes:
            process.kill()
            process.wait()


def q(path):
    return shlex.quote(str(path))


def recognized(process):
    """Whether macOS can tell which app this is. Once its files are deleted it can't, and gives it silence instead
    of the microphone, which no test without the user's microphone would notice."""
    return subprocess.run(["codesign", "--verify", f"+{process.pid}"], capture_output=True).returncode == 0


def foreign(app):
    (app / "Contents").mkdir(parents=True)
    (app / "Contents/Info.plist").write_bytes(plistlib.dumps({"CFBundleIdentifier": "com.example.steno"}))


def snapshot(folder):
    return sorted((str(p), p.lstat().st_ino, p.lstat().st_mtime_ns) for p in folder.rglob("*"))


def test_install(scratch):
    box = Sandbox(scratch)
    app, helper = box.app, box.helper
    box.run("--check")
    assert not app.parent.exists() and not box.downloaded.exists()
    box.run("--update")
    box.run("--move")
    assert not app.parent.exists()
    box.run()
    assert app.parent.stat().st_mode & 0o777 == 0o700
    job = box.job()
    assert job["StartCalendarInterval"] == {"Hour": 12, "Minute": 0}
    assert job["ProgramArguments"] == ["/bin/bash", str(helper), "--update"]
    assert box.agent_state.read_text().strip() == str(helper) and helper.read_bytes() == INSTALLER.read_bytes()
    assert box.downloaded.read_text() == "asset\n" and box.command_leads_to(app)
    assert not box.leftovers() and not list(box.applications.iterdir())
    box.metadata.write_text(json.dumps(dict(box.release, tag_name="v0.0.0")))
    box.run("--update", script=helper)
    assert box.downloaded.read_text() == "asset\n"
    box.metadata.write_text(json.dumps(box.release))
    box.run("--update", script=helper)
    assert box.downloaded.read_text() == "asset\n"

    set_version(app, "0.0.1")
    inode = app.stat().st_ino
    box.metadata.write_text(json.dumps(dict(box.release, assets=[])))
    box.run("--update", expect_success=False)
    asset = box.release["assets"][0]
    box.metadata.write_text(json.dumps(dict(box.release, assets=[dict(asset, digest="sha256:" + "0" * 64)])))
    box.run("--update", expect_success=False)
    assert app.stat().st_ino == inode

    box.metadata.write_text(json.dumps(box.release))
    box.env["PRIVATE"] = "1"
    box.run("--update", script=helper)
    assert app.stat().st_ino != inode and read_version(app) == VERSION
    box.env["STENO_UPDATE_INTERVAL"] = "43200"
    box.run()
    assert box.job()["StartInterval"] == 43200
    box.run("--disable-updates", script=helper)
    assert not box.plist.exists() and not box.agent_state.exists()

    # Without write access to the folder, fail before changing anything.
    shutil.rmtree(app)
    app.parent.chmod(0o555)
    try:
        output = box.run(expect_success=False)
    finally:
        app.parent.chmod(0o755)
    assert "can't write to" in output and not app.exists()

    print("Verified a new install, scheduled job, equal-version skip, failed update preservation, private upgrade, a "
          "repeated install, opt-out and the unwritable folder error.")


def test_too_old(scratch, old, old_archive):
    """The website can have this installer before GitHub has the release. An older one couldn't update itself there."""
    box = Sandbox(scratch, old_archive, PUBLISHED)
    assert "older than this installer" in box.run(expect_success=False)
    assert not box.app.exists() and not box.plist.exists()
    print("Verified that the installer refuses a release that belongs in /Applications.")


def test_published_update(scratch, old, new, archive):
    """0.6.0 updates with its own updater, and the next run of its job moves steno, open or closed."""
    for is_open in (False, True):
        folder = scratch / str(is_open)
        folder.mkdir()
        box = Sandbox(folder, archive, NEXT)
        try:
            box.install_old(old)
            running = box.start(box.old) if is_open else None
            assert (box.old / HELPER).read_bytes() != INSTALLER.read_bytes()
            box.run_job()
            assert read_version(box.old) == NEXT and not box.app.exists() and box.downloaded.read_text() == "asset\n"
            assert box.leftovers() == [box.old]
            kept = 1 if is_open else 0
            assert len(box.kept()) == kept and (not is_open or recognized(running))

            bundle = box.old.stat().st_ino
            assert "Moved steno" in box.run_job()
            # The same folder on disk, which bookmarks such as the Dock's follow.
            assert box.app.stat().st_ino == bundle
            # The loaded job still uses the old path.
            box.check_moved(NEXT, link=box.old, kept=kept)
            assert box.agent_state.read_text().strip() == str(box.old / HELPER)
            box.run_job()
            box.check_moved(NEXT, link=box.old, kept=kept)

            box.log_in()
            box.run_job()
            if is_open:
                box.check_moved(NEXT, link=box.old, kept=1)
                assert recognized(running)
                running.kill()
                running.wait()
                box.run_job()
            box.check_moved(NEXT)
            assert box.downloaded.read_text() == "asset\n"

            # The next release arrives as before.
            set_version(box.app, "0.98.0")
            running = box.start(box.app) if is_open else None
            box.run_job()
            box.check_moved(NEXT, kept=kept)
            assert box.downloaded.read_text() == "asset\n" * 2
            if is_open:
                box.run_job()
                assert recognized(running) and len(box.kept()) == 1
                running.kill()
                running.wait()
                box.run_job()
                box.check_moved(NEXT)
        finally:
            box.close()
    print("Verified the published 0.6.0 updating with its own updater and moving, with steno closed and open.")


def test_open_after_update(scratch, new):
    """steno runs --move when it opens. That reloads the job, and leaves updates off if they were off."""
    box = Sandbox(scratch)
    box.install_old(new)
    box.run("--move", script=box.old / HELPER)
    box.check_moved(NEXT)
    assert box.agent_state.read_text().strip() == str(box.helper)
    before = snapshot(box.home / "Applications/steno.app")
    box.run("--move", script=box.helper)
    assert snapshot(box.home / "Applications/steno.app") == before

    for path in (box.plist, box.agent_state, box.command):
        path.unlink()
    box.app.rename(box.old)
    running = box.start(box.old)
    try:
        box.run("--move", script=box.old / HELPER)
        assert box.old.is_symlink() and read_version(box.app) == NEXT
        assert recognized(running) and not box.kept()
        running.kill()
        running.wait()
        box.run("--move", script=box.helper)
    finally:
        box.close()
    assert not box.leftovers() and not box.plist.exists() and not box.agent_state.exists() and not box.command.exists()
    print("Verified the move when steno opens, with updates on, and off with the command removed.")


def test_website_install(scratch, old, archive):
    """The website installer replaces 0.6.0. Until the new release is there, nothing changes."""
    box = Sandbox(scratch, archive, NEXT)
    try:
        box.install_old(old)
        running = box.start(box.old)
        before = snapshot(box.applications)
        box.env["OFFLINE"] = "1"
        box.run(expect_success=False)
        assert snapshot(box.applications) == before and not box.leftovers()[1:] and not box.app.exists()
        assert box.command_leads_to(box.old) and box.job()["ProgramArguments"][1] == str(box.old / HELPER)
        del box.env["OFFLINE"]

        box.env["STENO_UPDATE_INTERVAL"] = "43200"
        box.run()
        assert box.agent_state.read_text().strip() == str(box.helper)
        box.check_moved(NEXT, link=box.old, kept=1)
        assert recognized(running)
        running.kill()
        running.wait()
        box.run()
        box.check_moved(NEXT)

        # An update that was cut short can leave the bundle of an open steno in its stage.
        stage = box.app.parent / ".steno-release.cut"
        copy(old, stage / "steno.app")
        running = box.start(stage / "steno.app")
        box.run_job()
        assert recognized(running)
        running.kill()
        running.wait()
        box.run_job()
        box.check_moved(NEXT)
    finally:
        box.close()
    print("Verified the website installer replacing 0.6.0 in /Applications.")


def test_local_bin(scratch, new):
    """An install from before 0.3 updates itself in ~/.local/bin and moves from there."""
    box = Sandbox(scratch)
    box.install_old(new, box.legacy)
    box.run_job()
    box.check_moved(NEXT, link=box.legacy)
    box.log_in()
    box.run_job()
    box.check_moved(NEXT)

    # The move to /Applications in 0.3 left a link, because its job was still loaded from ~/.local/bin.
    box.app.rename(box.old)
    box.legacy.symlink_to(box.old)
    box.agent_state.write_text(str(box.legacy / HELPER) + "\n")
    box.run_job()
    box.check_moved(NEXT, link=box.legacy)
    box.run("--move", script=box.helper)
    box.check_moved(NEXT)

    # One at each place.
    box.app.rename(box.old)
    copy(new, box.legacy)
    box.log_in()
    box.run("--update", script=box.old / HELPER)
    box.check_moved(NEXT)
    print("Verified moving from ~/.local/bin, also half way through the earlier move.")


def test_left_alone(scratch, new):
    # A different app in ~/Applications.
    box = Sandbox(scratch)
    box.install_old(new)
    foreign(box.app)
    before = snapshot(box.scratch / "Applications") + snapshot(box.app)
    for arguments, script in ((["--check"], box.old / HELPER), (["--update"], box.old / HELPER), (["--move"], box.old / HELPER), ([], INSTALLER)):
        assert "Something else is at" in box.run(*arguments, script=script, expect_success=False)
    assert snapshot(box.scratch / "Applications") + snapshot(box.app) == before
    assert box.command_leads_to(box.old)
    shutil.rmtree(box.app)

    # An old copy this account can't remove. steno moves without it, and takes it away once it can.
    box.applications.chmod(0o555)
    try:
        assert "can't remove the old copy" in box.run("--move", script=box.old / HELPER)
        assert read_version(box.app) == read_version(box.old) == NEXT and box.command_leads_to(box.app)
        assert box.agent_state.read_text().strip() == box.job()["ProgramArguments"][1] == str(box.helper)
        assert "can't remove the old copy" in box.run_job()
    finally:
        box.applications.chmod(0o755)
    box.run_job()
    box.check_moved(NEXT)

    # A different app in /Applications.
    foreign(box.old)
    before = snapshot(box.applications)
    assert "is not steno" in box.run_job()
    assert "is not steno" in box.run()
    assert snapshot(box.applications) == before
    shutil.rmtree(box.old)

    # ~/Applications as a link to /Applications: the old place is the new one.
    shutil.rmtree(box.app.parent)
    copy(new, box.old)
    box.app.parent.symlink_to(box.applications)
    before = snapshot(box.applications)
    box.run("--move", script=box.old / HELPER)
    box.run("--update", script=box.old / HELPER)
    assert [entry[:2] for entry in snapshot(box.applications)] == [entry[:2] for entry in before]
    print("Verified leaving another app, an old copy that can't be removed and a linked ~/Applications alone.")


def test_other_volume(scratch, new):
    """Home folders can be on another disk, where one swap can't reach."""
    image, volume = scratch / "disk.sparseimage", scratch / "volume"
    volume.mkdir()
    subprocess.run(["hdiutil", "create", "-quiet", "-size", "60m", "-type", "SPARSE", "-fs", "APFS", "-volname", "steno test", image], check=True)
    subprocess.run(["hdiutil", "attach", "-quiet", "-nobrowse", "-owners", "on", "-mountpoint", volume, image], check=True)
    try:
        box = Sandbox(scratch, applications=volume / "Applications")
        box.install_old(new)
        box.run("--move", script=box.old / HELPER)
        box.check_moved(NEXT)
        subprocess.run(["codesign", "--verify", "--strict", "--deep", box.app], check=True)
    finally:
        subprocess.run(["hdiutil", "detach", "-quiet", "-force", volume], check=True)
    print("Verified moving to a home folder on another volume.")


def test_interrupted(scratch, old, new, archive):
    """Kill the script before every single command it runs. steno and its job always work, an open one stays
    recognized, and the next run finishes."""
    older = scratch / "older/steno.app"
    copy(new, older)
    set_version(older, "0.98.0")
    stop = scratch / "stop.sh"
    stop.write_text('unset BASH_ENV\nset -T\nsteps=0\ntrap \'if (( ++steps == STOP )); then kill -9 $$; fi\' DEBUG\n')
    cases = {"the update": (new, ["--update"], None), "opening steno": (new, ["--move"], None), "the website installer": (old, [], INSTALLER),
             "updating an open steno": (older, ["--update"], None)}
    counts = []
    for name, (bundle, arguments, script) in cases.items():
        folder = scratch / name
        folder.mkdir()
        box = Sandbox(folder, archive, NEXT)
        box.env["STENO_UPDATE_INTERVAL"] = "43200"
        for step in itertools.count(1):
            for path in (box.home, box.applications):
                shutil.rmtree(path)
                path.mkdir(parents=True)
            box.agent_state.unlink(missing_ok=True)
            is_open = bundle is older
            place = box.app if is_open else box.old
            box.install_old(bundle, place)
            running = box.start(place) if is_open else None
            env = dict(box.env, BASH_ENV=str(stop), STOP=str(step))
            done = subprocess.run(["/bin/bash", script or place / HELPER, *arguments], env=env, capture_output=True, text=True)
            assert done.returncode in (0, -9), (name, step, done)
            where = (name, step, done.stdout, done.stderr)
            if is_open:
                assert recognized(running), where
                running.kill()
                running.wait()
            # Whatever was cut short, the app, the command and the job lead to a working steno.
            place = box.app if (box.app / "Contents").exists() else box.old
            version = subprocess.run([place / "Contents/MacOS/steno", "--version"], capture_output=True, text=True)
            assert version.returncode == 0, where
            assert subprocess.run([box.command, "--version"], env=box.env, capture_output=True).returncode == 0, where
            helper = box.agent_state.read_text().strip() if box.agent_state.exists() else box.job()["ProgramArguments"][1]
            assert Path(helper).is_file() and Path(box.job()["ProgramArguments"][1]).is_file(), where
            # A place in the Dock or the login item still finds it.
            assert (box.old / "Contents").exists() or (box.app / "Contents").exists(), where
            if done.returncode == 0:
                break
            if script:
                box.run()
            else:
                # The job that moves steno was loaded from the old place, so its link goes after the next login.
                for _ in range(2):
                    box.log_in()
                    box.run_job()
            box.check_moved(NEXT)
        counts.append(f"{name} at {step - 1} points")
    print("Verified interrupting " + ", ".join(counts) + ".")


def test_development_install(scratch, old):
    """just install replaces the bundle, takes over from the 0.6.0 that runs in /Applications and relaunches."""
    box = Sandbox(scratch)
    repo = scratch / "repo"
    (repo / "scripts").mkdir(parents=True)
    shutil.copy(ROOT / "scripts/install.sh", repo / "scripts/install.sh")
    # Stand in for the Swift build with the bundle from 'just release'.
    (repo / "scripts/build.sh").write_text(f'#!/bin/bash\nset -eu\n[[ -z "${{BROKEN:-}}" ]] || exit 1\nditto {q(BUILT)} "$1"\n')
    (repo / "scripts/build.sh").chmod(0o755)
    attempts = scratch / "open-attempts"
    listed = scratch / "listed"
    # LaunchServices lists the old process briefly after it exits, and the first open fails with -600.
    box.mock("lsappinfo", f'n=$(cat {q(listed)} 2>/dev/null || echo 0); echo $((n + 1)) > {q(listed)}; '
                          f'(( n >= 3 )) || echo ASN')
    box.mock("open", f"""
[[ "$1 $2" == "-n -g" && -d "$3" ]] || exit 1
echo attempt >> {q(attempts)}
[[ $(wc -l < {q(attempts)}) -gt 1 ]] || {{ echo "error -600" >&2; exit 1; }}
nohup /bin/bash -c 'exec -a "$1/Contents/MacOS/steno" sleep 60' _ "$3" >/dev/null 2>&1 &
echo $! > {q(box.opened)}""")
    box.install_old(old)
    running = box.start(box.old)
    script = repo / "scripts/install.sh"
    try:
        # A failed build leaves everything as it was.
        box.env["BROKEN"] = "1"
        box.run(script=script, expect_success=False)
        assert running.poll() is None and read_version(box.old) == PUBLISHED and not list(box.app.parent.iterdir())
        del box.env["BROKEN"]
        foreign(box.app)
        assert "Something else is at" in box.run(script=script, expect_success=False)
        shutil.rmtree(box.app)

        output = box.run(script=script)
        assert running.poll() is not None, "the old app was not stopped"
        assert "Relaunched steno " + VERSION in output, output
        assert attempts.read_text().count("attempt") == 2 and int(listed.read_text()) >= 4
        assert box.agent_state.read_text().strip() == str(box.helper)
        # The new steno takes the link away when it opens.
        box.check_moved(VERSION, link=box.old, kept=1)
        box.run("--move", script=box.helper)
        box.check_moved(VERSION)

        # A second install stops the relaunched app and starts the new build.
        first = int(box.opened.read_text())
        box.run(script=script)
        second = int(box.opened.read_text())
        assert first != second and subprocess.run(["kill", "-0", str(first)], capture_output=True).returncode != 0
        box.check_moved(VERSION)
    finally:
        if box.opened.exists():
            subprocess.run(["kill", box.opened.read_text().strip()], capture_output=True)
        box.close()
    print("Verified just install taking over from 0.6.0 in /Applications and relaunching after -600.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as directory:
        for name in ("published", "next"):
            (Path(directory) / name).mkdir()
        old = published(Path(directory) / "published")
        new, archive = next_release(Path(directory) / "next")
        old_archive = ROOT / ".build/published" / PUBLISHED / ARCHIVE.name
        for test, arguments in ((test_install, ()), (test_too_old, (old, old_archive)), (test_published_update, (old, new, archive)),
                                (test_open_after_update, (new,)), (test_website_install, (old, archive)), (test_local_bin, (new,)),
                                (test_left_alone, (new,)), (test_other_volume, (new,)), (test_development_install, (old,)),
                                (test_interrupted, (old, new, archive))):
            with tempfile.TemporaryDirectory() as scratch:
                test(Path(scratch).resolve(), *arguments)
