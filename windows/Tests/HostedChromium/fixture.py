"""Loopback DOM fixture for the hosted Chromium component test."""

from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import io
import json
import math
import ssl
import struct
import sys
import threading
import wave
import time
import zlib


def app_icon(size):
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    header = struct.pack(">2I5B", size, size, 8, 2, 0, 0, 0)
    pixels = (b"\x00" + b"\x37\x60\xd0" * size) * size
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", zlib.compress(pixels)) + chunk(b"IEND", b"")


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path.startswith("/extension-settings-probe?"):
            self.reply_html(b"<!doctype html><title>Cra extension settings fixture</title><h1>Extension settings</h1>")
            return
        if self.path in ("/video-pip", "/video-pip?optout"):
            query = "?optout" if self.path.endswith("?optout") else ""
            self.reply_html(f"""<!doctype html><title>Video loading</title>
<iframe src="/video-pip-frame{query}" width="470" height="285"></iframe>""".encode())
            return
        if self.path in ("/video-pip-frame", "/video-pip-frame?optout"):
            self.reply_html(b"""<!doctype html><video muted autoplay width="432" height="243"></video><script>
const video = document.querySelector('video');
video.disablePictureInPicture = location.search === '?optout';
const canvas = document.createElement('canvas');
canvas.width = 432;
canvas.height = 243;
const brush = canvas.getContext('2d');
let alternate = false;
setInterval(() => {
  alternate = !alternate;
  brush.fillStyle = alternate ? '#1B8360' : '#1B8560';
  brush.fillRect(0, 0, canvas.width, canvas.height);
}, 60);
video.addEventListener('playing', () => { parent.document.title = 'Cra embedded video ready'; }, {once: true});
video.addEventListener('enterpictureinpicture', () => { parent.document.title = 'Cra embedded video in PiP'; });
video.addEventListener('leavepictureinpicture', () => { parent.document.title = 'Cra embedded video left PiP'; });
video.srcObject = canvas.captureStream(15);
</script>""")
            return
        if self.path == "/popup-source":
            self.reply_html(b"<!doctype html><title>Cra popup source</title><h1>Popup permission fixture</h1>")
            return
        if self.path == "/blocked-popup-destination":
            (Path(sys.argv[1]).parent / "blocked-popup.requested").touch()
            self.reply_html(b"<!doctype html><title>Cra popup destination</title>")
            return
        if self.path == "/page-background-color":
            self.reply_html(b"""<!doctype html><title>Cra fixture background</title>
<style>html { background: #2468ae; } div { position: fixed; right: 0; top: 0;
width: 100px; height: 80px; background: #64b574; }</style>
<h1>Page with an explicit background</h1><div></div>""")
            return
        if self.path == "/page-background-white":
            self.reply_html(b"<!doctype html><title>Cra fixture white</title><h1>No explicit background</h1>")
            return
        if self.path == "/page-background-superseded":
            time.sleep(0.5)
            self.reply_html(b"""<!doctype html><title>Superseded</title>
<style>html { background: #FD002A; }</style><h1>Superseded</h1>""")
            return
        if self.path == "http://cra-pagewatch.example/public":
            self.reply_html(b"""<!doctype html><title>Cra watched release</title>
<main><h1>Release notice</h1><p>The controlled service reports a new release version.
This content is long enough to exercise the app's original watched-page extraction
and includes the new release details for the comparison.</p></main>""")
            return
        if self.path == "http://cra-pagewatch.example/redirect":
            self.send_response(302)
            self.send_header("Location", f"http://127.0.0.1:{self.server.server_port}/page-watch-forbidden")
            self.end_headers()
            return
        if self.path == "/page-watch-cookie":
            body = b"<!doctype html><title>Cra test signed in</title>"
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Set-Cookie", "cra_watch_fixture=selected; Path=/; HttpOnly; SameSite=Lax")
            self.end_headers()
            self.wfile.write(body)
            return
        if self.path == "/page-watch-read":
            if "cra_watch_fixture=selected" not in self.headers.get("Cookie", ""):
                self.send_error(401)
                return
            self.reply_html(b"""<!doctype html><title>Isolated Windows PageWatch</title>
<main><h1>Fixture configuration update</h1>
<p>The native browser can read authenticated documents while it has no window.
This synthetic change describes a controlled release, with details a watcher
would use to distinguish the updated content from its last snapshot.</p></main>""")
            return
        if self.path == "/page-watch-forbidden":
            (Path(sys.argv[1]).parent / "page-watch-forbidden.requested").touch()
            self.send_error(500)
            return
        if self.path in ("/devtools-target-first.js", "/devtools-target-second.js"):
            script = "document.title = 'Cra mapped script ready';\n//# sourceMappingURL=" + self.path + ".map\n"
            self.reply(200, script.encode(), "text/javascript")
            return
        if self.path in ("/devtools-target-first.js.map", "/devtools-target-second.js.map"):
            key = self.path.removeprefix("/devtools-target-").removesuffix(".js.map")
            source_map = {"version": 3, "sources": ["devtools-source.ts"], "names": [], "mappings": "AAAA",
                          "sourcesContent": ["document.title = 'Cra mapped script ready';"]}
            self.reply(200, json.dumps(source_map).encode(), "application/json")
            (Path(sys.argv[1]).parent / f"devtools-map-{key}.requested").touch()
            return
        if self.path == "/media-session-tone.wav":
            track = io.BytesIO()
            sample_rate = 8000
            # A quiet 20-second tone qualifies as a normal controllable media element.
            sample = b"".join(struct.pack("<h", round(48 * math.sin(2 * math.pi * x / 40))) for x in range(40))
            with wave.open(track, "wb") as audio:
                audio.setparams((1, 2, sample_rate, 0, "NONE", "not compressed"))
                audio.writeframes(sample * (sample_rate * 20 // 40))
            self.reply(200, track.getvalue(), "audio/wav")
            return
        if self.path == "/media-session":
            self.reply_html(b"""<!doctype html><title>Cra Media Session Ready</title>
<style>button{position:fixed;left:40%;top:40%;width:20%;height:20%}</style>
<button>Play owned media</button><audio src="/media-session-tone.wav"></audio>
<script>
const player = document.querySelector('audio');
navigator.mediaSession.setActionHandler('play', () => {
  player.play().then(() => document.title = 'Cra Media Session Playing');
});
navigator.mediaSession.setActionHandler('pause', () => {
  player.pause();
  document.title = 'Cra Media Session Paused';
});
navigator.mediaSession.setActionHandler('nexttrack', () => {
  document.title = 'Cra Media Session Next';
});
document.querySelector('button').onclick = () => player.play();
</script>""")
            return
        if self.path == "/pwa/start":
            self.reply_html(b"""<!doctype html><title>Cra Loopback PWA</title>
<link rel="manifest" href="/pwa/manifest.json">
<h1>Cra Loopback PWA</h1><a href="/second">Outside the app</a>""")
            return
        if self.path == "/pwa/manifest.json":
            manifest = dict(name="Cra Loopback PWA", short_name="Cra Loopback PWA", id="/pwa/start",
                            start_url="/pwa/start", scope="/pwa/", display="standalone",
                            icons=[dict(src=f"/pwa/icon-{size}.png", sizes=f"{size}x{size}", type="image/png")
                                   for size in (192, 512)])
            self.reply(200, json.dumps(manifest).encode(), "application/manifest+json")
            return
        if self.path in ("/pwa/icon-192.png", "/pwa/icon-512.png"):
            self.reply(200, app_icon(int(self.path[10:13])), "image/png")
            return
        if self.path in {f"/filter-page-{step}" for step in range(5)}:
            step = int(self.path[-1])
            self.reply_html(f"""<!doctype html><title>Loading filter trial</title><script>
const resource = 'http://tracker.localhost:' + location.port + '/filter-resource-{step}';
fetch(resource, {{mode:'no-cors', cache:'no-store'}}).then(
    () => document.title = 'Cra resource loaded {step}',
    () => document.title = 'Cra resource blocked {step}');
</script>""".encode())
            return
        if self.path in {f"/filter-resource-{step}" for step in range(5)}:
            self.reply(200, b"loopback tracker trial", "text/plain")
            return
        if self.path == "/plugin-authenticated":
            authenticated = ("cra_plugin_fixture=selected" in self.headers.get("Cookie", "")
                             and self.headers.get("X-Cra-Fixture") == "original")
            body = b"profile cookie confirmed" if authenticated else b"sign in required"
            self.reply(200 if authenticated else 401, body, "text/plain")
            return
        if self.path == "/preview-feed":
            if "cra_plugin_fixture=selected" not in self.headers.get("Cookie", ""):
                self.reply(401, b"sign in required", "text/plain")
                return
            self.reply(200, b"<feed><fullcount>1</fullcount><entry><title>Fixture &amp; mail</title>"
                       b"<author><name>Cra fixture</name></author></entry></feed>", "application/atom+xml")
            return
        if self.path in ("/preview-redirect", "/preview-cross-origin"):
            self.send_response(302)
            destination = ("/preview-feed" if self.path == "/preview-redirect"
                           else f"http://localhost:{self.server.server_port}/preview-cross-origin-target")
            self.send_header("Location", destination)
            self.end_headers()
            return
        if self.path == "/preview-cross-origin-target":
            clean = (not self.headers.get("Cookie") and not self.headers.get("X-Cra-Fixture")
                     and self.headers["Host"].startswith("localhost:"))
            self.reply(200 if clean else 400, b"clean redirect" if clean else b"unexpected headers", "text/plain")
            return
        if self.path in ("/preview-large", "/preview-too-large"):
            size = (6 if self.path == "/preview-large" else 64) * 1024 * 1024 + 1
            self.reply(200, b"a" * size, "text/plain")
            return
        if self.path == "/plugin-redirect":
            self.send_response(302)
            self.send_header("Location", "/plugin-must-not-visit")
            self.end_headers()
            return
        if self.path == "/plugin-must-not-visit":
            (Path(sys.argv[1]).parent / "plugin.redirect-followed").touch()
            self.send_error(500)
            return
        if self.path == "/plugin-large":
            self.reply(200, b"a" * (4 * 1024 * 1024 + 1), "text/plain")
            return
        if self.path == "/plugin-cancel":
            (Path(sys.argv[1]).parent / "plugin.cancel-started").touch()
            time.sleep(1)
            self.reply(200, b"delayed", "text/plain")
            return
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
        if self.path == "/translation":
            self.reply_html("""<!doctype html><html lang="fr"><meta charset="utf-8">
<title>Cra French translation fixture</title>
<body><main>
<h1>Une promenade dans le jardin</h1>
<p>Ce matin, le soleil éclaire les arbres et les fleurs du jardin. Les oiseaux
chantent près de la fenêtre. Nous marchons tranquillement vers le vieux pont
et regardons les nuages qui passent au-dessus des maisons.</p>
<p>Après la promenade, nous retrouvons nos amis à la bibliothèque. Ensemble,
nous lisons une histoire sur un village au bord de la mer, puis nous parlons
des voyages que nous aimerions faire pendant les vacances.</p>
</main></body></html>""".encode())
            return
        if self.path in ("/adopt-tab", "/adopt-stray", "/adopt-tab-final", "/adopt-stray-final",
                         "/adopt-regular-popup", "/adopt-named-popup", "/adopt-private-popup"):
            self.reply_html(("<!doctype html><title>Cra adoption " + self.path[1:] + "</title>").encode())
            return
        if self.path == "/script-landing":
            time.sleep(0.7)
        if self.path not in ("/first", "/second", "/external", "/script-landing"):
            self.send_error(404)
            return
        page = self.path[1:]
        html = f"""<!doctype html><meta charset=utf-8><title>loading</title>
<style>html,body{{margin:0;width:100%;height:100%}} body{{background:#063cdc}}
#panel{{position:absolute;width:50%;height:100%;background:#e72416}}</style>
<script>addEventListener('DOMContentLoaded', () => {{
document.addEventListener('cra-main-world', () => {{
    if (window.craMainWorldMarker === 'app-✓') document.title = 'Cra main-world script ran';
}});
document.addEventListener('cra-synthetic-capture', () => {{
    const canvas = document.createElement('canvas');
    canvas.getContext('2d').fillRect(0, 0, 10, 10);
    const track = canvas.captureStream().getVideoTracks()[0];
    if (track?.readyState === 'live') document.title = 'Cra synthetic canvas track live';
    window.craFixtureTrack = track;
}});
document.addEventListener('fullscreenchange', () => {{
    document.title = document.fullscreenElement ? 'Cra test document fullscreen' : 'Cra test document restored';
}});
const link = document.createElement('a'); link.id = 'menu-fixture'; link.href = '/second'; link.textContent = 'Context menu fixture';
link.style.cssText = 'position:absolute;z-index:2;left:75%;top:15%;width:20%;height:15%;background:white'; document.body.append(link);
link.addEventListener('contextmenu', () => document.title = 'Cra test link context menu');
const full = document.createElement('button'); full.textContent = 'Enter fullscreen';
full.style.cssText = 'position:absolute;z-index:2;left:75%;top:32%;width:20%;height:15%';
full.addEventListener('click', () => {{
    const status = 'allowed=' + document.fullscreenEnabled + ', focused=' + document.hasFocus()
        + ', visible=' + document.visibilityState + ', user gesture=' + navigator.userActivation.isActive;
    document.title = 'Cra test fullscreen button clicked';
    document.documentElement.requestFullscreen().catch(error => {{
        document.title = 'Fullscreen rejected: ' + error.message + ' (' + status + ')';
    }});
}});
document.body.append(full);
const panel = document.createElement('div'); panel.id = 'panel'; panel.textContent = 'WindowNeedle windowneedle WindowNeedle'; document.body.append(panel);
requestAnimationFrame(() => requestAnimationFrame(() => document.title = 'Cra DOM {page}'));
}});</script><body></body>""".encode()
        self.reply(200, html, "text/html; charset=utf-8", set_cookie=page == "first")

    def reply_html(self, html):
        self.reply(200, html, "text/html; charset=utf-8")

    def reply(self, status, body, mime, set_cookie=False):
        self.send_response(status)
        self.send_header("Content-Type", mime)
        self.send_header("Content-Length", str(len(body)))
        if set_cookie:
            self.send_header("Set-Cookie", "cra_plugin_fixture=selected; Path=/; SameSite=Strict")
        try:
            self.end_headers()
            self.wfile.write(body)
        except (BrokenPipeError, ConnectionResetError, ConnectionAbortedError):
            # The size-bound and cancellation checks deliberately close requests.
            pass


def write_address(server, filename, scheme):
    address = Path(filename)
    pending = address.with_suffix(address.suffix + ".tmp")
    pending.write_text(f"{scheme}://127.0.0.1:{server.server_port}", encoding="ascii")
    pending.replace(address)


with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
    if len(sys.argv) == 5:
        tls = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(sys.argv[3], sys.argv[4])
        tls.socket = context.wrap_socket(tls.socket, server_side=True)
        threading.Thread(target=tls.serve_forever, daemon=True).start()
        write_address(tls, sys.argv[2], "https")
    write_address(server, sys.argv[1], "http")
    server.serve_forever()
