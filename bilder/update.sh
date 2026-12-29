#!/bin/bash
# Kommt Diktat nach einem Update von selbst wieder? NACH=vNN ist die neue Version. Nur fuer frische Test-Macs.
exec bash "$(dirname "$0")/notch.sh" update
