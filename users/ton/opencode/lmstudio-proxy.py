#!/usr/bin/env python3
"""Small proxy in front of LM Studio for OpenCode.

LM Studio rejects tool definitions whose JSON schema is an object without
"properties" (e.g. OpenCode's browser_tabs_list: {"type": "object",
"propertyNames": {...}}), failing the whole request with invalid_type on
tools[N].function.parameters.properties. This proxy adds "properties": {}
to such schemas and forwards everything else unchanged, streaming included.

Env: LMSTUDIO_PROXY_LISTEN (default 127.0.0.1:1236),
     LMSTUDIO_PROXY_UPSTREAM (default http://127.0.0.1:1234).
"""

import http.client
import json
import os
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit

LISTEN = os.environ.get("LMSTUDIO_PROXY_LISTEN", "127.0.0.1:1236")
UPSTREAM = urlsplit(os.environ.get("LMSTUDIO_PROXY_UPSTREAM", "http://127.0.0.1:1234"))
HOP = {"connection", "keep-alive", "proxy-connection", "transfer-encoding", "te",
       "trailer", "upgrade", "content-length", "host"}


def fix_schema(node):
    """Give every object schema a "properties" map; return how many were fixed."""
    fixed = 0
    if isinstance(node, dict):
        if node.get("type") == "object" and not isinstance(node.get("properties"), dict):
            node["properties"] = {}
            fixed += 1
        for value in node.values():
            fixed += fix_schema(value)
    elif isinstance(node, list):
        for value in node:
            fixed += fix_schema(value)
    return fixed


def fix_body(raw):
    try:
        body = json.loads(raw)
    except ValueError:
        return raw, 0
    if not isinstance(body, dict) or not isinstance(body.get("tools"), list):
        return raw, 0
    fixed = 0
    for tool in body["tools"]:
        if isinstance(tool, dict):
            params = (tool.get("function") or {}).get("parameters")
            if params is None and isinstance(tool.get("function"), dict):
                tool["function"]["parameters"] = params = {"type": "object"}
            fixed += fix_schema(params)
    if not fixed:
        return raw, 0
    return json.dumps(body).encode(), fixed


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *args):
        sys.stderr.write("%s %s\n" % (self.address_string(), fmt % args))

    def _proxy(self):
        length = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(length) if length else b""
        if raw and "json" in (self.headers.get("Content-Type") or ""):
            raw, fixed = fix_body(raw)
            if fixed:
                sys.stderr.write("fixed %d tool schema(s) in %s\n" % (fixed, self.path))

        headers = {k: v for k, v in self.headers.items() if k.lower() not in HOP}
        if raw or self.command in ("POST", "PUT", "PATCH"):
            headers["Content-Length"] = str(len(raw))
        conn = http.client.HTTPConnection(UPSTREAM.hostname, UPSTREAM.port or 80, timeout=3600)
        try:
            conn.request(self.command, self.path, body=raw or None, headers=headers)
            resp = conn.getresponse()
        except OSError as err:
            msg = json.dumps({"error": "LM Studio unreachable: %s" % err}).encode()
            self.send_response(502)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(msg)))
            self.end_headers()
            self.wfile.write(msg)
            return

        self.send_response(resp.status, resp.reason)
        for k, v in resp.getheaders():
            if k.lower() not in HOP:
                self.send_header(k, v)
        self.send_header("Transfer-Encoding", "chunked")
        self.end_headers()
        try:
            while True:
                chunk = resp.read1(65536)
                if not chunk:
                    break
                self.wfile.write(b"%x\r\n%s\r\n" % (len(chunk), chunk))
                self.wfile.flush()
            self.wfile.write(b"0\r\n\r\n")
            self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError):
            self.close_connection = True
        finally:
            conn.close()

    do_GET = do_POST = do_PUT = do_PATCH = do_DELETE = do_OPTIONS = _proxy


def main():
    host, port = LISTEN.rsplit(":", 1)
    server = ThreadingHTTPServer((host, int(port)), Handler)
    server.daemon_threads = True
    sys.stderr.write("lmstudio-proxy %s -> %s\n" % (LISTEN, UPSTREAM.geturl()))
    server.serve_forever()


if __name__ == "__main__":
    main()
