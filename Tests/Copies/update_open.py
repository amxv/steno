"""Run with 'just test-copies'. Updates a test copy while it is open, as the installer does, and checks that it
keeps working and restarts by itself once nothing is going on.

A test copy hears the bundled recording, so it can't go deaf like the user's steno. What decides that is whether
macOS can still tell which app the process is, and recognized() asks that.
"""
import http.server
import json
import os
from pathlib import Path
import plistlib
import shutil
import signal
import subprocess
import tempfile
import threading
import time

ROOT = Path(__file__).resolve().parents[2]
BUILT = ROOT / ".build/test/steno.app"


class Provider(http.server.BaseHTTPRequestHandler):
    works = True

    def reply(self, body, status=200):
        data = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        self.reply({"data": []})

    def do_POST(self):
        self.rfile.read(int(self.headers.get("Content-Length", 0)))
        if not Provider.works:
            self.reply({"error": {"message": "broken"}}, 400)
        elif "transcriptions" in self.path:
            self.reply({"text": "um this is a test"})
        else:
            message = {"role": "assistant", "content": "This is a test."}
            self.reply({"choices": [{"message": message, "finish_reason": "stop"}],
                        "usage": {"prompt_tokens": 1, "completion_tokens": 1}})

    def log_message(self, *_):
        pass


def until(what, check, seconds=20):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        value = check()
        if value:
            return value
        time.sleep(0.05)
    raise AssertionError(f"Timed out: {what}")


