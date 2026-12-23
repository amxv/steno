#!/bin/bash
# Downloads the screen recorder, one exact release of https://github.com/amxv/kinescope,
# checks it and prints the folder that holds it. Raise both values together.
set -euo pipefail
version=0.1.0
sha256=ed743b49b89043e98b702b1a01b3cb5448b3495bb3c1331a55fc11a59e6580e1

name=kinescope-aarch64-apple-darwin
cache=$(cd "$(dirname "$0")/.." && pwd)/.build/kine
archive="$cache/$name-$version.tar.gz"
matches() { [[ "$(shasum -a 256 "$1" | cut -d ' ' -f 1)" == "$sha256" ]]; }

mkdir -p "$cache"
stage=$(mktemp -d "$cache/.stage.XXXXXX")
trap '/bin/rm -R "$stage"' EXIT
if [[ ! -f "$archive" ]] || ! matches "$archive"; then
    # gh, because the repository is private for now.
    gh release download "v$version" --repo amxv/kinescope --pattern "$name.tar.gz" --dir "$stage" >&2 || exit 3
    matches "$stage/$name.tar.gz" || { echo "kine $version does not have the expected checksum" >&2; exit 1; }
    mv -f "$stage/$name.tar.gz" "$archive"
fi
# Unpacked every time, so that only checked files are used.
tar -xzf "$archive" -C "$stage"
/bin/rm -rf "$cache/$name"
mv "$stage/$name" "$cache/$name"
echo "$cache/$name"
