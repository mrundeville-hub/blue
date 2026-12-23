# A site of its own for tests: prints its port, then every address asked for. /slow answers after 0.6 s, /kept with what /set? was given last.
import http.server, sys, time, urllib.parse
class H(http.server.BaseHTTPRequestHandler):
    kept = ''
    def do_GET(s):
        print(s.path, flush=True)
        if s.path.startswith('/slow'): time.sleep(.6)
        s.send_response(200); s.send_header('Content-Type', 'text/html; charset=utf-8'); s.end_headers()
        if s.path.startswith('/set?'): H.kept = urllib.parse.unquote(s.path[5:])
        if s.path.startswith('/kept'): return s.wfile.write(H.kept.encode())
        if s.path == '/agent': return s.wfile.write(f"<body data-agent='{s.headers['User-Agent']}'>".encode())
        s.wfile.write(b"<title>Site</title><h1>Hello</h1><button onclick=\"fetch('/slow').then(() => r.textContent = 'it came')\">Load</button><button onclick=\"fetch('/quick')\">Ping</button><p id=r></p><a href=/other>Other</a>")
    do_POST = do_GET
    def log_message(s, *a): pass
srv = http.server.ThreadingHTTPServer(('127.0.0.1', 0), H)
print(srv.server_port, flush=True)
srv.serve_forever()
