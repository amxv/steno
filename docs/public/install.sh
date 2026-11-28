#!/bin/bash
# Install the latest stable steno release for the current macOS user.
set -euo pipefail

repo=amxv/steno
asset=steno-macos-arm64.zip
# Tests point STENO_APPLICATIONS_DIR at a temporary folder.
directory=${STENO_APPLICATIONS_DIR:-/Applications}
app="$directory/steno.app"
helper="$app/Contents/Resources/install.sh"
# Releases before steno moved to /Applications installed here.
legacy="$HOME/.local/bin/steno.app"
legacy_helper="$legacy/Contents/Resources/install.sh"
label=com.amxv.steno.update
domain="gui/$(id -u)"
plist="$HOME/Library/LaunchAgents/$label.plist"
version_pattern='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$'

die() { echo "steno: $*" >&2; exit 1; }

download() {
    curl --proto '=https' --proto-redir '=https' --fail --silent --show-error \
        --location --retry 2 --connect-timeout 10 --max-time 180 "$1" -o "$2"
}

is_steno_bundle() {
    [[ -d "$1" && ! -L "$1" ]] &&
        [[ "$(plutil -extract CFBundleIdentifier raw "$1/Contents/Info.plist" 2>/dev/null)" == com.amxv.steno ]]
}

agent_uses_legacy() {
    # Read the whole report: with pipefail, grep -q exiting early could fail the pipeline.
    local loaded
    loaded=$(launchctl print "$domain/$label" 2>/dev/null) || return 1
    [[ "$loaded" == *"$legacy_helper"* ]]
}

legacy_running() {
    ps -axww -o uid= -o comm= | awk -v uid="$(id -u)" -v path="$legacy/Contents/MacOS/steno" '
        $1 == uid { sub(/^[[:space:]]*[0-9]+[[:space:]]+/, ""); if ($0 == path) found=1 } END { exit !found }
    '
}

# Copy a ~/.local/bin install to /Applications. The old bundle stays until retire_legacy swaps it out.
adopt_legacy() {
    [[ ! -e "$app" && ! -L "$app" ]] && is_steno_bundle "$legacy" || return 0
    ditto "$legacy" "$stage/adopted.app"
    codesign --verify --strict --deep "$stage/adopted.app" || die "Cannot verify the steno bundle at $legacy."
    mv "$stage/adopted.app" "$app"
    echo "Moved steno from $legacy to $app."
}

# Replace the old bundle with a link to /Applications in one swap. A steno still running from the old
# path, or a LaunchAgent loaded before the move, keeps working through the link. Remove the link once
# neither needs it.
retire_legacy() {
    if is_steno_bundle "$legacy" && is_steno_bundle "$app"; then
        retired=$(mktemp -d "$(dirname "$legacy")/.steno-legacy.XXXXXX")
        ln -s "$app" "$retired/steno.app"
        "$app/Contents/MacOS/steno" --exchange-update "$retired/steno.app" "$legacy"
        /bin/rm -rf "$retired"
        retired=""
    fi
    if [[ -L "$legacy" && "$(readlink "$legacy")" == "$app" ]] && ! agent_uses_legacy && ! legacy_running; then
        /bin/rm "$legacy"
    fi
}

# An update cannot reload its own job, so point the saved job at /Applications for the next login.
repoint_agent() {
    [[ -f "$plist" && "$(plutil -extract ProgramArguments.1 raw "$plist" 2>/dev/null)" == "$legacy_helper" ]] || return 0
    cp "$plist" "$stage/update.plist"
    # plutil -replace inserts at an array index, so remove the old path first.
    plutil -remove ProgramArguments.1 "$stage/update.plist"
    plutil -insert ProgramArguments.1 -string "$helper" "$stage/update.plist"
    mv -f "$stage/update.plist" "$plist"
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
    if ! cmp -s "$candidate" "$plist" || agent_uses_legacy; then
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
        [[ ! -L "$installed" && "$(plutil -extract CFBundleIdentifier raw "$installed/Contents/Info.plist")" == com.amxv.steno ]] ||
            die "Unexpected bundle at $installed"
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
    case "$mode" in install|--update|--check|--disable-updates) ;; *) die "Unknown option: $mode";; esac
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
    /usr/bin/lockf 8
    if [[ "$mode" == --disable-updates ]]; then
        launchctl disable "$domain/$label"
        if launchctl print "$domain/$label" >/dev/null 2>&1; then launchctl bootout "$domain/$label"; fi
        /bin/rm -f "$plist"
        return
    fi
    if [[ "$mode" == --update && ! -d "$app" ]] && ! is_steno_bundle "$legacy"; then return; fi
    installed=$app
    stage=""
    retired=""
    trap '/bin/rm -rf ${stage:+"$stage"} ${retired:+"$retired"}' EXIT
    trap 'exit 1' INT HUP TERM
    if [[ "$mode" == --check ]]; then
        # A check changes nothing, so it can read an install that has not moved yet.
        if [[ ! -e "$app" && ! -L "$app" ]] && is_steno_bundle "$legacy"; then installed=$legacy; fi
        stage=$(mktemp -d "${TMPDIR:-/tmp}/steno-release.XXXXXX")
        install_release
        return
    fi
    [[ -d "$directory" ]] || die "$directory does not exist."
    [[ -w "$directory" ]] ||
        die "steno installs to $directory, which your account cannot write to. Run the installer from an administrator account."
    # Staging next to the app keeps the final move and exchange on one volume.
    stage=$(mktemp -d "$directory/.steno-release.XXXXXX")
    adopt_legacy
    retire_legacy
    install_release
    if [[ "$mode" == install ]]; then
        [[ -f "$helper" ]] || die "Installed version lacks its updater. A newer release is required."
        configure_agent
        retire_legacy
        # Releases before the steno command fail here quietly; the next install adds it.
        "$app/Contents/MacOS/steno" --install-command 2>/dev/null || true
        open -g "$app"
    else
        repoint_agent
    fi
}

main "$@"
