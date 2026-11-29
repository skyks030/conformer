#!/usr/bin/env python3
"""Fake-GitHub-API für Update-Tests. Szenario = Repo-Name im Pfad:
  /repos/<owner>/<scenario>/releases/latest
Szenarien: newer, same, older, restart, noasset, missing(404), limited(403),
           garbage, slow, servererror(500), wrongasset
  /dl/<datei>    liefert Dateien aus dem Ordner --files
Aufruf: fake_github.py <port-datei> <files-dir> <current-version> <new-version>
"""
import http.server, json, os, sys, time, socketserver

PORT_FILE, FILES, CURRENT, NEW = sys.argv[1:5]

def release(tag, asset_name=None, body="Testrelease", route="dl"):
    port = Handler.port
    assets = []
    if asset_name:
        assets.append({"name": asset_name,
                       "browser_download_url": f"http://127.0.0.1:{port}/{route}/{asset_name}"})
    # absichtlich hübsch formatiert wie die echte API (Zeilenumbrüche, Einrückung)
    return json.dumps({"tag_name": tag, "html_url": f"http://x/releases/tag/{tag}",
                       "body": body, "assets": assets}, indent=2)

class Handler(http.server.BaseHTTPRequestHandler):
    port = 0
    def log_message(self, *a): pass
    def send(self, code, body, ctype="application/json"):
        data = body.encode() if isinstance(body, str) else body
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)
    def do_GET(self):
        parts = self.path.strip("/").split("/")
        if parts[0] == "dl":
            p = os.path.join(FILES, os.path.basename(self.path))
            if os.path.exists(p):
                return self.send(200, open(p, "rb").read(), "application/zip")
            return self.send(404, "{}")
        if parts[0] == "dlbroken":
            return self.send(200, b"PK\x03\x04 das ist kein gueltiges zip", "application/zip")
        if len(parts) >= 3 and parts[0] == "repos":
            s = parts[2]
            if s == "newer":   return self.send(200, release("v" + NEW, f"conformer-v{NEW}.zip"))
            if s == "restart": return self.send(200, release("v" + NEW, f"conformer-v{NEW}.zip", "Neu\r\n\r\n[requires-restart]"))
            if s == "same":    return self.send(200, release("v" + CURRENT, f"conformer-v{CURRENT}.zip"))
            if s == "older":   return self.send(200, release("v0.0.1", "conformer-v0.0.1.zip"))
            if s == "noasset": return self.send(200, release("v" + NEW))
            if s == "wrongasset": return self.send(200, release("v" + NEW, "something-else.zip"))
            if s == "broken":  return self.send(200, release("v" + NEW, f"conformer-v{NEW}.zip", route="dlbroken"))
            if s == "limited": return self.send(403, '{"message":"API rate limit exceeded"}')
            if s == "garbage": return self.send(200, "<html>kein json</html>", "text/html")
            if s == "servererror": return self.send(500, "{}")
            if s == "slow":    time.sleep(30); return self.send(200, release("v" + NEW))
        return self.send(404, '{"message":"Not Found"}')

class Server(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True

srv = Server(("127.0.0.1", 0), Handler)
Handler.port = srv.server_address[1]
with open(PORT_FILE, "w") as f: f.write(str(Handler.port))
srv.serve_forever()
