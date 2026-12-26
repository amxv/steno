#!/bin/bash
# Install the latest stable steno release for the current macOS user.
set -euo pipefail

repo=amxv/steno
asset=steno-macos-arm64.zip
directory="$HOME/Applications"
app="$directory/steno.app"
helper="$app/Contents/Resources/install.sh"
# Where earlier releases installed steno: /Applications up to 0.6.0, ~/.local/bin before 0.3. Only the move
# below uses them. Tests set STENO_APPLICATIONS_DIR to a folder that stands in for /Applications, and
# STENO_BUNDLE_ID to move a test copy.
old_places=("${STENO_APPLICATIONS_DIR:-/Applications}/steno.app" "$HOME/.local/bin/steno.app")
bundle_id=${STENO_BUNDLE_ID:-com.amxv.steno}
label=com.amxv.steno.update
domain="gui/$(id -u)"
plist="$HOME/Library/LaunchAgents/$label.plist"
version_pattern='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$'

note() { echo "steno: $*" >&2; }
die() { note "$@"; exit 1; }

download() {
    curl --proto '=https' --proto-redir '=https' --fail --silent --show-error \
        --location --retry 2 --connect-timeout 10 --max-time 180 "$1" -o "$2"
}

is_steno_bundle() {
    [[ -d "$1" && ! -L "$1" ]] &&
        [[ "$(plutil -extract CFBundleIdentifier raw "$1/Contents/Info.plist" 2>/dev/null)" == "$bundle_id" ]]
}

require_steno() {
    [[ ! -e "$1" && ! -L "$1" ]] || is_steno_bundle "$1" ||
        die "Something else is at $1, so steno can't be installed there. Move or rename it and try again."
}

# The move to ~/Applications.
#
# adopt puts the app there. settle points everything else at it and takes the old copy away, and can be repeated.
# Until all of that is done something of steno's stays at the old place, so a move that was cut short is
# finished by the next update, or the next time steno opens.

# Releases up to 0.6.0 can only update themselves at the old place, so they are replaced and never moved.
knows_place() { grep -qs -e --move "$1/Contents/Resources/install.sh"; }

# With ~/Applications linked to /Applications, the old place is the new one.
is_old_copy() { is_steno_bundle "$1" && [[ ! "$1" -ef "$app" ]]; }

is_moved_link() {
    [[ -L "$1" ]] && [[ "$(readlink "$1")" == "$app" || "$(readlink "$1")" == "${old_places[0]}" ]]
}

running_from() {
    ps -axww -o uid= -o comm= | awk -v uid="$(id -u)" -v path="$1/Contents/MacOS/steno" '
        $1 == uid { sub(/^[[:space:]]*[0-9]+[[:space:]]+/, ""); if ($0 == path) found=1 } END { exit !found }
    '
}

# Compares whole lines, because ~/Applications/steno.app ends in /Applications/steno.app.
agent_uses() {
    local loaded
    loaded=$(launchctl print "$domain/$label" 2>/dev/null | sed 's/^[[:space:]]*//') || return 1
    grep -qxF -- "$1/Contents/Resources/install.sh" <<< "$loaded"
}

adopt() {
    local old
    # An interrupted swap leaves this link to itself.
    if [[ -L "$app" && "$(readlink "$app")" == "$app" ]]; then /bin/rm "$app"; fi
    require_steno "$app"
    for old in "${old_places[@]}"; do
        [[ ! -e "$app" ]] && is_old_copy "$old" && knows_place "$old" || continue
        # One swap puts the app in its new place and a link to it in the old one. It stays the same folder on
        # disk, so what refers to it, such as the Dock and the login item, can follow.
        ln -s "$app" "$app"
        if [[ ! -O "$old" ]] || ! "$old/Contents/MacOS/steno" --exchange-update "$old" "$app" 2>/dev/null; then
            # The home folder is on another volume, or this account can't move the old copy.
            /bin/rm "$app"
            ditto "$old" "$stage/moved.app"
            codesign --verify --strict --deep "$stage/moved.app" ||
                die "The steno at $old is damaged. Delete it and run the installer from https://steno.ashray.xyz."
            mv "$stage/moved.app" "$app"
        fi
        echo "Moved steno from $old to $app."
    done
}

