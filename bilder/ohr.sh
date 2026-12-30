#!/bin/bash
# Baut ohr/ zum Mitliefern: Das alte Swift auf dem Rechner, der Diktat baut, kann die Bibliothek nicht uebersetzen.
mkdir -p /tmp/bilder; cd "$(dirname "$0")/../ohr" && swift build -c release --arch arm64 2>&1 | grep -E "error|Build" | tail -20
strip -x .build/release/ohr && codesign -f -s - .build/release/ohr && cp .build/release/ohr .build/checkouts/FluidAudio/LICENSE /tmp/bilder/; ls -l /tmp/bilder; [ -x /tmp/bilder/ohr ]
