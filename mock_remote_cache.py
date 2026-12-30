#!/usr/bin/env python3
"""Minimal HTTP/1.1 Bazel Remote Cache with /_evict_cas endpoint."""

import http.server
import socketserver
import sys
import threading

LOCK = threading.Lock()
AC, CAS = {}, {}


class Server(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
    allow_reuse_address = True
    request_queue_size = 1024


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *args):
        pass

    def _send(self, code, body=b""):
        self.send_response(code)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if body:
            self.wfile.write(body)

    def do_GET(self):
        store = AC if self.path.startswith("/ac/") else CAS if self.path.startswith("/cas/") else None
        if store is None:
            return self._send(404)
        with LOCK:
            val = store.get(self.path)
        self._send(200, val) if val is not None else self._send(404)

    def do_PUT(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", "0")))
        store = AC if self.path.startswith("/ac/") else CAS if self.path.startswith("/cas/") else None
        if store is None:
            return self._send(404)
        with LOCK:
            store[self.path] = body
        self._send(200)

    def do_POST(self):
        self.rfile.read(int(self.headers.get("Content-Length", "0")))
        if self.path == "/_evict_cas":
            with LOCK:
                n = len(CAS)
                CAS.clear()
            return self._send(200, ("evicted %d CAS blobs\n" % n).encode())
        self._send(404)


if __name__ == "__main__":
    srv = Server(("127.0.0.1", 0), Handler)
    open(sys.argv[1], "w").write(str(srv.server_address[1]))
    srv.serve_forever()
