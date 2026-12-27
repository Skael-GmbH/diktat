# Diktat

Diktieren auf dem Mac: **Fn halten, sprechen, loslassen.** Der Text steht im Feld, in dem du gerade schreibst. Verlauf und Zustand sitzen in der Notch.

- Fn halten: sprechen, solange du drückst
- Fn zweimal: freihändig, Fn oder Enter beendet
- Transkribiert schon während du sprichst, der Text ist meist nach etwa einer Sekunde da
- Fällt das Netz aus, übernimmt ein lokales Modell (optional, 1,1 GB)
- Jede Aufnahme bleibt auf dem Mac gespeichert, bis du sie löschst

Ab macOS 14, Apple-Chip.

## Installieren

**Fertige App:** [Diktat.dmg](https://github.com/Skael-GmbH/diktat/releases/latest/download/Diktat.dmg) laden, Diktat in „Programme“ ziehen, dort öffnen. Sie aktualisiert sich selbst: Einmal je Stunde fragt sie GitHub nach einer neuen Version, nimmt sie nur mit unserer Signatur an und startet neu, wenn gerade niemand am Mac sitzt.

**Selbst bauen** (ohne automatische Updates):

```sh
xcode-select --install        # falls noch nicht da
git clone https://github.com/Skael-GmbH/diktat && cd diktat
./install.sh
```

Danach fragt macOS nach Mikrofon und Bedienungshilfen, und Diktat nach deinem Zugang.

## Zugang: zwei Wege

**Eigener OpenRouter-Schlüssel.** Unter [openrouter.ai/settings/keys](https://openrouter.ai/settings/keys) anlegen und in der App eingeben. Eine Stunde Sprache kostet etwa 0,27 $. Setz dort am besten gleich ein Limit.

**Einladungscode.** Jemand betreibt den Server aus [`server/`](server/) und zahlt für dich. Du bekommst einen Code, der mit `dk_` beginnt.

## Selbst einladen

Der OpenRouter-Schlüssel liegt nur auf deinem Server. Codes können nichts außer diktieren, haben ein Monatslimit und lassen sich sofort sperren.

```sh
mkdir -p ~/.diktat-server/{geheim,daten} && chmod -R 700 ~/.diktat-server
# geheim/openrouter: dein OpenRouter-Schlüssel, geheim/tunnel: Token eines Cloudflare-Tunnels auf http://web:8080
printf 'DIKTAT_ORDNER=%s\nDIKTAT_UID=%s\n' ~/.diktat-server "$(id -u)" > ~/.diktat-server/env
docker compose --env-file ~/.diktat-server/env -f server/compose.yml up -d
docker exec diktat-web-1 python -I /server.py neu "Mama" 3     # Code mit 3 $ im Monat
docker exec diktat-web-1 python -I /server.py liste
```

Die Adresse deines Servers steht in `Sources/DiktatCore/Transcriber.swift` (`diktat.skael.de` ersetzen).

## Was wohin geht

| | |
|---|---|
| Ton | an OpenRouter und von dort an OpenAI, mit Einladungscode zusätzlich durch den Server des Gastgebers. Der speichert weder Ton noch Text. |
| Aufnahmen und Texte | bleiben in `~/Library/Application Support/Diktat` |
| Kopiertes | wird nur gemerkt, wenn du es unter „…“ einschaltest. Passwörter aus Passwortmanagern und Zugangsschlüssel nie. |
| Problem melden | zeigt dir den ganzen Bericht, bevor er rausgeht. Kein Ton, keine Texte. Ohne Einladungscode wird er kopiert, für ein Issue hier. |

Eine Sicherheitslücke gefunden? Bitte nicht als Issue, sondern über „Security → Report a vulnerability“.

## Entwickeln

`CONTRACT.md` erklärt Aufbau und Regeln. `.build/Diktat --test` und `python3 server/test_server.py` prüfen die Logik, `qualitaet/` die Erkennung bei schlechtem Ton. `./dmg.sh` baut das Paket zum Weitergeben, `./release.sh "Was neu ist"` verteilt es an alle.

MIT-Lizenz. Das lokale Modell ist [whisper.cpp](https://github.com/ggml-org/whisper.cpp) (MIT).
