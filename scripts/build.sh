#!/bin/bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
output=${1:-"$root/.build/steno.app"}
# Any identifier but the installed app's makes a test copy, see Sources/StenoCore/Places.swift.
identifier=${2:-com.amxv.steno}
[[ "$(basename "$output")" == "steno.app" ]] || { echo "Expected an output path ending in steno.app" >&2; exit 2; }
mkdir -p "$(dirname "$output")"
parent=$(cd "$(dirname "$output")" && pwd -P)
if [[ "$parent" -ef "$HOME/Applications" ]]; then
    echo "Use just install to replace the installed application" >&2
    exit 2
fi
stage=$(mktemp -d "$parent/.steno-build.XXXXXX")
trap '/bin/rm -R "$stage"' EXIT
trap 'exit 1' INT HUP TERM
app="$stage/steno.app"
# Swift 6.4's package build records the oldest supported macOS as the SDK, which gives the app an old
# look (swift-package-manager issue 10696). Naming the SDK for the linker records the real one.
flags=(--package-path "$root" -c release -Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$(xcrun --sdk macosx --show-sdk-path)")
swift build "${flags[@]}" --product steno
bin=$(swift build "${flags[@]}" --show-bin-path)
sdk=$(vtool -show-build "$bin/steno" | awk '$1 == "sdk" { print $2 }')
[[ "$sdk" == "$(xcrun --sdk macosx --show-sdk-version)" ]] || { echo "steno records macOS SDK $sdk, not the one it was built with" >&2; exit 1; }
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
