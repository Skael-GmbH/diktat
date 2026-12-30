#!/bin/bash
# Laedt das Modell wie bei jedem, dann hoert der Mac selbst zu: ohne Netz und ohne Schluessel. Nur fuer frische Test-Macs.
O=/tmp/bilder; mkdir -p $O; D=/Applications/Diktat.app/Contents/MacOS/Diktat; schlecht=0; t() { perl -e 'alarm shift; exec @ARGV' "$@"; }
time t 200 $D --laden || exit 1
satz() { mkdir -p "/tmp/A/$1"; say -v Anna -o "/tmp/A/$1/audio.wav" --data-format=LEI16@16000 "$2"; s=$(afinfo "/tmp/A/$1/audio.wav" | awk '/estimated duration/ {print $3}')
  echo "{\"id\":\"$1\",\"startedAt\":0,\"duration\":$s,\"status\":\"done\",\"segments\":[{\"start\":0,\"end\":$s,\"voiced\":$s,\"text\":\"$2\"}]}" > "/tmp/A/$1/meta.json"; }
satz 1 "Heute Nachmittag treffen wir uns um drei Uhr am Bahnhof und fahren dann gemeinsam weiter."; satz 2 "Kannst du bitte das neue Update auf dem Server installieren und mir danach kurz Bescheid geben?"
sudo sh -c 'echo "127.0.0.1 openrouter.ai diktat.skael.de" >> /etc/hosts'
t 280 $D --messen /tmp/A | tee $O/text.jsonl; cat "$HOME/Library/Application Support/Diktat/diktat.log" | tail -8
for w in Bahnhof gemeinsam Server Bescheid; do grep -q "\"t\":\"[^\"]*$w" $O/text.jsonl && echo "ok: $w" || { echo "FEHLER: $w fehlt"; schlecht=1; }; done
[ $(grep -c '"weg":"Mac"' $O/text.jsonl) = 2 ] && echo "ok: beide vom Mac" || { echo "FEHLER: nicht vom Mac"; schlecht=1; }; exit $schlecht
