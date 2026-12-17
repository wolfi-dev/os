#!/bin/sh
set -eu

target=$1

cmake --build output --target clean

# The shared library and headers are provided by gdal and gdal-dev.
keep=$(mktemp -d)
mv "$target"/usr/lib/python3* "$keep"/
rm -rf "$target/usr"
mkdir -p "$target/usr/lib"
mv "$keep"/python3* "$target/usr/lib/"
rmdir "$keep"
