"""Loopback DOM fixture for the hosted Chromium component test."""

from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import sys


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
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
