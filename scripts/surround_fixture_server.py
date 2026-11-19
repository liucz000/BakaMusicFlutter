"""Loopback-only, explicit-file range server for the Android surround probe.

Usage: python scripts/surround_fixture_server.py SMALL51 LARGE51 VORBIS12 REPORT [VORBIS16]
No directory listing, arbitrary paths, device identifiers or source URLs in report.
"""
import http.server
import json
from pathlib import Path
import re
import sys


def main():
    if len(sys.argv) not in (5, 6):
        raise SystemExit(__doc__)
    files = dict(zip(['/small51', '/large51', '/vorbis12'], map(Path, sys.argv[1:4])))
    if len(sys.argv) == 6:
        files['/vorbis16'] = Path(sys.argv[5])
    if not all(p.is_file() for p in files.values()):
        raise SystemExit('Missing sample file')
    report = Path(sys.argv[4])

    class Handler(http.server.BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def do_GET(self):
            path = files.get(self.path)
            if path is None:
                self.send_error(404)
                return
            total = path.stat().st_size
            match = re.fullmatch(r'bytes=(\d+)-(\d*)', self.headers.get('Range', ''))
            start = int(match[1]) if match else 0
            end = min(int(match[2]), total-1) if match and match[2] else total-1
            if start > end:
                self.send_error(416)
                return
            self.send_response(206 if match else 200)
            self.send_header('Content-Length', str(end-start+1))
            if match:
                self.send_header('Content-Range', f'bytes {start}-{end}/{total}')
            self.end_headers()
            try:
                with path.open('rb') as stream:
                    stream.seek(start)
                    remaining = end-start+1
                    while remaining:
                        chunk = stream.read(min(65536, remaining))
                        if not chunk:
                            break
                        self.wfile.write(chunk)
                        remaining -= len(chunk)
            except (BrokenPipeError, ConnectionResetError, ConnectionAbortedError):
                pass

        def do_POST(self):
            length = int(self.headers.get('Content-Length', 0))
            if self.path != '/report' or not 0 < length <= 65536:
                self.send_error(400)
                return
            data = json.loads(self.rfile.read(length))
            report.write_text(json.dumps(data, indent=2), encoding='utf-8')
            self.send_response(204)
            self.end_headers()

    http.server.ThreadingHTTPServer(('127.0.0.1', 18764), Handler).serve_forever()


if __name__ == '__main__':
    main()
