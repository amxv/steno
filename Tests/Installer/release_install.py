"""Run after 'just release' on macOS. Uses a temporary home, Applications folder and a local release fixture."""
import hashlib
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


def read_version(app):
    return plistlib.loads((app / "Contents/Info.plist").read_bytes())["CFBundleShortVersionString"]


def set_version(app, version):
    """Simulate another release, signed by the same local packaging identity."""
    info = app / "Contents/Info.plist"
    data = plistlib.loads(info.read_bytes())
    data["CFBundleShortVersionString"] = version
    info.write_bytes(plistlib.dumps(data))
    subprocess.run([ROOT / "scripts/sign.sh", app], check=True)


class Sandbox:
    def __init__(self, scratch):
        self.home = scratch / "test & home"
        self.applications = scratch / "Applications & co"
        self.applications.mkdir()
        self.mocks = scratch / "bin"
        self.mocks.mkdir()
        self.app = self.applications / "steno.app"
        self.helper = self.app / "Contents/Resources/install.sh"
        self.legacy = self.home / ".local/bin/steno.app"
        self.legacy_helper = self.legacy / "Contents/Resources/install.sh"
        self.plist = self.home / f"Library/LaunchAgents/{LABEL}.plist"
        self.metadata = scratch / "release.json"
        self.downloaded = scratch / "downloads"
        # The mocked launchd keeps the loaded job's helper path here.
        self.agent_state = scratch / "loaded"
        self.opened = scratch / "opened"
        asset = {"name": ARCHIVE.name, "id": 123, "digest": "sha256:" + hashlib.sha256(ARCHIVE.read_bytes()).hexdigest()}
        self.release = {"tag_name": "v" + VERSION, "draft": False, "prerelease": False, "assets": [asset]}
        self.metadata.write_text(json.dumps(self.release))
        self.env = dict(os.environ, HOME=str(self.home), STENO_APPLICATIONS_DIR=str(self.applications),
                        PATH=f"{self.mocks}:/usr/bin:/bin:/usr/sbin:/sbin")
        self.env.pop("STENO_UPDATE_INTERVAL", None)
        self.processes = []

        # Mock only the network, app launch and launchd registration.
        self.mock("curl", f"""
case "${{@: -3:1}}" in
    https://api.github.com/repos/amxv/steno/releases/latest)
        [[ -z "${{PRIVATE:-}}" ]] && cp {q(self.metadata)} "${{@: -1}}";;
    https://github.com/amxv/steno/releases/download/v*/{ARCHIVE.name})
        echo asset >> {q(self.downloaded)}
        cp {q(ARCHIVE)} "${{@: -1}}";;
    *) exit 2;;
esac""")
        self.mock("gh", f"""
case "${{@: -1}}" in
    repos/amxv/steno/releases/latest) cat {q(self.metadata)};;
    repos/amxv/steno/releases/assets/123) cat {q(ARCHIVE)};;
    *) exit 2;;
esac""")
        self.mock("open", '[[ "$1" == -g && -d "$2" ]]')
        self.mock("launchctl", f"""
case "$1" in
    print) test -f {q(self.agent_state)}; printf 'arguments = {{\\n\\t/bin/bash\\n\\t%s\\n}}\\n' "$(cat {q(self.agent_state)})";;
    enable|disable) exit 0;;
    bootstrap) plutil -extract ProgramArguments.1 raw "$3" > {q(self.agent_state)};;
    bootout) /bin/rm {q(self.agent_state)};;
    *) exit 2;;
esac""")

    def mock(self, name, script):
        path = self.mocks / name
        path.write_text("#!/bin/bash\nset -eu\n" + script + "\n")
        path.chmod(0o755)

    def run(self, *args, script=INSTALLER, expect_success=True):
        result = subprocess.run(["/bin/bash", script, *args], env=self.env, capture_output=True, text=True)
        assert (result.returncode == 0) == expect_success, (args, result.stdout, result.stderr)
        return result.stdout + result.stderr

    def install_legacy(self, version, loaded=True):
        """An install made before steno moved to /Applications, with its update job loaded."""
        self.legacy.parent.mkdir(parents=True, exist_ok=True)
        subprocess.run(["ditto", BUILT, self.legacy], check=True)
        if version != VERSION:
            set_version(self.legacy, version)
        self.plist.parent.mkdir(parents=True, exist_ok=True)
        self.plist.write_bytes(plistlib.dumps({
            "Label": LABEL, "ProgramArguments": ["/bin/bash", str(self.legacy_helper), "--update"],
            "StartInterval": 43200}))
        if loaded:
            self.agent_state.write_text(str(self.legacy_helper) + "\n")

    def start_fake(self, app):
        """A process whose executable path is app's, as ps reports it."""
        process = subprocess.Popen(["/bin/bash", "-c", f'exec -a {q(app / "Contents/MacOS/steno")} sleep 60'])
        self.processes.append(process)
        time.sleep(0.2)
        return process

    def close(self):
        for process in self.processes:
            process.kill()
            process.wait()


