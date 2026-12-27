"""python3 server/test_server.py: der Schluessel darf nie nach aussen, und ein Code darf nur transkribieren."""
import base64, http.client, json, os, subprocess, sys, tempfile, threading, time
from http.server import BaseHTTPRequestHandler, HTTPServer, ThreadingHTTPServer
here, tmp = os.path.dirname(os.path.abspath(__file__)), tempfile.mkdtemp()
SECRET = "sk-or-v1-GEHEIM" + "x" * 30
seen, mode, outside = [], {"m": "ok"}, []


class Up(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"]))); seen.append((self.headers["Authorization"], body)); m = mode["m"]
        if m == "slow": time.sleep(1)
        if m == "redirect": self.send_response(307); self.send_header("Location", "http://127.0.0.1:%d/dieb" % self.server.server_port); self.end_headers(); return
        out = {"text": "Hallo", "usage": {"cost": 0.4, "seconds": 9}} if m in ("ok", "slow") else {"error": {"message": f"Key {SECRET} limit, user_123", "code": 403}}
        data = json.dumps(out).encode(); self.send_response(200 if m in ("ok", "slow", "err200") else 403); self.send_header("X-Key", SECRET); self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data)


up = ThreadingHTTPServer(("127.0.0.1", 0), Up); threading.Thread(target=up.serve_forever, daemon=True).start()
open(tmp + "/key", "w").write(SECRET + "\n"); port = 18791
env = {**os.environ, "DIKTAT_UPSTREAM": f"http://127.0.0.1:{up.server_port}/x", "DIKTAT_SCHLUESSEL": tmp + "/key", "DIKTAT_DB": tmp + "/d.db", "DIKTAT_DMG": tmp + "/x.dmg", "PORT": str(port)}
cli = lambda *a: subprocess.run([sys.executable, here + "/server.py", *a], env=env, capture_output=True, text=True)
mama, papa = cli("neu", "Mama Muster", "1").stdout.split()[0], cli("neu", "Papa", "50").stdout.split()[0]
log = open(tmp + "/log", "w"); srv = subprocess.Popen([sys.executable, here + "/server.py", "start"], env=env, stdout=log, stderr=log)
GOOD = {"input_audio": {"data": base64.b64encode(b"ton" * 99).decode(), "format": "m4a"}, "language": "de", "prompt": "Namen"}


def call(method, path, code=None, body=None, raw=None, head=None):
    c = http.client.HTTPConnection("127.0.0.1", port, timeout=20); data = raw if raw is not None else json.dumps(body).encode() if body is not None else None
    c.request(method, path, data, {**({"Authorization": "Bearer " + code} if code else {}), **(head or {})}); r = c.getresponse(); text = r.read().decode()
    outside.append(str(r.getheaders()) + text); return r.status, json.loads(text)


