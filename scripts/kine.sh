#!/bin/bash
# Downloads the screen recorder, one exact release of https://github.com/amxv/kinescope,
# checks it and prints the folder that holds it. Raise both values together.
set -euo pipefail
version=0.4.0
sha256=e53a5a7b56f23f671b0c0a9e2dc574a95ef7b8bc2e0b965ace45b10dc5531ca8

name=kinescope-aarch64-apple-darwin
cache=$(cd "$(dirname "$0")/.." && pwd)/.build/kine
archive="$cache/$name-$version.tar.gz"
matches() { [[ "$(shasum -a 256 "$1" | cut -d ' ' -f 1)" == "$sha256" ]]; }

mkdir -p "$cache"
stage=$(mktemp -d "$cache/.stage.XXXXXX")
trap '/bin/rm -R "$stage"' EXIT
if [[ ! -f "$archive" ]] || ! matches "$archive"; then
    curl --proto '=https' --fail --silent --show-error --location --retry 2 --connect-timeout 10 --max-time 180 \
        "https://github.com/amxv/kinescope/releases/download/v$version/$name.tar.gz" -o "$stage/$name.tar.gz"
    matches "$stage/$name.tar.gz" || { echo "kine $version does not have the expected checksum" >&2; exit 1; }
    mv -f "$stage/$name.tar.gz" "$archive"
fi
# Unpacked every time, so that only checked files are used.
tar -xzf "$archive" -C "$stage"
/bin/rm -rf "$cache/$name"
mv "$stage/$name" "$cache/$name"
echo "$cache/$name"
