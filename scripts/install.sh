#!/bin/bash
# Build the current checkout, install it to ~/Applications/steno.app, and quit and reopen steno.
set -euo pipefail
launch=true
case "$#:${1:-}" in
    0:) ;;
    1:--no-launch) launch=false ;;
    *) echo "Usage: $0 [--no-launch]" >&2; exit 2 ;;
esac
[[ "${STENO_CODESIGN_IDENTITY:-}" != "-" ]] || { echo "Installation requires the steno identity" >&2; exit 1; }
root=$(cd "$(dirname "$0")/.." && pwd)
directory="$HOME/Applications"
app="$directory/steno.app"
mkdir -p "$directory" 2>/dev/null || true
[[ -d "$directory" && -w "$directory" ]] || { echo "Cannot write to $directory" >&2; exit 1; }
exec 8>"$(getconf DARWIN_USER_TEMP_DIR)com.amxv.steno.install.lock"
/usr/bin/lockf 8
stage=$(mktemp -d "$directory/.steno-install.XXXXXX")
backup="$stage/previous.app"
replacing=false

# A steno opened at a place it has since moved from counts too: a link there leads to $app.
running_pids() {
    local uid pid path
    while read -r uid pid path; do
        [[ "$uid" == "$UID" && "$path" == */steno.app/Contents/MacOS/steno ]] || continue
        if [[ "$path" -ef "$app/Contents/MacOS/steno" ]]; then echo "$pid"; fi
    done < <(ps -axww -o uid= -o pid= -o comm=)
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
    fi
    /bin/rm -Rf "$stage"
    exit "$status"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
if [[ -e "$app" || -L "$app" ]] && [[ -L "$app" ||
    "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist" 2>/dev/null)" != com.amxv.steno ]]; then
    echo "Something else is at $app. Move or rename it and try again." >&2
    exit 1
fi
"$root/scripts/build.sh" "$stage/steno.app"

replacing=true
if [[ -e "$app" ]]; then mv "$app" "$backup"; fi
mv "$stage/steno.app" "$app"
# From here on the new build is the installed one, whatever happens to the old copy.
replacing=false
echo "Installed $app"
exec 8>&-
# Moves an install from where earlier versions put it, with its update job and its command.
/bin/bash "$app/Contents/Resources/install.sh" --move || echo "Could not finish moving steno to $directory" >&2

pids=$(running_pids)
if [[ -n "$pids" ]]; then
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
"$app/Contents/MacOS/steno" --install-command || echo "Could not install the steno command" >&2
if "$launch"; then
    launch_app
    echo "Relaunched steno $("$app/Contents/MacOS/steno" --version)"
fi
