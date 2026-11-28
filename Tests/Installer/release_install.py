"""Run after 'just release' on macOS. Uses a temporary home and a local release fixture."""
import hashlib
import json
import os
from pathlib import Path
import plistlib
import shlex
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[2]
INSTALLER = ROOT / "docs/public/install.sh"
ARCHIVE = ROOT / ".build/release/steno-macos-arm64.zip"


def test_install(scratch):
    home = scratch / "test & home"
    mocks = scratch / "bin"
    mocks.mkdir()
    app = home / ".local/bin/steno.app"
    info = app / "Contents/Info.plist"
    helper = app / "Contents/Resources/install.sh"
    plist = home / "Library/LaunchAgents/com.amxv.steno.update.plist"
    metadata = scratch / "release.json"
    downloaded = scratch / "downloads"
    agent_state = scratch / "loaded"
    version = plistlib.loads((ROOT / ".build/steno.app/Contents/Info.plist").read_bytes())["CFBundleShortVersionString"]
    asset = {"name": ARCHIVE.name, "id": 123, "digest": "sha256:" + hashlib.sha256(ARCHIVE.read_bytes()).hexdigest()}
    release = {"tag_name": "v" + version, "draft": False, "prerelease": False, "assets": [asset]}
    metadata.write_text(json.dumps(release))
    env = dict(os.environ, HOME=str(home), PATH=f"{mocks}:/usr/bin:/bin:/usr/sbin:/sbin")

    def mock(name, script):
        path = mocks / name
        path.write_text("#!/bin/bash\nset -eu\n" + script + "\n")
        path.chmod(0o755)

    # Mock only the network, app launch and launchd registration.
    mock("curl", f"""
case "${{@: -3:1}}" in
    https://api.github.com/repos/amxv/steno/releases/latest)
        [[ -z "${{PRIVATE:-}}" ]] && cp {shlex.quote(str(metadata))} "${{@: -1}}";;
    https://github.com/amxv/steno/releases/download/v*/{ARCHIVE.name})
        echo asset >> {downloaded}
        cp {shlex.quote(str(ARCHIVE))} "${{@: -1}}";;
    *) exit 2;;
esac""")
    mock("gh", f"""
case "${{@: -1}}" in
    repos/amxv/steno/releases/latest) cat {metadata};;
    repos/amxv/steno/releases/assets/123) cat {shlex.quote(str(ARCHIVE))};;
    *) exit 2;;
esac""")
    mock("open", '[[ "$1" == -g && -d "$2" ]]')
    mock("launchctl", f"""
case "$1" in
    print) test -f {agent_state};;
    enable|disable) exit 0;;
    bootstrap) test -f "$3"; touch {agent_state};;
    bootout) /bin/rm {agent_state};;
    *) exit 2;;
esac""")

    def run(*args, script=INSTALLER, expect_success=True):
        result = subprocess.run(["/bin/bash", script, *args], env=env, capture_output=True, text=True)
        assert (result.returncode == 0) == expect_success, (args, result.stdout, result.stderr)
        return result.stdout

    run("--check")
    assert not app.exists() and not downloaded.exists()
    run()
    job = plistlib.loads(plist.read_bytes())
    assert job["StartCalendarInterval"] == {"Hour": 12, "Minute": 0}
    assert job["ProgramArguments"] == ["/bin/bash", str(helper), "--update"]
    assert agent_state.exists() and helper.read_bytes() == INSTALLER.read_bytes()
    assert downloaded.read_text() == "asset\n"
    metadata.write_text(json.dumps(dict(release, tag_name="v0.0.0")))
    run("--update", script=helper)
    assert downloaded.read_text() == "asset\n"
    metadata.write_text(json.dumps(release))
    run("--update", script=helper)
    assert downloaded.read_text() == "asset\n"

    # Simulate the preceding release, signed by the same local packaging identity.
    app_info = plistlib.loads(info.read_bytes())
    app_info["CFBundleShortVersionString"] = "0.0.1"
    info.write_bytes(plistlib.dumps(app_info))
    subprocess.run([ROOT / "scripts/sign.sh", app], check=True)
    inode = app.stat().st_ino
    metadata.write_text(json.dumps(dict(release, assets=[])))
    run("--update", expect_success=False)
    metadata.write_text(json.dumps(dict(release, assets=[dict(asset, digest="sha256:" + "0" * 64)])))
    run("--update", expect_success=False)
    assert app.stat().st_ino == inode

    metadata.write_text(json.dumps(release))
    env["PRIVATE"] = "1"
    run("--update", script=helper)
    assert app.stat().st_ino != inode and plistlib.loads(info.read_bytes())["CFBundleShortVersionString"] == version
    env["STENO_UPDATE_INTERVAL"] = "43200"
    run()
    assert plistlib.loads(plist.read_bytes())["StartInterval"] == 43200
    run("--disable-updates", script=helper)
    assert not plist.exists() and not agent_state.exists()
    print("Verified install, scheduled job, equal-version skip, failed update preservation, private upgrade and opt-out.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as directory:
        test_install(Path(directory))
