#!/bin/bash
# Downloads the screen recorder, one exact release of https://github.com/amxv/kinescope,
# checks it and prints the folder that holds it. Raise both values together.
set -euo pipefail
version=0.2.1
sha256=e7920dfe368e6e5bf5c3aff836138e4ffa6f1ef14033eeedbf3ca7d77fd121a6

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
