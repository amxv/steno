"""Run with 'just test-copies'. Opens a test copy where steno was up to 0.6.0 and checks that it hands over to
~/Applications. A temporary home and folder stand in for the real ones, and launchd and open are mocked."""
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
BUILT = ROOT / ".build/test/steno.app"
LABEL = "com.amxv.steno.update"
HELPER = "Contents/Resources/install.sh"


def until(what, check, seconds=15):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        if check():
            return
        time.sleep(0.05)
    raise AssertionError(f"Timed out: {what}")


class Move:
    def __init__(self, scratch):
        self.home, self.old = scratch / "home", scratch / "Applications/steno.app"
        self.app = self.home / "Applications/steno.app"
        self.old.parent.mkdir()
        self.home.mkdir()
        shutil.copytree(BUILT, self.old, symlinks=True)
        # With the installed app's identifier this would be the user's steno.
        assert plistlib.loads((self.old / "Contents/Info.plist").read_bytes())["CFBundleIdentifier"] == "com.amxv.steno.test"
        self.plist = self.home / f"Library/LaunchAgents/{LABEL}.plist"
        self.plist.parent.mkdir(parents=True)
        self.plist.write_bytes(plistlib.dumps({
            "Label": LABEL, "ProgramArguments": ["/bin/bash", str(self.old / HELPER), "--update"], "StartInterval": 43200}))
        self.loaded = scratch / "loaded"
        self.loaded.write_text(str(self.old / HELPER))
        mocks = scratch / "bin"
        mocks.mkdir()
        quoted = shlex.quote(str(self.loaded))
        for name, script in {
            "launchctl": f"""case "$1" in
    print) test -f {quoted}; printf '\\t%s\\n' "$(cat {quoted})";;
    bootstrap) plutil -extract ProgramArguments.1 raw "$3" > {quoted};;
    bootout) /bin/rm {quoted};;
    *) exit 2;;
esac""",
            "open": '[[ "$1 $2" == "-n -g" ]] || exit 1\nnohup "$3/Contents/MacOS/steno" >/dev/null 2>&1 &',
        }.items():
            (mocks / name).write_text("#!/bin/bash\nset -eu\n" + script + "\n")
            (mocks / name).chmod(0o755)
        self.env = {k: v for k, v in os.environ.items() if not k.startswith("STENO_")} | {
            "HOME": str(self.home), "STENO_APPLICATIONS_DIR": str(self.old.parent), "STENO_PROVIDER_KEY": "stub",
            "PATH": f"{mocks}:/usr/bin:/bin:/usr/sbin:/sbin"}

    def open(self, app):
        return subprocess.Popen([app / "Contents/MacOS/steno"], env=self.env, stderr=subprocess.PIPE, text=True)

    def state(self, app):
        return subprocess.run([app / "Contents/MacOS/steno", "press", "state"], env=self.env, capture_output=True, text=True).stdout

    def running(self):
        """Every steno that runs from this folder."""
        found = subprocess.run(["ps", "-axww", "-o", "pid=,comm="], capture_output=True, text=True).stdout.splitlines()
        return [line.split(None, 1)[1] for line in found if str(self.home.parent) in line and line.endswith("/MacOS/steno")]

    def quit(self, app):
        subprocess.run([app / "Contents/MacOS/steno", "press", "quit"], env=self.env, capture_output=True)
        until("steno to quit", lambda: not self.running())


def binary(app):
    return str(app / "Contents/MacOS/steno")


def main():
    with tempfile.TemporaryDirectory(prefix="steno-move-") as scratch:
        move = Move(Path(scratch).resolve())
        try:
            first = move.open(move.old)
            assert first.wait(20) == 0, first.stderr.read()
            assert not first.stderr.read()
            until("the moved copy", lambda: "dictation idle" in move.state(move.app))
            until("the old place to be empty", lambda: not os.path.lexists(move.old))
            assert move.running() == [binary(move.app)], move.running()
            job = plistlib.loads(move.plist.read_bytes())
            assert job["ProgramArguments"] == ["/bin/bash", str(move.app / HELPER), "--update"] and job["StartInterval"] == 43200
            until("the job to be reloaded", lambda: move.loaded.exists() and move.loaded.read_text().strip() == str(move.app / HELPER))
            print("ok  opened at the old place, it moves and opens at the new one")

            # A second copy at the old place, as when the account can't remove it.
            shutil.copytree(BUILT, move.old, symlinks=True)
            move.old.parent.chmod(0o555)
            try:
                again = move.open(move.old)
                assert again.wait(20) == 0
                assert "can't remove the old copy" in again.stderr.read()
                until("one copy", lambda: move.running() == [binary(move.app)])
                assert "dictation idle" in move.state(move.app)
                print("ok  an old copy that can't be removed hands over to the open one")
            finally:
                move.old.parent.chmod(0o755)
            move.quit(move.app)

            # Without a place to move to, it works where it is.
            shutil.rmtree(move.app)
            (move.app / "Contents").mkdir(parents=True)
            stays = move.open(move.old)
            until("the copy at the old place", lambda: "dictation idle" in move.state(move.old))
            assert move.running() == [binary(move.old)] and not move.old.is_symlink()
            move.quit(move.old)
            assert "Something else is at" in stays.stderr.read()
            print("ok  with another app in the way it says so and keeps working")
        finally:
            for name in move.running():
                subprocess.run(["pkill", "-f", "^" + name.replace(".", "\\.") + "$"])


main()
