"""Serve exactly one disposable, signed Windows release on loopback TLS."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import shutil
import ssl
import sys


release = Path(sys.argv[1]).resolve(strict=True)
packages = list(release.glob('*-full.nupkg'))
if len(packages) != 1:
    raise RuntimeError('The disposable feed must contain exactly one package')
feed = release / 'Cra-updates-win-x64.json'
files = {f'/{path.name}': path for path in [feed, *packages]}


class Handler(BaseHTTPRequestHandler):
    def log_message(self, format, *args):
        super().log_message('%s %s', self.headers.get('User-Agent', '-'), format % args)

    def do_GET(self):
        path = files.get(self.path)
        if not path or not path.is_file():
            self.send_error(404)
            return
        with path.open('rb') as content:
            self.send_response(200)
            self.send_header('Content-Type', 'application/json' if path == feed else 'application/octet-stream')
            self.send_header('Content-Length', str(path.stat().st_size))
            self.end_headers()
            shutil.copyfileobj(content, self.wfile, length=256 * 1024)


with ThreadingHTTPServer(('127.0.0.1', int(sys.argv[2])), Handler) as server:
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.minimum_version = ssl.TLSVersion.TLSv1_2
    context.load_cert_chain(sys.argv[3], sys.argv[4])
    server.socket = context.wrap_socket(server.socket, server_side=True)
    server.serve_forever()
