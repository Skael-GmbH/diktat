# Qualitätstest mit fremden Stimmen

Prüft, ob bei schlechtem Ton Wörter verloren gehen und ob aus Geräuschen Text entsteht. Vor jeder Änderung an Schnitt, Stille-Regel, Modell oder `TranscriberAnswer.swift` laufen lassen.

1. Auf einem Linux-Rechner in `/dev/shm/diktat-qual`: `roh/` mit FLEURS-Sätzen (google/fleurs, de_de + en_us), `wort/` mit einzelnen Wörtern, Geräusche aus ESC-50 als `wav/50-*`. Dann `python3 bau.py`.
2. `wav/` nach `~/.cache/diktat-setup/qual/wav` auf den Mac. Der Kopf muss 44 Bytes haben (`afconvert` schreibt mehr).
3. Auf dem Mac: `run.sh bauen`, dann `run.sh <name> <gruppen>`, etwa `run.sh neu-a 01 02 03`. `DIKTAT_BASE_URL=http://127.0.0.1:9` davor prüft ohne Netz.
4. JSON zurückholen, `python3 wert.py <name>`.

Stand 27.12.2026, 24 Sprecher, Wortfehler Deutsch: sauber 3 %, Telefon 4 %, Bluetooth 5 %, 45 dB leiser 4 %, Flüstern 10 %, Hall 12 %, Lärm 5 dB 12 %. Kein gesprochener Abschnitt übersprungen oder gelöscht, kein erfundener Text aus 101 Geräuschen (nur echte Laute wie „Hahaha“). Von 192 Einzelwörtern und Wortstücken bleiben 6 leer, alles halbe Silben in sehr schlechtem Ton. Ohne Netz: sauber 3,6 %, bei lautem Tippen manchmal „Vielen Dank.“. Ein voller Lauf kostet etwa 0,40 $.
