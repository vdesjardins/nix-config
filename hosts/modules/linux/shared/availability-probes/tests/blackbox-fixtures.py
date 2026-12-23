"""Loopback fixtures for the generated Blackbox Exporter modules."""

import socketserver
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


class Http(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == "/ok":
            code, body, headers = 200, b"Home Assistant", {}
        elif self.path == "/redirect":
            code, body, headers = 302, b"", {"Location": "/login"}
        elif self.path == "/unauth":
            code, body, headers = 401, b"unauthorized", {}
        elif self.path == "/wrongbody":
            code, body, headers = 200, b"<html>maintenance</html>", {}
        else:
            code, body, headers = 404, b"", {}
        self.send_response(code)
        for key, value in headers.items():
            self.send_header(key, value)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass


class Banner(socketserver.BaseRequestHandler):
    def handle(self):
        self.request.sendall(b"SSH-2.0-fixture\r\n")


if __name__ == "__main__":
    http_port, banner_port = int(sys.argv[1]), int(sys.argv[2])
    http = ThreadingHTTPServer(("127.0.0.1", http_port), Http)
    banner = socketserver.ThreadingTCPServer(("127.0.0.1", banner_port), Banner)
    threading.Thread(target=banner.serve_forever, daemon=True).start()
    http.serve_forever()
