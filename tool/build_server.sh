#!/usr/bin/env bash
# Builds the DukeBoxarr server (bin/server.dart) as a native program, without
# Flutter: lib/ and bin/ are copied into a package that only has the
# server's dependencies (server/pubspec.yaml).
#   tool/build_server.sh [output] [version]
set -euo pipefail
cd "$(dirname "$0")/.."
out="${1:-build/server/dukeboxarr-server}"
version="${2:-$(sed -n 's/^version: *\([^+]*\).*/\1/p' pubspec.yaml)}"
src=build/server-src
rm -rf "$src"
mkdir -p "$src" "$(dirname "$out")"
cp -r lib bin "$src/"
cp server/pubspec.yaml "$src/"
(cd "$src" && dart pub get)
dart compile exe "$src/bin/server.dart" -o "$out" -DAPP_VERSION="$version"
echo "Built $out ($version)"