try:
    for _ in range(50):
        try: call("GET", "/gesund"); break
        except OSError: time.sleep(0.1)
    T = "/v1/audio/transcriptions"; bad = "dk_" + "A" * 43
    assert call("POST", T, mama, GOOD) == (200, {"text": "Hallo"})
    assert seen[-1][0] == "Bearer " + SECRET and seen[-1][1]["model"] == "openai/gpt-transcribe"
    # Fremdes Modell, Adresse und Zusatzfelder kommen nicht durch
    call("POST", T, papa, {**GOOD, "model": "openai/gpt-5-pro", "provider": {"x": 1}, "messages": [], "stream": True})
    assert set(seen[-1][1]) == {"model", "temperature", "input_audio", "language", "prompt"} and seen[-1][1]["model"] == "openai/gpt-transcribe"
    n = len(seen)
    for code in (None, bad, "dk_", SECRET, mama[:-1], "' or 1=1 --"): assert call("POST", T, code, GOOD)[0] == 401 and call("GET", "/v1/key", code)[0] == 401
    # Die Einladungsseite: fuer alle gleich, ohne Namen, nur mit ihrem eigenen Skript
    c = http.client.HTTPConnection("127.0.0.1", port, timeout=20); c.request("GET", "/"); r = c.getresponse(); page = r.read().decode(); outside.append(page)
    assert r.status == 200 and "Mama" not in page and "sha256-" in r.getheader("Content-Security-Policy") and call("GET", "/v1/key", mama)[1]["data"]["name"] == "Mama"
    # Der eigene Download: gleiches DMG, nur der Code darin wechselt. Ohne gueltigen Code oder ohne eindeutige Stelle gibt es keins
    def dmg(body):
        c = http.client.HTTPConnection("127.0.0.1", port, timeout=20); c.request("POST", "/Diktat.dmg", body, {"Content-Type": "application/x-www-form-urlencoded"}); r = c.getresponse(); return r.status, r.read(), r
    blank, a, z = b"dk_" + b"X" * 43, os.urandom(300_000), os.urandom(200_000)
    assert dmg("code=" + mama)[0] == 503
    open(tmp + "/x.dmg", "wb").write(a + blank + z)
    for who in (mama, papa): s, b, r = dmg("code=" + who); assert s == 200 and b == a + who.encode() + z and r.getheader("Content-Disposition") == 'attachment; filename="Diktat.dmg"' and "no-store" in r.getheader("Cache-Control")
    assert [dmg(x)[0] for x in ("code=" + bad, "", "code=", "code=" + "x" * 300, "code=" + blank.decode())] == [401, 401, 401, 413, 401] and call("GET", "/Diktat.dmg")[0] == 404
    open(tmp + "/x.dmg", "wb").write(z + blank + a); assert dmg("code=" + papa)[1] == z + papa.encode() + a, "neue Version nicht bemerkt"
    open(tmp + "/x.dmg", "wb").write(blank + blank); assert dmg("code=" + papa)[0] == 503
    assert call("POST", "/", papa, GOOD)[0] == 404 and call("GET", "/einladung.html")[0] == 404 and call("GET", "/server.py")[0] == 404
    for path in ("/v1/chat/completions", "/v1/audio/transcriptions/../../key", "/run/secrets/openrouter", "/v1/models"): assert call("POST", path, papa, GOOD)[0] == 404 and call("GET", path, papa)[0] == 404
    for raw in (b"", b"{", b"[]", b"null", b'{"input_audio":1}', b'{"input_audio":{"data":"%%","format":"wav"}}', b'{"input_audio":{"data":"QUJD","format":"../x"}}'): assert call("POST", T, papa, raw=raw)[0] == 400, raw
    assert call("POST", T, papa, raw=b"", head={"Content-Length": "99999999"})[0] == 413
    assert len(seen) == n, "Abgewiesenes darf nie bei OpenRouter ankommen"
    # OpenRouter meldet Fehler samt Schluessel: nichts davon nach aussen
    for m in ("err", "err200", "redirect"): mode["m"] = m; assert call("POST", T, papa, GOOD)[0] == 503
    assert all(s[1] for s in seen); mode["m"] = "ok"
    # Fehlerberichte: nur mit Code, begrenzt, ohne Steuerzeichen im Terminal
    B = "/v1/bericht"; n = len(seen)
    assert call("POST", B, bad, {"text": "x"})[0] == 401 and call("POST", B, papa, {"text": 1})[0] == 400 and call("POST", B, papa, raw=b"", head={"Content-Length": "500000"})[0] == 413
    assert [call("POST", B, papa, {"text": "Geht nicht \x1b[2J ä"})[0] for _ in range(6)] == [200] * 5 + [429] and call("POST", B, mama, {"text": "auch"}) == (200, {"nummer": 6})
    assert cli("bericht", "1").stdout == "Geht nicht ?[2J ä\n" and "Mama" in cli("berichte").stdout and "\x1b" not in cli("berichte").stdout and call("GET", B, papa)[0] == 404 and len(seen) == n
    # Limit: 1 $, je Anfrage 0,40 $
    assert abs(call("GET", "/v1/key", mama)[1]["data"]["limit_remaining"] - 0.6) < 1e-6
    call("POST", T, mama, GOOD); call("POST", T, mama, GOOD); assert call("POST", T, mama, GOOD)[0] == 402 and call("GET", "/v1/key", mama)[1]["data"]["limit_remaining"] == 0
    # Nebeneinander: hoechstens sechs, der Rest wartet
    mode["m"] = "slow"; got = []; ts = [threading.Thread(target=lambda: got.append(call("POST", T, papa, GOOD)[0])) for _ in range(9)]
    [t.start() for t in ts]; [t.join() for t in ts]; assert sorted(got) == [200] * 6 + [429] * 3, got
    mode["m"] = "ok"; cli("sperren", "Papa"); assert call("POST", T, papa, GOOD)[0] == 401
    log.flush(); inside = open(tmp + "/log").read() + cli("liste").stdout; dbfile = open(tmp + "/d.db", "rb").read()
    for s in outside: assert SECRET not in s and "GEHEIM" not in s and "user_123" not in s
    assert "GEHEIM" not in inside and "Hallo" not in inside and mama.encode() not in dbfile and b"Hallo" not in dbfile
    print("ok,", len(outside), "Antworten geprueft"); print(cli("liste").stdout, end="")
finally: srv.kill()
