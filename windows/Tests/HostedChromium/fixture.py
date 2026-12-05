"""Loopback DOM fixture for the hosted Chromium component test."""

from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import sys


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path.startswith("/privacy/") and self.path[9:] in ("initial", "protected", "repeat", "restored"):
            self.reply_html(b"""<!doctype html><meta charset=utf-8><canvas width=128 height=64></canvas><script>
const c = document.querySelector('canvas'), g = c.getContext('2d');
for (let x = 0; x < 128; x++) {
  g.fillStyle = 'rgb(' + (x * 7 % 256) + ',' + (x * 19 % 256) + ',' + (x * 41 % 256) + ')';
  g.fillRect(x, 0, 1, 64);
}
const data = c.toDataURL(); let hash = 2166136261;
for (let i = 0; i < data.length; i++) hash = Math.imul(hash ^ data.charCodeAt(i), 16777619);
document.title = 'Cra canvas ' + (hash >>> 0);
</script>""")
            return
        if self.path not in ("/first", "/second", "/external"):
            self.send_error(404)
            return
        page = self.path[1:]
        html = f"""<!doctype html><meta charset=utf-8><title>loading</title>
<style>html,body{{margin:0;width:100%;height:100%}} body{{background:#063cdc}}
#panel{{position:absolute;width:50%;height:100%;background:#e72416}}</style>
<script>addEventListener('DOMContentLoaded', () => {{
const panel = document.createElement('div'); panel.id = 'panel'; panel.textContent = 'WindowNeedle windowneedle WindowNeedle'; document.body.append(panel);
requestAnimationFrame(() => requestAnimationFrame(() => document.title = 'Cra DOM {page}'));
}});</script><body></body>""".encode()
        self.reply_html(html)

    def reply_html(self, html):
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(html)))
        self.end_headers()
        self.wfile.write(html)


with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
    address = Path(sys.argv[1])
    pending = address.with_suffix(".tmp")
    pending.write_text(f"http://127.0.0.1:{server.server_port}", encoding="ascii")
    pending.replace(address)
    server.serve_forever()
