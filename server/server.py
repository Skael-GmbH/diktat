"""Diktat-Server: transkribiert fuer eingeladene Leute ueber den OpenRouter-Schluessel des Betreibers.

Der Schluessel liegt nur hier in einer Datei. Nutzer bekommen einen eigenen Einladungscode mit Monatslimit, der nichts
anderes kann als dieses eine Modell. Ton und Text werden weder gespeichert noch protokolliert. Gespeichert werden nur
Verbrauch und Fehlerberichte, die jemand selbst abschickt.

    server.py neu "Mama" 3        Einladung mit 3 $ im Monat: Code und Link (werden nur dieses eine Mal gezeigt)
    server.py liste               wer hat wie viel verbraucht
    server.py sperren "Mama"      Code sofort ungueltig machen
    server.py berichte            die letzten Fehlerberichte
    server.py bericht 7           einen davon lesen
    server.py start               Dienst starten (gehoert hinter HTTPS)
"""
import base64, binascii, collections, hashlib, json, os, pathlib, re, secrets, sqlite3, sys, threading, time, urllib.error, urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

UPSTREAM = os.environ.get("DIKTAT_UPSTREAM", "https://openrouter.ai/api/v1/audio/transcriptions")
IMAGE = os.environ.get("DIKTAT_DMG", "/daten/Diktat.dmg")    # legt release.sh dort ab, mit BLANK an der Stelle des Codes
BLANK = b"dk_" + b"X" * 43
KEY_FILE = os.environ.get("DIKTAT_SCHLUESSEL", "/run/secrets/openrouter")
DB = os.environ.get("DIKTAT_DB", "/daten/diktat.db")
HOME = os.environ.get("DIKTAT_ADRESSE", "https://diktat.skael.de")
HERE = os.path.dirname(os.path.abspath(__file__))
with open(os.path.join(HERE, "einladung.html"), "rb") as f: PAGE = f.read()
PICTURES = {f"/bilder/{p.name}": p.read_bytes() for p in pathlib.Path(HERE, "bilder").glob("*.webp")}
SCRIPT = base64.b64encode(hashlib.sha256(re.search(rb"<script>(.*?)</script>", PAGE, re.S)[1]).digest()).decode()
PAGE_RULES = f"default-src 'none'; style-src 'unsafe-inline'; script-src 'sha256-{SCRIPT}'; connect-src 'self'; img-src 'self'; base-uri 'none'; form-action 'self'; frame-ancestors 'none'"
MODEL = "openai/gpt-transcribe"
REPORT = 400_000             # Bytes je Fehlerbericht, hoechstens 5 je Stunde und 20 aufgehoben je Person
BIGGEST = 6_000_000          # Bytes je Anfrage; die App schickt hoechstens 60 s, unkomprimiert sind das 2,6 MB
PER_MINUTE, AT_ONCE = 60, 6  # je Code
RESERVE = 0.01               # $ je laufender Anfrage vorgemerkt, damit viele zugleich das Limit nicht ueberrennen

lock = threading.Lock()
running, recent = collections.Counter(), collections.defaultdict(collections.deque)
slots = threading.BoundedSemaphore(40)
kept = 0, b"", 0


def db():
    c = sqlite3.connect(DB, timeout=10)
    c.execute("create table if not exists leute(name text primary key, code text unique, grenze real, gesperrt int default 0)")
    c.execute("create table if not exists verbrauch(name text, monat text, dollar real, sekunden real, anfragen int, primary key(name, monat))")
    c.execute("create table if not exists berichte(nummer integer primary key autoincrement, name text, zeit text, text text)")
    return c


def digest(code): return hashlib.sha256(code.encode()).hexdigest()
def month(): return time.strftime("%Y-%m", time.gmtime())


def image():
    """Das DMG und die Stelle, an die der Code kommt. Liegt einmal im Speicher, bis release.sh ein neues hinlegt."""
    global kept
    when = os.stat(IMAGE).st_mtime_ns
    if kept[0] != when:
        with open(IMAGE, "rb") as f: data = f.read()
        if data.count(BLANK) != 1: raise ValueError("DMG ohne eindeutige Stelle fuer den Code")
        kept = when, memoryview(data), data.index(BLANK)
    return kept[1:]


def person(header):
    """(Name, Rest in Dollar) oder None. Gespeichert ist nur der Hash: auch wer die Datenbank liest, hat keinen Code."""
    m = re.fullmatch(r"Bearer (dk_[A-Za-z0-9_-]{43})", header or "")
    if not m: return None
    with db() as c:
        return c.execute("select l.name, l.grenze - coalesce(v.dollar, 0) from leute l left join verbrauch v on v.name = l.name and v.monat = ?"
                         " where l.code = ? and l.gesperrt = 0", (month(), digest(m[1]))).fetchone()


