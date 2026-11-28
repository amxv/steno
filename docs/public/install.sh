#!/bin/bash
# Install the latest stable steno release for the current macOS user.
set -euo pipefail

repo=amxv/steno
asset=steno-macos-arm64.zip
directory="$HOME/.local/bin"
app="$directory/steno.app"
helper="$app/Contents/Resources/install.sh"
label=com.amxv.steno.update
domain="gui/$(id -u)"
plist="$HOME/Library/LaunchAgents/$label.plist"
version_pattern='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$'

die() { echo "steno: $*" >&2; exit 1; }

download() {
    curl --proto '=https' --proto-redir '=https' --fail --silent --show-error \
        --location --retry 2 --connect-timeout 10 --max-time 180 "$1" -o "$2"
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

    if [[ -e "$app" || -L "$app" ]]; then
        [[ ! -L "$app" && "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" == com.amxv.steno ]] ||
            die "Unexpected bundle at $app"
        current=$(read_version "$app")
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
    if [[ "$mode" == --update && ! -d "$app" ]]; then return; fi
    mkdir -p "$directory"
    stage=$(mktemp -d "$directory/.steno-release.XXXXXX")
    trap '/bin/rm -rf "$stage"' EXIT
    trap 'exit 1' INT HUP TERM
    install_release
    if [[ "$mode" == install ]]; then
        [[ -f "$helper" ]] || die "Installed version lacks its updater. A newer release is required."
        configure_agent
        open -g "$app"
    fi
}

main "$@"
