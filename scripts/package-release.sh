#!/bin/bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root/.build"
bundle=steno.app
output=release
asset=steno-macos-arm64.zip
[[ "$(lipo -archs "$bundle/Contents/MacOS/steno")" == arm64 ]]
kine=$(sed -n 's/^version=//p' "$root/scripts/kine.sh")
[[ -f "$bundle/Contents/Resources/kine-licenses.txt" && "$("$bundle/Contents/Helpers/kine" --version)" == "kine $kine" ]] ||
    { echo "The build does not contain the released kine $kine" >&2; exit 1; }
if LC_ALL=C grep -aFq -e "$root/" -e "$HOME/" "$bundle/Contents/MacOS/steno"; then
    echo "Executable contains a local build path" >&2
    exit 1
fi
codesign --verify --deep --strict -R='identifier "com.amxv.steno" and certificate leaf[subject.CN] exists' "$bundle"
version=$("$bundle/Contents/MacOS/steno" --version)
[[ "$(plutil -extract CFBundleShortVersionString raw "$bundle/Contents/Info.plist")" == "$version" ]]
mkdir -p "$output"
stage=$(mktemp -d "$output/.package.XXXXXX")
trap '/bin/rm -rf "$stage"' EXIT
ditto -c -k --keepParent --norsrc --noextattr "$bundle" "$stage/$asset"
(cd "$stage" && shasum -a 256 "$asset" > "$asset.sha256")
mv -f "$stage/$asset" "$stage/$asset.sha256" "$output/"
echo "Packaged v$version in .build/$output/"