def clean(body):
    """Baut die Anfrage neu auf. Nur diese Felder: sonst koennte ein Code andere, teure Modelle bezahlen lassen."""
    audio = body["input_audio"]
    if audio["format"] not in ("m4a", "wav") or not isinstance(audio["data"], str): raise ValueError
    base64.b64decode(audio["data"], validate=True)
    out = {"model": MODEL, "temperature": 0, "input_audio": {"data": audio["data"], "format": audio["format"]}}
    if re.fullmatch(r"[a-z]{2}", str(body.get("language", ""))): out["language"] = body["language"]
    if isinstance(body.get("prompt"), str): out["prompt"] = body["prompt"][:2000]
    return out


class Handler(BaseHTTPRequestHandler):
    protocol_version, server_version, sys_version, timeout = "HTTP/1.1", "diktat", "", 30

    def log_message(self, *a): pass

    def answer(self, status, body, **head):
        data = body if isinstance(body, bytes) else json.dumps(body, ensure_ascii=False).encode()
        self.send_response(status)
        for k, v in {"Content-Type": "application/json", "Content-Length": len(data), "Cache-Control": "no-store", "Connection": "close", **head}.items(): self.send_header(k, str(v))
        self.end_headers(); self.wfile.write(data); self.close_connection = True

    def fail(self, status, why, **head): self.answer(status, {"error": {"code": status, "message": why}}, **head)

    def do_GET(self):
        if self.path == "/gesund": return self.answer(200, {"ok": True})
        if self.path == "/":
            return self.answer(200, PAGE, **{"Content-Type": "text/html; charset=utf-8", "Content-Security-Policy": PAGE_RULES,
                                             "Referrer-Policy": "no-referrer", "X-Content-Type-Options": "nosniff"})
        if self.path in PICTURES: return self.answer(200, PICTURES[self.path], **{"Content-Type": "image/webp", "Cache-Control": "public, max-age=3600"})
        if self.path != "/v1/key": return self.fail(404, "Gibt es nicht")
        who = person(self.headers.get("Authorization"))
        self.answer(200, {"data": {"limit_remaining": round(max(0, who[1]), 4), "name": who[0].split()[0]}}) if who else self.fail(401, "Code ungueltig")

    def download(self):
        """Dasselbe DMG fuer alle, nur der Code darin ist der eigene. Als Formular, damit er in keiner Adresse steht."""
        length = self.headers.get("Content-Length", "")
        if not length.isdigit() or int(length) > 200: return self.fail(413, "Zu gross")
        code = self.rfile.read(int(length)).decode("ascii", "replace").removeprefix("code=").strip()
        who = person("Bearer " + code)
        if not who: return self.fail(401, "Code ungueltig")
        try: data, at = image()
        except (OSError, ValueError) as e:
            print(f"Kein DMG: {e}", file=sys.stderr, flush=True)
            return self.fail(503, "Gerade nicht erreichbar")
        self.send_response(200)
        for k, v in {"Content-Type": "application/x-apple-diskimage", "Content-Disposition": 'attachment; filename="Diktat.dmg"', "Content-Length": len(data),
                     "Cache-Control": "no-store", "X-Content-Type-Options": "nosniff", "Connection": "close"}.items(): self.send_header(k, str(v))
        self.end_headers(); self.close_connection = True
        for part in (data[:at], code.encode(), data[at + len(BLANK):]):
            for n in range(0, len(part), 65536): self.wfile.write(part[n:n + 65536])    # in Stuecken: die Zeitgrenze gilt je Schreiben
        print(f"{who[0]}: Diktat geladen", file=sys.stderr, flush=True)

    def do_POST(self):
        if self.path == "/Diktat.dmg": return self.download()
        if self.path not in ("/v1/audio/transcriptions", "/v1/bericht"): return self.fail(404, "Gibt es nicht")
        who = person(self.headers.get("Authorization"))
        if not who: return self.fail(401, "Code ungueltig")
        length = self.headers.get("Content-Length", "")
        if not length.isdigit(): return self.fail(411, "Laenge fehlt")
        if int(length) > (REPORT if self.path == "/v1/bericht" else BIGGEST): return self.fail(413, "Zu gross")
        if self.path == "/v1/bericht": return self.report(who[0], int(length))
        name, now = who[0], time.monotonic()
        with lock:
            times = recent[name]
            while times and now - times[0] > 60: times.popleft()
            if len(times) >= PER_MINUTE or running[name] >= AT_ONCE: return self.fail(429, "Zu viele Anfragen", **{"Retry-After": 5})
            if who[1] <= RESERVE * running[name]: return self.fail(402, "Monatslimit erreicht")
            times.append(now); running[name] += 1
        try:
            if not slots.acquire(timeout=5): return self.fail(503, "Ausgelastet", **{"Retry-After": 3})
            try: self.forward(name, int(length))
            finally: slots.release()
        finally:
            with lock: running[name] -= 1

    def report(self, name, length):
        try: text = json.loads(self.rfile.read(length))["text"]; assert isinstance(text, str) and text.strip()
        except (ValueError, KeyError, TypeError, AssertionError): return self.fail(400, "Bericht unlesbar")
        with db() as c:
            if c.execute("select count(*) from berichte where name = ? and zeit > strftime('%Y-%m-%dT%H:%M:%SZ', 'now', '-1 hour')", (name,)).fetchone()[0] >= 5: return self.fail(429, "Zu viele Berichte")
            number = c.execute("insert into berichte(name, zeit, text) values(?, strftime('%Y-%m-%dT%H:%M:%SZ', 'now'), ?)", (name, text)).lastrowid
            c.execute("delete from berichte where name = ? and nummer not in (select nummer from berichte where name = ? order by nummer desc limit 20)", (name, name))
        self.answer(200, {"nummer": number})

    def forward(self, name, length):
        began = time.monotonic()
        try: body = clean(json.loads(self.rfile.read(length)))
        except (ValueError, KeyError, TypeError, binascii.Error): return self.fail(400, "Anfrage unlesbar")
        with open(KEY_FILE) as f: key = f.read().strip()
        request = urllib.request.Request(UPSTREAM, json.dumps(body).encode(), {"Authorization": "Bearer " + key, "Content-Type": "application/json"})
        try:
            with opener.open(request, timeout=75) as r: got = json.loads(r.read())
            text = got["text"]; assert isinstance(text, str)
        except Exception as e:
            # Nie weiterreichen, was OpenRouter schreibt: darin koennen Angaben zu Schluessel und Konto stehen.
            status = e.code if isinstance(e, urllib.error.HTTPError) else 0
            print(f"{name}: OpenRouter {type(e).__name__} {status} nach {time.monotonic() - began:.1f} s, {length} B", file=sys.stderr, flush=True)
            return self.fail(429 if status == 429 else 503, "Gerade nicht erreichbar", **{"Retry-After": 2})
        usage = got.get("usage") or {}
        version = (re.match(r"Diktat/\d{1,6}", self.headers.get("User-Agent") or "") or [""])[0]    # so sieht man, ob ein Update ankam
        with db() as c:
            c.execute("insert into verbrauch values(?,?,?,?,1) on conflict(name, monat) do update set dollar = dollar + excluded.dollar,"
                      " sekunden = sekunden + excluded.sekunden, anfragen = anfragen + 1",
                      (name, month(), float(usage.get("cost") or RESERVE), float(usage.get("seconds") or 0)))
        print(f"{name}: ok nach {time.monotonic() - began:.1f} s, {length} B, {version}", file=sys.stderr, flush=True)
        self.answer(200, {"text": text})


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a): return None    # der Schluessel geht nur an OpenRouter, nie an ein Weiterleitungsziel


