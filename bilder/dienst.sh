#!/bin/bash
# Diktat als Dienst: Laesst es sich oeffnen, waehrend es laeuft, und geht die Notch auf? Nur fuer frische Test-Macs.
exec bash "$(dirname "$0")/notch.sh" dienst
