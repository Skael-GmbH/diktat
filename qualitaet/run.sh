#!/bin/bash
# Auf dem Mac: run.sh bauen | run.sh <name> <gruppen...>
cd ~/.cache/diktat-setup/qual || exit 1; P=~/Projects/diktat
if [ "$1" = bauen ]; then
  rm -rf src p; mkdir src; cp $P/Sources/DiktatCore/*.swift main.swift regeln.swift src/; sed -i '' 's/"diktat\.log"/"diktat-pruefung.log"/' src/*.swift
  swiftc -O -swift-version 5 -target arm64-apple-macosx14.0 -vfsoverlay $P/clt-overlay.yaml -Xcc -ivfsoverlay -Xcc $P/clt-overlay.yaml -o p src/*.swift 2>&1 | grep error: ; ls -la p | cut -c1-60
else N=$1; shift; ./p ~/.cache/diktat-setup/qual/wav $PWD/$N.json "$@"; fi