opener = urllib.request.build_opener(NoRedirect)


def main(args):
    if args[:1] == ["neu"] and len(args) == 3:
        code = "dk_" + secrets.token_urlsafe(32)
        with db() as c: c.execute("insert into leute(name, code, grenze) values(?,?,?)", (args[1], digest(code), float(args[2])))
        print(code); print(f"{HOME}/#{code}")
    elif args == ["liste"]:
        with db() as c:
            for r in c.execute("select l.name, l.grenze, l.gesperrt, coalesce(v.dollar,0), coalesce(v.sekunden,0)/60 from leute l left join verbrauch v on v.name=l.name and v.monat=? order by 1", (month(),)):
                print(f"{r[0]:20} {r[3]:.2f} von {r[1]:.2f} $  {r[4]:.0f} min{'  GESPERRT' if r[2] else ''}")
    elif args == ["berichte"]:
        with db() as c:
            for r in c.execute("select nummer, zeit, name, substr(text, 1, 90) from berichte order by nummer desc limit 30"): print(r[0], r[1], r[2], ascii(r[3]))
    elif args[:1] == ["bericht"] and len(args) == 2:
        # Fremder Text im eigenen Terminal: Steuerzeichen raus
        with db() as c:
            for r in c.execute("select text from berichte where nummer = ?", (args[1],)): print(re.sub(r"[^\n\t\x20-\x7e\xa0-\uffff]", "?", r[0]))
    elif args[:1] == ["sperren"] and len(args) == 2:
        with db() as c: print("gesperrt" if c.execute("update leute set gesperrt=1 where name=?", (args[1],)).rowcount else "kenne ich nicht")
    elif args == ["start"]:
        db(); ThreadingHTTPServer(("0.0.0.0", int(os.environ.get("PORT", 8080))), Handler).serve_forever()
    else: sys.exit(__doc__)


if __name__ == "__main__": main(sys.argv[1:])
