#!/bin/bash
# Baut qualitaet/apple.swift: Das Modell von Apple kennt erst das SDK von macOS 26.
mkdir -p /tmp/bilder; cd "$(dirname "$0")/.." && xcrun swiftc -O -target arm64-apple-macosx26.0 qualitaet/apple.swift -o /tmp/bilder/apple 2>&1 | grep -E "error|SDK"; ls -l /tmp/bilder
