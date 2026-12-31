#!/bin/bash
# Versuch: Tut Diktat genau das, was die echten Tastenzeiten verlangen? Ohne Aufwaermen, damit die Test-Macs stocken wie zuvor.
sed '/^fn .1; soll "ein Tap/,$d' "$(dirname "$0")/antippen.sh" > /tmp/vorbereiten.sh; export KALT=1; . /tmp/vorbereiten.sh
mal() { n=$(wc -l < /tmp/zeuge.txt); "$@"; sleep 1.6; l=$(laeuft); echo "$1 $l $(date -u +%T) $(tail -n +$((n + 1)) /tmp/zeuge.txt | tr '\n' ' ')" >> /tmp/alle.txt; [ "$l" = 0 ] || { fn .1; sleep 1.5; [ "$(laeuft)" = 0 ] || { fn .1; sleep 1.5; }; }; }
einmal() { fn .1; }; langsam() { fn .4; }; entf() { fn .1 51; }
for r in 1 2 3 4 5 6 7 8 9 10 11 12; do [ $((r % 4)) != 0 ] || starte true; mal einmal; mal langsam; mal entf; mal einmal; done
python3 - <<'P'
# Dieselben Regeln wie FnGesture mit `single`, aus den Zeitstempeln gerechnet
def soll(ev):
    z, t0, kette, an = "ruhe", 0, False, 0
    for art, t in ev:
        if z in ("los", "aus") and t - t0 >= .345: an = 0; z = "ruhe"
        if art == "ab":
            if z == "ruhe": z, t0, kette, an = "ab", t, False, 1
            elif z == "los": z, t0, kette = "ab", t, True
            elif z == "zu": z, t0, kette, an = ("aus", t, False, 0) if t - t0 >= .35 else ("ab", t, True, 1)
        elif z == "aus": t0 = t
        elif z == "ab": z, t0 = ("zu", t) if t - t0 < .6 else ("los", t)
    return 0 if z == "los" else an
falsch = daneben = 0
for zeile in open("/tmp/alle.txt"):
    w = zeile.split(); ev = [(a, float(t)) for a, t in zip(w[3::2], w[4::2])]
    s = 0 if w[0] == "entf" else soll(ev); d = " ".join("%.2f" % (b[1] - a[1]) for a, b in zip(ev, ev[1:]))
    if s != int(w[1]): falsch += 1; print("FALSCH", w[2], w[0], "laeuft", w[1], "soll", s, "| Abstaende", d)
    elif s != 1 and w[0] != "entf": daneben += 1; print("DANEBEN", w[0], "endete zu Recht | Abstaende", d)
print("GESAMT", sum(1 for _ in open("/tmp/alle.txt")), "Diktat falsch:", falsch, "Test-Mac daneben:", daneben)
P
grep -vE "nicht gesendet|: mute" "$D/diktat.log" | cut -c1-150
