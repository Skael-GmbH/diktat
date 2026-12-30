#!/bin/bash
# Baut qualitaet/parakeet: Das alte Swift auf dem Rechner zum Messen kann die Bibliothek nicht uebersetzen.
mkdir -p /tmp/bilder; cd "$(dirname "$0")/../qualitaet/parakeet" && swift build -c release --arch arm64 2>&1 | grep -E "error|Compiling|Build" | tail -20
ls .build/release | grep -vE "\.build$|\.json|\.yaml" ; cp -R .build/release/parakeet .build/release/*.bundle /tmp/bilder/ 2>/dev/null; ls -l /tmp/bilder
