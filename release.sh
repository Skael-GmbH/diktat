#!/bin/bash
# Neue Version fuer alle: ./release.sh "Was neu ist". Baut auf dem Mac ($DIKTAT_MAC, Befehl der dort etwas ausfuehrt und rsync-Ziel),
# veroeffentlicht von hier auf GitHub. Jede App holt sie sich binnen gut einer Stunde und startet neu, sobald niemand davor sitzt.
set -euo pipefail
cd "$(dirname "$0")"
MAC="${DIKTAT_MAC:-mac}"; NOTES="${1:?Was ist neu? In einem Satz.}"
[ -z "$(git status --porcelain)" ] || { echo "Es gibt Aenderungen ohne Commit"; exit 1; }
git fetch -q origin; [ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || { echo "HEAD ist nicht origin/main, erst pushen"; exit 1; }
N=$(git rev-list --count HEAD); TAG="v$N"
! gh release view "$TAG" >/dev/null 2>&1 || { echo "$TAG gibt es schon"; exit 1; }
rsync -az --delete --exclude .git --exclude .build --exclude .whisper --exclude dist ./ "$MAC":Projects/diktat/
"$MAC" "cd Projects/diktat && DIKTAT_BUILD=$N DIKTAT_DEVELOPER_ID='${DIKTAT_DEVELOPER_ID:-}' ./dmg.sh"
D=$(mktemp -d); trap 'rm -rf "$D"' EXIT
rsync -az "$MAC":Projects/diktat/dist/Diktat.zip "$MAC":Projects/diktat/dist/Diktat.dmg "$D/"
echo "$N" > "$D/version.txt"
# gh legt erst einen Entwurf an und veroeffentlicht, wenn alles hochgeladen ist: keine App sieht eine halbe Version.
gh release create "$TAG" --target "$(git rev-parse HEAD)" --title "Diktat $N" --notes "$NOTES" "$D/version.txt" "$D/Diktat.zip" "$D/Diktat.dmg"
curl -fsSL https://github.com/Skael-GmbH/diktat/releases/latest/download/version.txt
# Laeuft hier auch der Einladungsserver, bekommt er das DMG, in das er je Person den Code schreibt.
DATEN="${DIKTAT_ORDNER:-$HOME/.diktat-server}/daten"
if [ -d "$DATEN" ]; then rsync -az "$MAC":Projects/diktat/dist/Einladung.dmg "$DATEN/Diktat.dmg"; echo "Einladungsserver: Version $N"; fi
