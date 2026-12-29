#!/usr/bin/env python3
"""Serve just the built game on loopback. Use a stable port to keep the same saves."""
import argparse
import functools
import http.server
import re
from pathlib import Path
from urllib.parse import urlsplit


class GameHandler(http.server.SimpleHTTPRequestHandler):
    extensions_map = dict(http.server.SimpleHTTPRequestHandler.extensions_map,
                          **{'.wasm': 'application/wasm', '.bin': 'application/octet-stream',
                             '.webmanifest': 'application/manifest+json'})

    def list_directory(self, path):
        self.send_error(404)
        return None

    def send_head(self):
        data = urlsplit(self.path)
        # The previous installer cached two HTTP representations in addition
        # to its offline copy. Retire only an exact, versioned game URL.
        if (self.headers.get('X-TE4-Retire') == 'http-pack' and
                data.path.endswith('/assets.bin') and
                re.fullmatch(r'v=[a-f0-9]{64}(?:&decode=1)?', data.query)):
            self.send_response(204)
            self.end_headers()
            return None
        # HTTP dates have one-second resolution. A quick rebuild must not
        # validate a stale worker, or the installed site may never update.
        if data.path.endswith('/offline-worker.js') and 'If-Modified-Since' in self.headers:
            del self.headers['If-Modified-Since']
        return super().send_head()

    def send_response(self, code, message=None):
        self.success = code == 200
        super().send_response(code, message)

    def end_headers(self):
        data = urlsplit(self.path)
        versioned = data.path.endswith('/assets.bin') and data.query.startswith('v=')
        if self.success and data.path.endswith('/assets.json'):
            self.send_header('X-TE4-Retire', 'http-pack')
        if versioned and self.success and data.query.endswith('&decode=1'):
            # Let the browser's network stack unpack the response directly
            # into an ArrayBuffer. The same site still runs on plain hosts.
            self.send_header('Content-Encoding', 'gzip')
            self.send_header('X-TE4-Pack', 'expanded')
        policy = 'max-age=31536000, immutable' if versioned else 'no-cache'
        if data.path.endswith('/offline-worker.js') or (versioned and not self.success):
            policy = 'no-store'
        self.send_header('Cache-Control', policy)
        self.send_header('X-Content-Type-Options', 'nosniff')
        super().end_headers()


if __name__ == '__main__':
    folder = Path(__file__).resolve().parent
    local = folder / 'site'
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--port', type=int, default=8765)
    parser.add_argument('--site', type=Path,
                        default=local if (local / 'index.html').is_file() else folder.parent / 'build/web/site')
    args = parser.parse_args()
    if not (args.site / 'index.html').is_file():
        parser.error('Build the game first with ./web/build.sh')
    handler = functools.partial(GameHandler, directory=str(args.site.resolve()))
    with http.server.ThreadingHTTPServer(('127.0.0.1', args.port), handler) as server:
        print(f'http://127.0.0.1:{server.server_port}/', flush=True)
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass
