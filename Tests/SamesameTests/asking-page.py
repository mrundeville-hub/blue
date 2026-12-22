# A site that asks: a name and a password (blue / 1504) at /, a session cookie, a page that minds being left at /text,
# and what cookies came at /cookie.
# With a folder as argument it speaks HTTPS with a certificate it has just made for itself. Prints its port.
import base64, http.server, ssl, subprocess, sys
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(s):
        ok = s.headers.get('Authorization') == 'Basic ' + base64.b64encode(b'blue:1504').decode()
        free = s.path != '/' or len(sys.argv) > 1
        s.send_response(200 if ok or free else 401)
        if not (ok or free): s.send_header('WWW-Authenticate', 'Basic realm="Box"')
        s.send_header('Content-Type', 'text/html; charset=utf-8')
        s.send_header('Set-Cookie', 'visit=one; HttpOnly; SameSite=Strict')
        s.end_headers()
        if s.path == '/cookie': return s.wfile.write(('kept: ' + str(s.headers.get('Cookie'))).encode())
        s.wfile.write(b"<title>Text</title><input id=i><script>onbeforeunload = e => { if (i.value) e.preventDefault() }</script>" if s.path == '/text' else b"<title>In</title>in" if ok or free else b"<title>Out</title>out")
    def log_message(s, *a): pass
srv = http.server.ThreadingHTTPServer(('127.0.0.1', 0), H)
if len(sys.argv) > 1:
    d = sys.argv[1]
    subprocess.run(['/usr/bin/openssl', 'req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '30', '-subj', '/CN=box', '-keyout', d + '/k', '-out', d + '/c'], check=True, stderr=subprocess.DEVNULL)
    c = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); c.load_cert_chain(d + '/c', d + '/k')
    srv.socket = c.wrap_socket(srv.socket, server_side=True)
print(srv.server_port, flush=True)
srv.serve_forever()
