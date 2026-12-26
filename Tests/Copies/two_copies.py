"""Run with 'just test-copies'. Works two test copies of steno at once, beside the user's if it is open.

Each copy keeps its files next to its app, so both live in a temporary folder. Speech comes from the
bundled test recording, and a local server stands in for the provider.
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
    def reply(self, body):
        data = json.dumps(body).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        self.reply({"data": []})

    def do_POST(self):
        self.rfile.read(int(self.headers.get("Content-Length", 0)))
        if "transcriptions" in self.path:
            self.reply({"text": "um this is a test"})
        else:
            message = {"role": "assistant", "content": "This is a test."}
            self.reply({"choices": [{"message": message, "finish_reason": "stop"}],
                        "usage": {"prompt_tokens": 1, "completion_tokens": 1}})

    def log_message(self, *_):
        pass


def until(what, check, seconds=15):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        value = check()
        if value:
            return value
        time.sleep(0.05)
    raise AssertionError(f"Timed out: {what}")


class Copy:
    def __init__(self, folder, port):
        self.app = folder / "steno.app"
        shutil.copytree(BUILT, self.app, symlinks=True)
        identifier = plistlib.loads((self.app / "Contents/Info.plist").read_bytes())["CFBundleIdentifier"]
        # With the installed app's identifier this would be the user's steno.
        assert identifier == "com.amxv.steno.test", identifier
        self.binary = self.app / "Contents/MacOS/steno"
        self.data = folder / "steno-test-data"
        (self.data / "support").mkdir(parents=True)
        (self.data / "support/settings.json").write_text(json.dumps({
            "providers": [{"id": "stub", "name": "Stub", "baseURL": f"http://127.0.0.1:{port}", "kind": "openAI"}],
            "transcription": {"providerID": "stub", "model": "m", "fallback": None},
            "cleanup": {"providerID": "stub", "model": "c"},
        }))
        self.env = {k: v for k, v in os.environ.items() if not k.startswith("STENO_")} | {"STENO_PROVIDER_KEY": "stub"}

    def open(self):
        self.process = subprocess.Popen([self.binary], env=self.env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        until("the copy to answer", lambda: self.press("state", check=False))
        return self

    def run(self, *arguments, check=True):
        done = subprocess.run([self.binary, *arguments], env=self.env, capture_output=True, text=True, timeout=30)
        assert done.returncode == 0 or not check, done.stderr
        return done.stdout.strip() if done.returncode == 0 else ""

    def press(self, key, check=True):
        return self.run("press", key, check=check)

    def becomes(self, state, seconds=15):
        until(state, lambda: state in self.press("state"), seconds)

    def dictate(self):
        self.press("dictation")
        self.becomes("dictation recording")
        return until("a recording", self.recordings)

    def recordings(self):
        return sorted((self.data / "tmp/steno-dictations").glob("*/*.m4a"))

    def history(self):
        file = self.data / "support/history.json"
        return [entry["text"] for entry in json.loads(file.read_text())["entries"]] if file.exists() else []

    def quit(self):
        self.press("quit")
        self.process.wait(10)


def users_steno():
    found = subprocess.run(["pgrep", "-f", "/Applications/steno.app/Contents/MacOS/steno$"], capture_output=True, text=True)
    return found.stdout.split()


def main():
    before = users_steno()
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Provider)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    copies = []
    with tempfile.TemporaryDirectory(prefix="steno-copies-") as scratch:
        try:
            for name in ("a", "b"):
                (Path(scratch) / name).mkdir()
                copies.append(Copy(Path(scratch) / name, server.server_port))
            a, b = copies

            assert "Event tap created and enabled: no" in a.run("--check")
            assert subprocess.run([a.binary, "--install-command"], env=a.env, capture_output=True).returncode != 0

            a.open()
            recording = a.dictate()
            b.open()
            b.dictate()
            assert a.recordings() == recording, "the second copy touched the first's recording"
            print("ok  a copy started while another dictates, and both record")

            again = subprocess.run([a.binary], env=a.env, timeout=10)
            assert again.returncode == 0 and a.recordings() == recording
            print("ok  the same copy started twice leaves the recording alone")

            b.process.send_signal(signal.SIGKILL)
            b.process.wait()
            assert b.recordings(), "the crash should leave a recording"
            b.open()
            assert not b.recordings() and a.recordings() == recording
            print("ok  what a crash left is deleted at the next start, and only that")

            a.press("dictation")
            until("the text", lambda: a.history() == ["This is a test."])
            assert not a.recordings() and not b.history()
            print("ok  the first dictation arrives, in its own history")

            b.dictate()
            # Less than a third of a second counts as a slip and isn't kept.
            time.sleep(1)
            b.press("cancel")
            b.press("recover")
            until("the recovered text", lambda: b.history() == ["This is a test."])
            print("ok  cancel and recover")

            saved = Path(a.run("record", "--seconds", "1"))
            assert saved.parent == a.data / "music" or saved.parent.samefile(a.data / "music"), saved
            print("ok  an audio message stays in the copy's folder")

            a.press("screen")
            try:
                a.becomes("screen recording", 8)
            except AssertionError:
                print("--  no screen recording: the terminal may not record the screen")
            else:
                time.sleep(1)
                a.press("download")
                a.becomes("screen idle")
                assert list((a.data / "downloads").glob("*.mp4")) and list((a.data / "movies").glob("*/video.mp4"))
                print("ok  a screen recording and its download stay in the copy's folder")

            for copy in copies:
                copy.quit()
            print("ok  both quit")
        finally:
            for copy in copies:
                if getattr(copy, "process", None) and copy.process.poll() is None:
                    copy.process.kill()
            server.shutdown()
    assert users_steno() == before, "the user's steno was restarted or quit"
    print("ok  the user's steno is still the same process" if before else "--  the user's steno was not open")


main()
