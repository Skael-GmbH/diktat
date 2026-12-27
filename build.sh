#!/bin/bash
# Baut Diktat.app nach dist/. Vier Module, direkt mit swiftc (das Paketsystem der Command Line Tools ist nicht ueberall heil).
set -euo pipefail
cd "$(dirname "$0")"
OUT=.build; mkdir -p "$OUT"
# Die Command Line Tools bringen SwiftBridging doppelt mit (module.modulemap ist ein Rest). Overlay blendet ihn nur hier aus.
FLAGS=(-O -swift-version 5 -target arm64-apple-macosx14.0 -I "$OUT" -L "$OUT")
[ -f /Library/Developer/CommandLineTools/usr/include/swift/bridging.modulemap ] && [ -f /Library/Developer/CommandLineTools/usr/include/swift/module.modulemap ] && \
  FLAGS+=(-vfsoverlay "$PWD/clt-overlay.yaml" -Xcc -ivfsoverlay -Xcc "$PWD/clt-overlay.yaml")
module() { swiftc "${FLAGS[@]}" -parse-as-library -static -emit-library -emit-module -module-name "$1" \
             -emit-module-path "$OUT/$1.swiftmodule" -o "$OUT/lib$1.a" Sources/"$1"/*.swift; }
module DiktatCore & A=$!; module NotchKit & B=$!; module ClipKit & C=$!; wait $A; wait $B; wait $C
swiftc "${FLAGS[@]}" -module-name Diktat -o "$OUT/Diktat" Sources/Diktat/*.swift -lDiktatCore -lNotchKit -lClipKit
echo "gebaut: $OUT/Diktat"
