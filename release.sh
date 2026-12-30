#!/bin/bash
# Neue Version fuer alle: ./release.sh "Was neu ist".
# Erst proben:             ./release.sh --vorab "Was neu ist"   bekommt nur, wer in der Verwaltung „Vorabversionen“ anhat
#                          ./release.sh --fuer-vorab v13        ein mit --probe gebautes, geprueftes Paket geht an dieselben
#                          ./release.sh --fuer-alle v13         genau dieses gepruefte Paket geht an alle
# Haben alle „Vorabversionen“ an: ./release.sh --probe "Was neu ist" laedt nur hoch, dann auf frischen Macs pruefen, dann --fuer-alle.
# Baut auf dem Mac ($DIKTAT_MAC, Befehl der dort etwas ausfuehrt und rsync-Ziel),
# veroeffentlicht von hier auf GitHub. Jede App holt sie sich binnen gut einer Stunde und startet neu, sobald niemand davor sitzt.
set -euo pipefail
cd "$(dirname "$0")"
early() { D=$(mktemp -d); echo "$1" > "$D/version.txt"; gh release upload vorab "$D/version.txt" --clobber; rm -rf "$D"; }
if [ "${1:-}" = --fuer-vorab ]; then gh release view "${2:?Welche? Etwa v13}" --json tagName -q .tagName; early "${2#v}"; exit; fi
if [ "${1:-}" = --fuer-alle ]; then gh release edit "${2:?Welche? Etwa v13}" --prerelease=false --latest; exit; fi
VORAB=; case "${1:-}" in --vorab|--probe) VORAB=$1; shift;; esac
MAC="${DIKTAT_MAC:-mac}"; NOTES="${1:?Was ist neu? In einem Satz.}"
[ -z "$(git status --porcelain)" ] || { echo "Es gibt Aenderungen ohne Commit"; exit 1; }
B=main; [ -z "$VORAB" ] || B=$(git branch --show-current)    # an alle geht nur, was auf main steht
git fetch -q origin; [ "$(git rev-parse HEAD)" = "$(git rev-parse "origin/$B")" ] || { echo "HEAD ist nicht origin/$B, erst pushen"; exit 1; }
N=$(git rev-list --count HEAD); TAG="v$N"
! gh release view "$TAG" >/dev/null 2>&1 || { echo "$TAG gibt es schon"; exit 1; }
rsync -az --delete --exclude .git --exclude .build --exclude .whisper --exclude dist ./ "$MAC":Projects/diktat/
"$MAC" "cd Projects/diktat && DIKTAT_BUILD=$N DIKTAT_DEVELOPER_ID='${DIKTAT_DEVELOPER_ID:-}' ./dmg.sh"
D=$(mktemp -d); trap 'rm -rf "$D"' EXIT
rsync -az "$MAC":Projects/diktat/dist/Diktat.zip "$MAC":Projects/diktat/dist/Diktat.dmg "$MAC":Projects/diktat/dist/Einladung.dmg "$D/"
echo "$N" > "$D/version.txt"
# Einladung.dmg holt sich der Einladungsserver und schreibt je Person den Code hinein.
# gh legt erst einen Entwurf an und veroeffentlicht, wenn alles hochgeladen ist: keine App sieht eine halbe Version.
gh release create "$TAG" ${VORAB:+--prerelease} --target "$(git rev-parse HEAD)" --title "Diktat $N" --notes "$NOTES" "$D/version.txt" "$D/Diktat.zip" "$D/Diktat.dmg" "$D/Einladung.dmg"
[ "$VORAB" != --probe ] || { echo "Zum Pruefen: $TAG"; exit; }
[ -z "$VORAB" ] || { gh release view vorab >/dev/null 2>&1 || gh release create vorab --prerelease --title "Vorab" --notes "Zeigt auf die neueste Vorabversion."; early "$N"; echo "Vorab: $TAG"; exit; }
curl -fsSL https://github.com/Skael-GmbH/diktat/releases/latest/download/version.txt