class Copy:
    def __init__(self, scratch, port):
        self.folder = scratch / "Applications"
        self.app = self.folder / "steno.app"
        shutil.copytree(BUILT, self.app, symlinks=True)
        # With the installed app's identifier this would be the user's steno.
        assert plistlib.loads((self.app / "Contents/Info.plist").read_bytes())["CFBundleIdentifier"] == "com.amxv.steno.test"
        self.binary = self.app / "Contents/MacOS/steno"
        support = self.folder / "steno-test-data/support"
        support.mkdir(parents=True)
        (support / "settings.json").write_text(json.dumps({
            "providers": [{"id": "stub", "name": "Stub", "baseURL": f"http://127.0.0.1:{port}", "kind": "openAI"}],
            "transcription": {"providerID": "stub", "model": "m", "fallback": None},
            "cleanup": {"providerID": "stub", "model": "c"},
        }))
        self.mocks = scratch / "bin"
        self.mocks.mkdir()
        self.env = {k: v for k, v in os.environ.items() if not k.startswith("STENO_")} | {
            "STENO_PROVIDER_KEY": "stub", "PATH": f"{self.mocks}:/usr/bin:/bin:/usr/sbin:/sbin"}
        self.opens()

    def opens(self, before="", launch=True):
        """What 'open -n -g steno.app --args --take-over' does. The real one drops this environment."""
        launching = 'app=$3; shift 4; nohup "$app/Contents/MacOS/steno" "$@" >/dev/null 2>&1 &' if launch else ""
        (self.mocks / "open").write_text(f'#!/bin/bash\n[[ "$1 $2 $4 $5" == "-n -g --args --take-over" ]] || exit 1\n{before}\n{launching}\n')
        (self.mocks / "open").chmod(0o755)

    def open(self):
        subprocess.Popen([self.binary], env=self.env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        until("steno to answer", lambda: self.press("state"))
        return self.only()

    def pids(self):
        found = subprocess.run(["ps", "-axww", "-o", "pid=,stat=,comm="], capture_output=True, text=True).stdout.splitlines()
        rows = [line.split(None, 2) for line in found]
        return [int(pid) for pid, state, name in rows if name == str(self.binary) and "Z" not in state]

    def only(self):
        pids = self.pids()
        assert len(pids) == 1, pids
        return pids[0]

    def press(self, key):
        done = subprocess.run([self.binary, "press", key], env=self.env, capture_output=True, text=True, timeout=30)
        return done.stdout.strip() if done.returncode == 0 else ""

    def becomes(self, state):
        until(state, lambda: state in self.press("state"))

    def dictate(self, seconds=1.0):
        self.press("dictation")
        self.becomes("dictation recording")
        time.sleep(seconds)

    def history(self):
        file = self.folder / "steno-test-data/support/history.json"
        return len(json.loads(file.read_text())["entries"]) if file.exists() else 0

    def replaced(self):
        return [p for p in self.folder.iterdir() if p.name.startswith(".steno-")]

    def update(self):
        """The last steps of install.sh, also those of 0.6.0 and 0.6.1: exchange, then delete the stage."""
        stage = self.folder / ".steno-release.test"
        stage.mkdir()
        shutil.copytree(BUILT, stage / "steno.app", symlinks=True)
        subprocess.run([stage / "steno.app/Contents/MacOS/steno", "--exchange-update", stage / "steno.app", self.app], check=True)
        shutil.rmtree(stage)

    def restarts(self, before, seconds=20):
        until("the new version", lambda: self.pids() and before not in self.pids() and "dictation idle" in self.press("state"), seconds)
        assert recognized(self.only())
        until("the old bundle to go", lambda: not self.replaced())
        return self.only()

    def stays(self, pid, seconds=8):
        """Longer than an idle steno needs to restart."""
        end = time.monotonic() + seconds
        while time.monotonic() < end:
            assert pid in self.pids(), "steno restarted"
            time.sleep(0.2)
        assert recognized(pid)


def recognized(pid):
    """tccd can't look up a process whose files are gone either, and then gives it silence."""
    return subprocess.run(["codesign", "--verify", f"+{pid}"], capture_output=True).returncode == 0


def main():
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Provider)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    with tempfile.TemporaryDirectory(prefix="steno-update-") as scratch:
        copy = Copy(Path(scratch).resolve(), server.server_port)
        try:
            pid = copy.open()
            copy.dictate()
            copy.update()
            assert recognized(pid) and len(copy.replaced()) == 1
            copy.press("dictation")
            until("the text", lambda: copy.history() == 1)
            copy.dictate()
            assert copy.only() == pid and recognized(pid)
            copy.stays(pid)
            copy.press("dictation")
            until("the second text", lambda: copy.history() == 2)
            pid = copy.restarts(pid)
            print("ok  an update during a dictation: it arrives, the next one works, then steno restarts")

            copy.press("audio")
            copy.becomes("dictation recording")
            copy.update()
            copy.stays(pid)
            copy.press("audio")
            pid = copy.restarts(pid)
            assert list((copy.folder / "steno-test-data/music").glob("*.m4a"))
            print("ok  an audio message is saved first")

            copy.dictate()
            copy.press("cancel")
            copy.update()
            copy.stays(pid)
            copy.press("recover")
            until("the recovered text", lambda: copy.history() == 3)
            pid = copy.restarts(pid)
            print("ok  a cancelled dictation can still be recovered")

            Provider.works = False
            copy.dictate()
            copy.press("dictation")
            copy.becomes("dictation idle")
            copy.update()
            copy.stays(pid, 12)
            Provider.works = True
            copy.press("retry")
            until("the retried text", lambda: copy.history() == 4)
            pid = copy.restarts(pid)
            print("ok  a failed one is kept for Retry")

            # A second update before the first took effect. Only what is in use stays.
            copy.dictate()
            copy.update()
            copy.update()
            assert len(copy.replaced()) == 1 and recognized(pid)
            copy.press("cancel")
            copy.press("recover")
            until("the recovered text", lambda: copy.history() == 5)
            pid = copy.restarts(pid)
            print("ok  two updates in a row leave no bundle behind")

            # The user taps the shortcut while the new version starts.
            copy.opens(before=f'"$3/Contents/MacOS/steno" press dictation; touch "{scratch}/raced"')
            copy.update()
            until("the race", (Path(scratch) / "raced").exists)
            copy.opens()
            copy.becomes("dictation recording")
            until("the new version to give way", lambda: copy.pids() == [pid])
            time.sleep(1)
            copy.press("dictation")
            until("the text", lambda: copy.history() == 6)
            pid = copy.restarts(pid)
            print("ok  a dictation that starts at that moment wins, and the new version waits")

            copy.opens(launch=False)
            copy.update()
            copy.stays(pid)
            copy.dictate()
            copy.press("dictation")
            until("the text", lambda: copy.history() == 7)
            copy.stays(pid, 2)
            print("ok  if the new version doesn't start, the open one keeps working")
            os.kill(pid, signal.SIGKILL)
            until("steno to end", lambda: not copy.pids())
            copy.opens()
            pid = copy.open()
            until("the old bundle to go", lambda: not copy.replaced())

            # Deleted by something else, with nothing to restart into: no silent recording.
            aside = Path(scratch) / "aside.app"
            shutil.copytree(copy.app, aside, symlinks=True)
            shutil.rmtree(copy.app)
            assert not recognized(pid)
            copy.binary = aside / "Contents/MacOS/steno"
            # Only its place tells a test copy which steno to talk to.
            shutil.copytree(aside, copy.folder / "other.app", symlinks=True)
            press = lambda key: subprocess.run([copy.folder / "other.app/Contents/MacOS/steno", "press", key], env=copy.env,
                                               capture_output=True, text=True).stdout
            press("dictation")
            time.sleep(0.5)
            assert "dictation idle" in press("state")
            print("ok  with its files deleted it refuses to record silence")
            copy.binary = copy.app / "Contents/MacOS/steno"
            shutil.copytree(aside, copy.app, symlinks=True)
            copy.restarts(pid)
            print("ok  and restarts once steno is back")
        finally:
            Provider.works = True
            copy.binary = copy.app / "Contents/MacOS/steno"
            for pid in copy.pids():
                os.kill(pid, signal.SIGKILL)
            server.shutdown()


main()
