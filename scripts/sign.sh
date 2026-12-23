#!/bin/bash
set -eo pipefail
source "$(dirname "$0")/signing-common.sh"
app=$1
if [[ "${STENO_CODESIGN_IDENTITY:-}" == "-" ]]; then
    [[ ! -f "$app/Contents/Helpers/kine" ]] || codesign --force --sign - -i com.amxv.steno.kine "$app/Contents/Helpers/kine"
    codesign --force --sign - "$app"
else
    lock_signing
    if [[ ! -f "$keychain" ]] || ! security unlock-keychain -p "" "$keychain" ||
        ! sha=$(fingerprint) || [[ -z "$sha" ]]; then
        echo "steno signing identity unavailable. Run just setup-signing." >&2
        exit 1
    fi
    search_list=$(security list-keychains -d user)
    entries=()
    listed=false
    while IFS= read -r line; do
        [[ -n "$line" ]] || continue
        [[ "$line" =~ ^[[:space:]]*\"(.*)\"[[:space:]]*$ ]] || { echo "Unexpected keychain list format" >&2; exit 1; }
        path=${BASH_REMATCH[1]}
        entries+=("$path")
        [[ "$path" != "$keychain" ]] || listed=true
    done <<< "$search_list"
    restore_list() { security list-keychains -d user -s "${entries[@]}"; }
    if ! "$listed"; then
        trap 'restore_list || exit 1' EXIT
        trap 'exit 1' INT HUP TERM
        security list-keychains -d user -s "${entries[@]}" "$keychain"
    fi
    # Nested code first, or the signature of the app breaks.
    [[ ! -f "$app/Contents/Helpers/kine" ]] ||
        codesign --force --sign "$sha" --keychain "$keychain" -i com.amxv.steno.kine "$app/Contents/Helpers/kine"
    codesign --force --sign "$sha" --keychain "$keychain" "$app"
    if ! "$listed"; then
        restore_list
        trap - EXIT HUP INT TERM
    fi
    requirement=$(codesign -d -r- "$app" 2>&1)
    [[ "${requirement}" == *"certificate leaf = H\""* ]] || { echo "Missing certificate requirement" >&2; exit 1; }
fi
codesign --verify --strict --deep "$app"
