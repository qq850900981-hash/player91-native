import http.server, socketserver, sys

KEY_BYTES = bytes(range(16))
SEG_BYTES = (b'\x47' + bytes(range(1, 188))) * 4  # 752 bytes TS-like payload

class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass
    def do_GET(self):
        ref = self.headers.get('Referer', '')
        org = self.headers.get('Origin', '')
        if ref != 'https://tangxinvlog.pro/' or org != 'https://tangxinvlog.pro':
            self.send_response(403)
            self.send_header('Content-Type', 'text/html')
            self.send_header('Content-Length', '9')
            self.end_headers()
            self.wfile.write(b'forbidden')
            return
        if self.path.startswith('/test.m3u8'):
            body = b'#EXTM3U\n#EXT-X-TARGETDURATION:6\n#EXT-X-KEY:METHOD=AES-128,URI="enc.key",IV=0x0102\n#EXTINF:6.0,\nseg0.ts\n#EXTINF:6.0,\nseg1.ts\n#EXT-X-ENDLIST\n'
            self.send_response(200)
            self.send_header('Content-Type', 'audio/x-mpegurl')
        elif self.path.startswith('/enc.key'):
            body = KEY_BYTES
            self.send_response(200)
            self.send_header('Content-Type', 'text/plain')
        elif self.path.startswith('/seg0.ts') or self.path.startswith('/seg1.ts'):
            body = SEG_BYTES
            self.send_response(200)
            # Deliberately wrong upstream MIME to verify proxy overrides it
            self.send_header('Content-Type', 'text/vnd.trolltech.linguist; charset=utf-8')
        else:
            self.send_response(404)
            self.send_header('Content-Length', '0')
            self.end_headers()
            return
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

class Threaded(socketserver.ThreadingMixIn, socketserver.TCPServer):
    allow_reuse_address = True
    daemon_threads = True

srv = Threaded(('127.0.0.1', 18923), H)
print('mock upstream listening on 18923', flush=True)
srv.serve_forever()