def q(path):
    return shlex.quote(str(path))


def test_install(scratch):
    box = Sandbox(scratch)
    app, helper, info = box.app, box.helper, box.app / "Contents/Info.plist"
    box.run("--check")
    assert not app.exists() and not box.downloaded.exists()
    box.run()
    job = plistlib.loads(box.plist.read_bytes())
    assert job["StartCalendarInterval"] == {"Hour": 12, "Minute": 0}
    assert job["ProgramArguments"] == ["/bin/bash", str(helper), "--update"]
    assert box.agent_state.read_text().strip() == str(helper) and helper.read_bytes() == INSTALLER.read_bytes()
    assert box.downloaded.read_text() == "asset\n"
    assert not [p for p in box.applications.iterdir() if p.name != "steno.app"]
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
    assert plistlib.loads(box.plist.read_bytes())["StartInterval"] == 43200
    box.run("--disable-updates", script=helper)
    assert not box.plist.exists() and not box.agent_state.exists()

    # Without write access to the Applications folder, fail before changing anything.
    shutil.rmtree(app)
    box.applications.chmod(0o555)
    try:
        output = box.run(expect_success=False)
    finally:
        box.applications.chmod(0o755)
    assert "cannot write to" in output and not app.exists()
    print("Verified install, scheduled job, equal-version skip, failed update preservation, private upgrade, opt-out "
          "and the unwritable Applications error.")


def test_update_migration(scratch):
    """The daily job, loaded from ~/.local/bin, moves the install and finishes the move after the next login."""
    box = Sandbox(scratch)
    box.install_legacy("0.0.1")
    running = box.start_fake(box.legacy)
    try:
        assert "is available" in box.run("--check", script=box.legacy_helper)
        assert box.legacy.is_dir() and not box.legacy.is_symlink() and not box.app.exists()

        output = box.run("--update", script=box.legacy_helper)
        assert "Moved steno" in output and read_version(box.app) == VERSION
        # The loaded job and the running app still use the old path, so it links to the new bundle.
        assert box.legacy.is_symlink() and os.readlink(box.legacy) == str(box.app)
        assert (box.legacy_helper).read_bytes() == INSTALLER.read_bytes()
        job = plistlib.loads(box.plist.read_bytes())
        assert job["ProgramArguments"] == ["/bin/bash", str(box.helper), "--update"] and job["StartInterval"] == 43200
        assert box.agent_state.read_text().strip() == str(box.legacy_helper)
        assert not [p for p in box.legacy.parent.iterdir() if p.name != "steno.app"]

        # After the next login launchd runs the job from /Applications. The old app is still open.
        box.agent_state.write_text(str(box.helper) + "\n")
        box.run("--update", script=box.helper)
        assert box.legacy.is_symlink()
        running.kill()
        running.wait()
        box.run("--update", script=box.helper)
        assert not box.legacy.exists() and not box.legacy.is_symlink()
        assert box.downloaded.read_text() == "asset\n"
    finally:
        box.close()
    print("Verified the scheduled update moving a ~/.local/bin install and removing the old path after login.")


