#!/usr/bin/env python3
# A slow 4 MB file that can be continued (/file) or not (/plain). Prints its port, then each request's Range.
import http.server, sys, time
BODY = bytes(i * 7 % 251 for i in range(1 << 22))
class H(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass
    def do_GET(self):
        r = self.headers.get("Range") if self.path == "/file" else None
        start = int(r.split("=")[1].split("-")[0]) if r else 0
        print(self.path, start, flush=True)
        if self.path == "/gone": return self.send_error(404)
        self.send_response(206 if r else 200)
        self.send_header("Content-Type", "application/octet-stream")
        self.send_header("Content-Disposition", 'attachment; filename="big.bin"')
        self.send_header("Content-Length", str(len(BODY) - start))
        if self.path == "/file": self.send_header("Accept-Ranges", "bytes"); self.send_header("ETag", '"one"')
        if r: self.send_header("Content-Range", f"bytes {start}-{len(BODY) - 1}/{len(BODY)}")
        self.end_headers()
        try:
            for i in range(start, len(BODY), 65536): self.wfile.write(BODY[i:i + 65536]); time.sleep(0.015)
        except OSError: pass
s = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
print(s.server_port, flush=True)
s.serve_forever()