# Keeps the job's interval, and a job the user removed stays removed.
repoint_agent() {
    local old
    [[ -f "$plist" ]] || return 0
    for old in "${old_places[@]}"; do
        if [[ "$(plutil -extract ProgramArguments.1 raw "$plist" 2>/dev/null)" == "$old/Contents/Resources/install.sh" ]]; then
            cp "$plist" "$stage/update.plist"
            # plutil -replace inserts at an array index, so remove the old path first.
            plutil -remove ProgramArguments.1 "$stage/update.plist"
            plutil -insert ProgramArguments.1 -string "$helper" "$stage/update.plist"
            mv -f "$stage/update.plist" "$plist"
        fi
        # An update can't reload the job it may be running in. The link at the old place serves that job until
        # macOS loads the saved one at the next login, or until steno opens and does it.
        if [[ "$mode" != --update ]] && agent_uses "$old"; then
            trap '' INT HUP TERM
            launchctl bootout "$domain/$label"
            launchctl bootstrap "$domain" "$plist" || { sleep 1; launchctl bootstrap "$domain" "$plist"; }
            trap 'exit 1' INT HUP TERM
        fi
    done
}

# Takes the old copy away, leaving a link while something still runs from there.
leave() {
    local old=$1
    if is_old_copy "$old" || { is_moved_link "$old" && [[ "$(readlink "$old")" != "$app" ]]; }; then
        retired=""
        if [[ -L "$old" || -O "$old" ]] && retired=$(mktemp -d "$(dirname "$old")/.steno-release.XXXXXX" 2>/dev/null) &&
            ln -s "$app" "$retired/steno.app" &&
            "$app/Contents/MacOS/steno" --exchange-update "$retired/steno.app" "$old" 2>/dev/null; then
            /bin/rm -rf "$retired" || true
        else
            note "steno is now at $app. This account can't remove the old copy at $old, so delete it in Finder."
        fi
    elif [[ -e "$old" || -L "$old" ]] && ! is_moved_link "$old" && ! is_steno_bundle "$old"; then
        note "The app at $old is not steno, so it was left alone."
    fi
    if is_moved_link "$old" && ! agent_uses "$old"; then
        # A steno that just handed over may still be quitting.
        for _ in {1..20}; do
            if ! running_from "$old"; then /bin/rm "$old"; break; fi
            sleep 0.1
        done
    fi
}

settle() {
    is_steno_bundle "$app" || return 0
    repoint_agent
    if grep -qsF "written by the steno installer" "$HOME/.local/bin/steno"; then
        "$app/Contents/MacOS/steno" --install-command >/dev/null 2>&1 || true
    fi
    # Links from ~/.local/bin can lead through /Applications.
    leave "${old_places[1]}"
    leave "${old_places[0]}"
    # What an update or a move that was cut short left behind.
    local left
    for left in "$directory"/.steno-release.* "$(dirname "${old_places[0]}")"/.steno-release.* "$(dirname "${old_places[1]}")"/.steno-release.*; do
        if [[ -O "$left" && ! "$left" -ef "$stage" ]]; then /bin/rm -rf "$left" || true; fi
    done
}

