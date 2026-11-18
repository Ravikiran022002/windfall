#!/usr/bin/env python3
"""Mock of the VULNERABLE behaviour of Windmill's get_log_file, for testing the reverse-proxy
layer only. It mimics the advisory: the {filename} path parameter is percent-decoded
(as axum's Path extractor does) and joined onto <TMP>/logs/ without sanitisation.

It is NOT Windmill. It proves what the proxy forwards, nothing about Windmill itself.
Usage: mock_upstream.py PORT
"""
import http.server, os, sys, urllib.parse

PREFIX = "/api/w/"
BASE = "/tmp/windmill/logs/"

class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a):
        sys.stderr.write("UPSTREAM %s\n" % self.path)

    def _send(self, code, body, ctype="text/plain"):
        self.send_response(code); self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body))); self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        raw = self.path
        if raw == "/api/version":
            return self._send(200, b"CE v1.603.0")
        if raw == "/":
            return self._send(200, b"<html><title>Windmill</title></html>", "text/html")
        if raw.startswith(PREFIX) and "/jobs_u/get_log_file/" in raw:
            seg = raw.split("/jobs_u/get_log_file/", 1)[1].split("?", 1)[0]
            name = urllib.parse.unquote(seg)
            try:
                with open(BASE + name, "rb") as fh:
                    return self._send(200, fh.read())
            except OSError:
                return self._send(404, b"not found")
        return self._send(404, b"no route")

http.server.ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
