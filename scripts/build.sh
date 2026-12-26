#!/bin/bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
output=${1:-"$root/.build/steno.app"}
# Any identifier but the installed app's makes a test copy, see Sources/StenoCore/Places.swift.
identifier=${2:-com.amxv.steno}
[[ "$(basename "$output")" == "steno.app" ]] || { echo "Expected an output path ending in steno.app" >&2; exit 2; }
mkdir -p "$(dirname "$output")"
parent=$(cd "$(dirname "$output")" && pwd -P)
for installed in "${STENO_APPLICATIONS_DIR:-/Applications}" "$HOME/.local/bin"; do
    if [[ -d "$installed" && "$parent" -ef "$installed" ]]; then
        echo "Use just install to replace the installed application" >&2
        exit 2
    fi
done
stage=$(mktemp -d "$parent/.steno-build.XXXXXX")
trap '/bin/rm -R "$stage"' EXIT
trap 'exit 1' INT HUP TERM
app="$stage/steno.app"
swift build --package-path "$root" -c release --product steno
bin=$(swift build --package-path "$root" -c release --show-bin-path)
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/steno" "$app/Contents/MacOS/"
# Remove Mach-O debug-map entries containing the build machine's source paths.
xcrun strip -S "$app/Contents/MacOS/steno"
# The screen recorder. STENO_KINE names another kine to try.
if [[ -n "${STENO_KINE:-}" ]]; then
    mkdir -p "$app/Contents/Helpers"
    cp "$STENO_KINE" "$app/Contents/Helpers/kine"
else
    kine=$("$root/scripts/kine.sh")
    mkdir -p "$app/Contents/Helpers"
    cp "$kine/kine" "$app/Contents/Helpers/kine"
    cp "$kine/THIRD-PARTY-LICENSES.txt" "$app/Contents/Resources/kine-licenses.txt"
fi
cp "$root/Info.plist" "$app/Contents/"
ditto "$root/Resources" "$app/Contents/Resources"
cp "$root/docs/public/install.sh" "$app/Contents/Resources/install.sh"
cp "$root/LICENSE" "$app/Contents/Resources/LICENSE"
if [[ -f "$app/Contents/Resources/.gitkeep" ]]; then /bin/rm "$app/Contents/Resources/.gitkeep"; fi
version=$("$bin/steno" --version)
for key in CFBundleShortVersionString CFBundleVersion; do
    /usr/libexec/PlistBuddy -c "Set :$key $version" "$app/Contents/Info.plist"
done
if [[ "$identifier" != com.amxv.steno ]]; then
    plutil -replace CFBundleIdentifier -string "$identifier" "$app/Contents/Info.plist"
    plutil -replace CFBundleName -string "steno test" "$app/Contents/Info.plist"
fi
"$root/scripts/sign.sh" "$app"
if [[ -e "$parent/steno.app" ]]; then /bin/rm -R "$parent/steno.app"; fi
mv "$app" "$parent/steno.app"
echo "Built $parent/steno.app"