configure_agent() {
    local candidate="$stage/update.plist"
    mkdir -p "$(dirname "$plist")"
    plutil -create xml1 "$candidate"
    plutil -insert Label -string "$label" "$candidate"
    plutil -insert ProgramArguments -json '["/bin/bash"]' "$candidate"
    plutil -insert ProgramArguments.1 -string "$helper" "$candidate"
    plutil -insert ProgramArguments.2 -string --update "$candidate"
    if [[ -n "${STENO_UPDATE_INTERVAL:-}" ]]; then
        plutil -insert StartInterval -integer "$STENO_UPDATE_INTERVAL" "$candidate"
    else
        # Calendar jobs missed during sleep run on wake.
        plutil -insert StartCalendarInterval -json '{"Hour":12,"Minute":0}' "$candidate"
    fi
    if ! cmp -s "$candidate" "$plist"; then
        if launchctl print "$domain/$label" >/dev/null 2>&1; then
            launchctl bootout "$domain/$label"
        fi
        mv -f "$candidate" "$plist"
    fi
    launchctl enable "$domain/$label"
    if ! launchctl print "$domain/$label" >/dev/null 2>&1; then
        launchctl bootstrap "$domain" "$plist"
    fi
}

read_version() {
    plutil -extract CFBundleShortVersionString raw "$1/Contents/Info.plist"
}

