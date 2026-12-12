#!/bin/sh
set -eu
cd -- "$(dirname -- "$0")"
version=2.10.1
archive="build/Sparkle-$version.tar.xz"
sha=1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27
mkdir -p build
if [ ! -f "$archive" ]; then
    curl -fsSL --retry 2 "https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-$version.tar.xz" -o "$archive.part"
    mv "$archive.part" "$archive"
fi
printf '%s  %s\n' "$sha" "$archive" | shasum -a 256 -c -
if [ ! -f "build/sparkle/.$sha" ]; then
    mkdir -p build/sparkle
    tar -xf "$archive" -C build/sparkle Sparkle.framework bin LICENSE
    touch "build/sparkle/.$sha"
fi
codesign --verify --deep --strict build/sparkle/Sparkle.framework
