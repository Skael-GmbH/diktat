# Diktat

Diktieren auf dem Mac: **Fn halten, sprechen, loslassen.** Der Text steht im Feld, in dem du gerade schreibst. Verlauf und Zustand sitzen in der Notch.

- Fn halten: sprechen, solange du drückst
- Fn zweimal: freihändig, Fn oder Enter beendet
- Lieber antippen? Unter „…“ gibt es „Fn antippen statt halten“: einmal tippen startet, noch einmal beendet
- Transkribiert schon während du sprichst, der Text ist meist nach etwa einer Sekunde da
- Fällt das Netz aus, übernimmt ein lokales Modell (optional, 1,1 GB)
- Jede Aufnahme bleibt auf dem Mac gespeichert, bis du sie löschst

Ab macOS 14, Apple-Chip.

## Installieren

**Fertige App:** eine Zeile im Terminal. Sie [lädt Diktat](https://diktat.skael.de/los), legt es in „Programme“ und startet es, ohne dass macOS warnt:

```sh
curl -fsSL https://diktat.skael.de/los | sh
```

Oder [Diktat.dmg](https://github.com/Skael-GmbH/diktat/releases/latest/download/Diktat.dmg) laden, öffnen und auf Diktat doppelklicken. Apple hat Diktat noch nicht geprüft, deshalb hält macOS die Datei an: „Fertig“ klicken, dann in den Systemeinstellungen unter „Datenschutz & Sicherheit“ auf „Dennoch öffnen“. [Hier mit Bildern](https://diktat.skael.de/#steps). In „Programme“ zieht es danach selbst um.

Diktat führt dich durch den Rest und aktualisiert sich danach selbst: Einmal je Stunde fragt es GitHub nach einer neuen Version, nimmt sie nur mit unserer Signatur an und startet neu, wenn gerade niemand am Mac sitzt. Sofort geht es unter „…“ mit „Jetzt aktualisieren“.

**Selbst bauen** (ohne automatische Updates):

```sh
xcode-select --install        # falls noch nicht da
git clone https://github.com/Skael-GmbH/diktat && cd diktat
./install.sh
```

Ein Fenster führt durch Zugang, Mikrofon und Fn-Taste und springt von selbst weiter. Für die Fn-Taste ziehst du das umrandete Symbol in die Liste „Bedienungshilfen“. Unter macOS 27.3 heißt sie „Umgehen von Schutzfunktionen für System und Apps“, und Apple zeigt vor der Freigabe fünf Warnungen, wie bei jeder App, die Text in andere Apps einsetzt.

**Fn gehört schon einer anderen App?** Diktat stellt das Emoji-Fenster beim Einrichten ab (Emojis: ⌃ ⌘ Leertaste). Fängt eine andere App die Taste ab, holt es sie zurück. Nimmt eine zweite Diktier-App gleichzeitig auf, sagt es dir, welche.

## Zugang: zwei Wege

**Eigener OpenRouter-Schlüssel.** Unter [openrouter.ai/settings/keys](https://openrouter.ai/settings/keys) anlegen und in der App eingeben. Eine Stunde Sprache kostet etwa 0,27 $. Setz dort am besten gleich ein Limit.

**Einladung.** Wir laden dich ein und zahlen für dich. Du bekommst einen persönlichen Link. Dort kannst du es gleich im Browser ausprobieren und lädst Diktat mit deiner Einladung darin. Findet die App keine, öffnet „Im Browser anmelden“ die Seite, und die gibt den Code zurück.

## Was wohin geht

| | |
|---|---|
| Ton | an OpenRouter und von dort an OpenAI, mit Einladung zusätzlich durch unseren Server (`diktat.skael.de`). Der speichert weder Ton noch Text. |
| Aufnahmen und Texte | bleiben in `~/Library/Application Support/Diktat` |
| Kopiertes und Screenshots | stehen im Verlauf und bleiben auf deinem Mac. Abschalten unter „…“. Passwörter aus Passwortmanagern und Zugangsschlüssel merkt es sich nie. |
| Zustand | nur mit Einladung: einmal je Stunde Version, Freigaben, Zähler und Fehlermeldungen an unseren Server, damit wir Fehler bemerken. Kein Ton, keine Texte, nichts Kopiertes. |
| Problem melden | zeigt dir den ganzen Bericht, bevor er rausgeht. Kein Ton, keine Texte. Ohne Einladung wird er kopiert, für ein Issue hier. |

Eine Sicherheitslücke gefunden? Bitte nicht als Issue, sondern über „Security → Report a vulnerability“.

## Entwickeln

`CONTRACT.md` erklärt Aufbau und Regeln. `.build/Diktat --test` prüft die Logik, `qualitaet/` die Erkennung bei schlechtem Ton. `./dmg.sh` baut das Paket zum Weitergeben, `./release.sh "Was neu ist"` verteilt es an alle.

MIT-Lizenz. Das lokale Modell ist [whisper.cpp](https://github.com/ggml-org/whisper.cpp) (MIT).
