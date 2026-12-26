#!/bin/bash
# Downloads the screen recorder, one exact release of https://github.com/amxv/kinescope,
# checks it and prints the folder that holds it. Raise both values together.
set -euo pipefail
version=0.5.0
sha256=7bd6e6a90065d072b8f1008c4d558e2fc66fafb73d713169cffab524f0fb98a4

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