install_release() {
    local current="" gh_cli="" metadata="$stage/release.json" archive="$stage/$asset"
    local latest tag asset_id digest candidate="$stage/steno.app"
    if ! download "https://api.github.com/repos/$repo/releases/latest" "$metadata" 2>/dev/null; then
        # launchd does not source shell profiles. Look in Homebrew's standard path too.
        gh_cli=$(command -v gh || true)
        if [[ -z "$gh_cli" && -x /opt/homebrew/bin/gh ]]; then gh_cli=/opt/homebrew/bin/gh; fi
        if [[ -z "$gh_cli" ]] || ! "$gh_cli" api --hostname github.com "repos/$repo/releases/latest" > "$metadata"; then
            die "Cannot read the latest GitHub release. For private releases, sign in with gh auth login."
        fi
    fi
    tag=$(jq -er 'select(.draft == false and .prerelease == false) | .tag_name' "$metadata")
    latest=${tag#v}
    [[ "$tag" == "v$latest" && "$latest" =~ $version_pattern ]] || die "Unsupported release tag: $tag"
    asset_id=$(jq -er --arg name "$asset" '.assets[] | select(.name == $name) | .id' "$metadata") ||
        die "$tag has no $asset release asset yet."
    digest=$(jq -er --arg name "$asset" '.assets[] | select(.name == $name) | .digest' "$metadata")
    [[ "$asset_id" =~ ^[0-9]+$ && "$digest" =~ ^sha256:[0-9a-f]{64}$ ]] || die "Invalid GitHub asset metadata."

    if [[ -e "$installed" || -L "$installed" ]]; then
        require_steno "$installed"
        current=$(read_version "$installed")
        [[ "$current" =~ $version_pattern ]] || die "Invalid installed version: $current"
        # An explicit reinstall can repair a same-version development build.
        if [[ "$mode" != install || "$current" != "$latest" ]] && ! jq -en --arg a "$current" --arg b "$latest" \
            'def parts: split(".") | map(tonumber); ($a|parts) < ($b|parts)' >/dev/null; then
            echo "Installed steno $current. Latest release: $latest."
            return
        fi
    fi
    echo "steno $latest is available."
    [[ "$mode" != --check ]] || return 0

    if [[ -n "$gh_cli" ]]; then
        "$gh_cli" api --hostname github.com -H 'Accept: application/octet-stream' \
            "repos/$repo/releases/assets/$asset_id" > "$archive"
    else
        download "https://github.com/$repo/releases/download/$tag/$asset" "$archive"
    fi
    [[ "$(shasum -a 256 "$archive" | cut -d ' ' -f 1)" == "${digest#sha256:}" ]] || die "Release checksum mismatch."
    ditto -x -k "$archive" "$stage"
    codesign --verify --strict --deep -R='identifier "com.amxv.steno" and certificate leaf[subject.CN] exists' "$candidate"
    [[ "$(read_version "$candidate")" == "$latest" && -f "$candidate/Contents/Resources/install.sh" ]] ||
        die "Release bundle does not match $tag or lacks its updater."
    knows_place "$candidate" || die "steno $latest is older than this installer. Try again later."
    if [[ -d "$app" ]]; then
        if [[ "$mode" == --update ]]; then
            local requirement
            requirement=$(codesign -d -r- "$app" 2>&1 | sed -n 's/^designated => //p')
            [[ -n "$requirement" ]] || die "Cannot verify installed signing identity."
            codesign --verify --strict -R="$requirement" "$candidate"
        fi
        "$candidate/Contents/MacOS/steno" --exchange-update "$candidate" "$app"
    else
        mv "$candidate" "$app"
    fi
    echo "Installed steno $latest at $app."
}

main() {
    mode=${1:-install}
    [[ $# -le 1 ]] || die "Expected at most one option."
    case "$mode" in install|--update|--move|--check|--disable-updates) ;; *) die "Unknown option: $mode";; esac
    if [[ "$mode" == install && -n "${STENO_UPDATE_INTERVAL:-}" ]]; then
        [[ "$STENO_UPDATE_INTERVAL" =~ ^[1-9][0-9]{0,8}$ ]] || die "Set STENO_UPDATE_INTERVAL to a positive interval in seconds."
    fi
    [[ "$(uname -s)" == Darwin && "$(sysctl -n hw.optional.arm64)" == 1 ]] || die "Apple silicon is required."
    local os
    os=$(sw_vers -productVersion)
    (( ${os%%.*} >= 26 )) || die "macOS 26 or later is required."
    [[ $EUID -ne 0 ]] || die "Run this installer as your login user."
    umask 077
    exec 8>"$(getconf DARWIN_USER_TEMP_DIR)com.amxv.steno.install.lock"
    if [[ "$mode" == --move ]]; then
        # steno waits for this while it opens, and an update that is running moves it anyway.
        /usr/bin/lockf -s -t 5 8 || exit 75
    else
        /usr/bin/lockf 8
    fi
    if [[ "$mode" == --disable-updates ]]; then
        launchctl disable "$domain/$label"
        if launchctl print "$domain/$label" >/dev/null 2>&1; then launchctl bootout "$domain/$label"; fi
        /bin/rm -f "$plist"
        return
    fi
    installed=$app
    local old
    for old in "${old_places[@]}"; do
        if [[ ! -e "$installed" ]] && is_steno_bundle "$old"; then installed=$old; fi
    done
    if [[ "$mode" == --update || "$mode" == --move ]] && [[ ! -d "$installed" ]]; then return; fi
    stage=""
    retired=""
    trap '/bin/rm -rf ${stage:+"$stage"} ${retired:+"$retired"}' EXIT
    trap 'exit 1' INT HUP TERM
    if [[ "$mode" == --check ]]; then
        stage=$(mktemp -d "${TMPDIR:-/tmp}/steno-release.XXXXXX")
        install_release
        return
    fi
    mkdir -p "$directory" 2>/dev/null || true
    [[ -d "$directory" && -w "$directory" ]] || die "steno can't write to $directory. Check that folder's permissions and try again."
    # Staging next to the app keeps the final move and exchange on one volume.
    stage=$(mktemp -d "$directory/.steno-release.XXXXXX")
    adopt
    if [[ "$mode" != install ]]; then
        [[ -d "$app" ]] || die "This steno can't move itself. Run the installer from https://steno.ashray.xyz."
        settle
    fi
    [[ "$mode" != --move ]] || return 0
    installed=$app
    install_release
    if [[ "$mode" == install ]]; then
        [[ -f "$helper" ]] || die "Installed version lacks its updater. A newer release is required."
        configure_agent
        settle
        "$app/Contents/MacOS/steno" --install-command || true
        open -g "$app"
    fi
}

main "$@"
