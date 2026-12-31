#!/bin/bash
# „Jetzt aktualisieren“ unter „…“: Kommt das Update, waehrend jemand am Mac sitzt? NACH=vNN ist die neue Version. Nur fuer frische Test-Macs.
KNOPF=1 exec bash "$(dirname "$0")/notch.sh" update
