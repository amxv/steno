#!/bin/bash
# Build the current checkout, install it to /Applications/steno.app, and quit and reopen steno.
set -euo pipefail
launch=true
case "$#:${1:-}" in
    0:) ;;
    1:--no-launch) launch=false ;;
    *) echo "Usage: $0 [--no-launch]" >&2; exit 2 ;;
esac
[[ "${STENO_CODESIGN_IDENTITY:-}" != "-" ]] || { echo "Installation requires the steno identity" >&2; exit 1; }
root=$(cd "$(dirname "$0")/.." && pwd)
# Tests point STENO_APPLICATIONS_DIR at a temporary folder.
directory=${STENO_APPLICATIONS_DIR:-/Applications}
app="$directory/steno.app"
helper="$app/Contents/Resources/install.sh"
# Installs before steno moved to /Applications live here.
legacy="$HOME/.local/bin/steno.app"
legacy_helper="$legacy/Contents/Resources/install.sh"
label=com.amxv.steno.update
domain="gui/$(id -u)"
plist="$HOME/Library/LaunchAgents/$label.plist"
[[ -d "$directory" ]] || { echo "$directory does not exist" >&2; exit 1; }
[[ -w "$directory" ]] || {
    echo "steno installs to $directory, which your account cannot write to. Use an administrator account." >&2
    exit 1
}
exec 8>"$(getconf DARWIN_USER_TEMP_DIR)com.amxv.steno.install.lock"
/usr/bin/lockf 8
stage=$(mktemp -d "$directory/.steno-install.XXXXXX")
backup="$stage/previous.app"
was_running=false
replacing=false

running_pids() {
    ps -axww -o uid= -o pid= -o comm= |
        awk -v uid="$(id -u)" -v a="$app/Contents/MacOS/steno" -v b="$legacy/Contents/MacOS/steno" '
            $1 == uid { pid=$2; sub(/^[[:space:]]*[0-9]+[[:space:]]+[0-9]+[[:space:]]+/, ""); if ($0 == a || $0 == b) print pid }
        '
}

# LaunchServices can still list a process that just exited, and open then fails with error -600.
launch_app() {
    for _ in {1..50}; do
        [[ -n "$(lsappinfo find bundleID=com.amxv.steno 2>/dev/null)" ]] || break
        sleep 0.1
    done
    for attempt in {1..5}; do
        if open -n -g "$app"; then break; fi
        (( attempt < 5 )) || return 1
        sleep 1
    done
    for _ in {1..50}; do
        [[ -z "$(running_pids)" ]] || return 0
        sleep 0.1
    done
    echo "steno did not start. Open $app to see why." >&2
    return 1
}

cleanup() {
    status=$?
    trap - EXIT
    trap '' INT HUP TERM
    if [[ $status -ne 0 ]] && "$replacing"; then
        if [[ -d "$backup" ]]; then
            if [[ -e "$app" ]]; then /bin/rm -R "$app"; fi
            mv "$backup" "$app" || { echo "Recover the previous bundle from $backup" >&2; exit 1; }
        fi
        if "$launch" && "$was_running" && [[ -d "$app" ]]; then launch_app || true; fi
    fi
    /bin/rm -Rf "$stage"
    exit "$status"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
"$root/scripts/build.sh" "$stage/steno.app"

pids=$(running_pids)
replacing=true
if [[ -n "$pids" ]]; then
    was_running=true
    for signal in TERM KILL; do
        for pid in $pids; do kill -"$signal" "$pid" 2>/dev/null || true; done
        for _ in {1..40}; do
            pids=$(running_pids)
            [[ -n "$pids" ]] || break 2
            sleep 0.05
        done
    done
    [[ -z "$pids" ]] || { echo "Could not stop the installed steno" >&2; exit 1; }
fi
if [[ -e "$app" ]]; then mv "$app" "$backup"; fi
mv "$stage/steno.app" "$app"
replacing=false

# Move an install from ~/.local/bin: point the update job at /Applications, then delete the old bundle.
if [[ -f "$plist" && "$(plutil -extract ProgramArguments.1 raw "$plist" 2>/dev/null)" == "$legacy_helper" ]]; then
    # plutil -replace inserts at an array index, so remove the old path first.
    plutil -remove ProgramArguments.1 "$plist"
    plutil -insert ProgramArguments.1 -string "$helper" "$plist"
    if launchctl print "$domain/$label" >/dev/null 2>&1; then
        launchctl bootout "$domain/$label"
        launchctl bootstrap "$domain" "$plist"
    fi
fi
if [[ -L "$legacy" && "$(readlink "$legacy")" == "$app" ]]; then
    /bin/rm "$legacy"
elif [[ -d "$legacy" && "$(plutil -extract CFBundleIdentifier raw "$legacy/Contents/Info.plist" 2>/dev/null)" == com.amxv.steno ]]; then
    /bin/rm -R "$legacy"
    echo "Removed the previous install at $legacy"
fi
echo "Installed $app"
"$app/Contents/MacOS/steno" --install-command || echo "Could not install the steno command" >&2
if "$launch"; then
    launch_app
    echo "Relaunched steno $("$app/Contents/MacOS/steno" --version)"
fi