def test_install_migration(scratch):
    """Running the website installer again moves the install, reloads the job and removes the old bundle."""
    box = Sandbox(scratch)
    box.install_legacy(VERSION)
    box.run()
    assert not box.legacy.exists() and not box.legacy.is_symlink() and read_version(box.app) == VERSION
    assert box.agent_state.read_text().strip() == str(box.helper)
    job = plistlib.loads(box.plist.read_bytes())
    assert job["ProgramArguments"] == ["/bin/bash", str(box.helper), "--update"]

    # A job loaded from the old path is reloaded even when its saved plist already names /Applications.
    shutil.rmtree(box.app)
    box.install_legacy(VERSION)
    box.run()
    box.agent_state.write_text(str(box.legacy_helper) + "\n")
    box.legacy.symlink_to(box.app)
    box.run()
    assert box.agent_state.read_text().strip() == str(box.helper) and not box.legacy.is_symlink()
    print("Verified the website installer moving a ~/.local/bin install and reloading its update job.")


def test_development_install(scratch):
    """just install replaces the bundle in /Applications, stops the old app, moves a legacy install and relaunches."""
    box = Sandbox(scratch)
    repo = scratch / "repo"
    (repo / "scripts").mkdir(parents=True)
    shutil.copy(ROOT / "scripts/install.sh", repo / "scripts/install.sh")
    # Stand in for the Swift build with the bundle from 'just release'.
    (repo / "scripts/build.sh").write_text(f'#!/bin/bash\nset -eu\nditto {q(BUILT)} "$1"\n')
    (repo / "scripts/build.sh").chmod(0o755)
    attempts = scratch / "open-attempts"
    listed = scratch / "listed"
    # LaunchServices lists the old process briefly after it exits, and the first open fails with -600.
    box.mock("lsappinfo", f'n=$(cat {q(listed)} 2>/dev/null || echo 0); echo $((n + 1)) > {q(listed)}; '
                          f'(( n >= 3 )) || echo ASN')
    box.mock("open", f"""
[[ "$1 $2" == "-n -g" && -d "$3" ]]
echo attempt >> {q(attempts)}
[[ $(wc -l < {q(attempts)}) -gt 1 ]] || {{ echo "error -600" >&2; exit 1; }}
# LaunchServices starts the app outside the installer, so it must not inherit the install lock.
nohup /bin/bash -c 'exec -a "$1/Contents/MacOS/steno" sleep 60' _ "$3" >/dev/null 2>&1 8>&- &
echo $! > {q(box.opened)}""")
    box.install_legacy("0.0.1")
    old = box.start_fake(box.legacy)
    try:
        output = box.run(script=repo / "scripts/install.sh")
        assert old.poll() is not None, "the old app was not stopped"
        assert "Relaunched steno " + VERSION in output, output
        assert attempts.read_text().count("attempt") == 2 and int(listed.read_text()) >= 4
        assert read_version(box.app) == VERSION and not box.legacy.exists() and not box.legacy.is_symlink()
        assert box.agent_state.read_text().strip() == str(box.helper)
        job = plistlib.loads(box.plist.read_bytes())
        assert job["ProgramArguments"] == ["/bin/bash", str(box.helper), "--update"] and job["StartInterval"] == 43200

        # A second install stops the relaunched app and starts the new build.
        first = int(box.opened.read_text())
        box.run(script=repo / "scripts/install.sh")
        second = int(box.opened.read_text())
        assert first != second and subprocess.run(["kill", "-0", str(first)], capture_output=True).returncode != 0
        assert not [p for p in box.applications.iterdir() if p.name != "steno.app"]
    finally:
        for path in [box.opened]:
            if path.exists():
                subprocess.run(["kill", path.read_text().strip()], capture_output=True)
        box.close()
    print("Verified just install stopping the old app, moving a ~/.local/bin install and relaunching after -600.")


if __name__ == "__main__":
    for test in (test_install, test_update_migration, test_install_migration, test_development_install):
        with tempfile.TemporaryDirectory() as directory:
            test(Path(directory))
