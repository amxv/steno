#!/bin/bash
set -euo pipefail
launch=true
case "$#:${1:-}" in
    0:) ;;
    1:--no-launch) launch=false ;;
    *) echo "Usage: $0 [--no-launch]" >&2; exit 2 ;;
esac
[[ "${STENO_CODESIGN_IDENTITY:-}" != "-" ]] || { echo "Installation requires the steno identity" >&2; exit 1; }
root=$(cd "$(dirname "$0")/.." && pwd)
directory="$HOME/.local/bin"
app="$directory/steno.app"
mkdir -p "$directory"
exec 8>"$(getconf DARWIN_USER_TEMP_DIR)com.amxv.steno.install.lock"
/usr/bin/lockf 8
stage=$(mktemp -d "$directory/.steno-install.XXXXXX")
backup="$stage/previous.app"
was_running=false
replacing=false
cleanup() {
    status=$?
    trap - EXIT
    trap '' INT HUP TERM
    if [[ $status -ne 0 ]] && "$replacing"; then
        if [[ -d "$backup" ]]; then
            if [[ -e "$app" ]]; then /bin/rm -R "$app"; fi
            mv "$backup" "$app" || { echo "Recover the previous bundle from $backup" >&2; exit 1; }
        fi
        if "$launch" && "$was_running"; then open -n -g "$app" || true; fi
    fi
    /bin/rm -R "$stage"
    exit "$status"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
"$root/scripts/build.sh" "$stage/steno.app"

running_pids() {
    ps -axww -o uid= -o pid= -o comm= | awk -v uid="$(id -u)" -v path="$app/Contents/MacOS/steno" '
        $1 == uid { pid=$2; sub(/^[[:space:]]*[0-9]+[[:space:]]+[0-9]+[[:space:]]+/, ""); if ($0 == path) print pid }
    '
}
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
if "$launch"; then open -n -g "$app"; fi
replacing=false
echo "Installed $app"
