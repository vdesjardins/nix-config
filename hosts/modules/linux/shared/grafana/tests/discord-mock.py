"""Minimal Discord webhook receiver: stores each POST body as <dir>/<n>.json."""

import http.server
import itertools
import json
import pathlib
import sys

out = pathlib.Path(sys.argv[1])
port = int(sys.argv[2])
counter = itertools.count(1)


class Handler(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        (out / f"{next(counter):03d}.json").write_text(
            json.dumps({"path": self.path, "body": json.loads(body)})
        )
        (out / "paths").open("a").write(self.path + "\n")
        self.send_response(204)
        self.end_headers()

    def log_message(self, *args):
        pass


http.server.ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()
