"""Behemoth's mTLS-only, Node-only Teleport enrollment endpoint."""

import json
import os
import re
import ssl
import subprocess
import time
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path


UUID = r"[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}"
ISSUED = {}


def tctl(*args):
    return subprocess.run(
        [os.environ["DOCKER"], "exec", "teleport-control-plane", "/usr/local/bin/tctl", *args],
        check=True, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=8,
    ).stdout


class Issuer(HTTPServer):
    def get_request(self):
        conn, addr = super().get_request()
        conn.settimeout(5)
        try:
            return self.tls.wrap_socket(conn, server_side=True), addr
        except OSError:
            conn.close()
            raise


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass  # No request data or token output in the journal.

    def reply(self, status, payload=None):
        body = b"" if payload is None else json.dumps(payload).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        now = time.monotonic()
        for token, expires in list(ISSUED.items()):
            if expires <= now:
                del ISSUED[token]
        try:
            if self.path == "/token" and self.headers.get("Content-Length", "0") == "0":
                if len(ISSUED) >= 16:
                    return self.reply(429)
                result = json.loads(tctl("tokens", "add", "--type=node", "--ttl=3m", "--format=json"))
                ISSUED[result["token"]] = now + 180
                return self.reply(200, result)
            if self.path == "/revoke":
                length = self.headers.get("Content-Length", "")
                if not re.fullmatch(r"[0-9]{1,3}", length) or not 32 <= int(length) <= 128:
                    return self.reply(400)
                raw = self.rfile.read(int(length))
                if not re.fullmatch(rb"[a-f0-9]{32,128}", raw):
                    return self.reply(400)
                token = raw.decode()
                if token in ISSUED:
                    tctl("tokens", "rm", token)
                    del ISSUED[token]
                return self.reply(204)
        except (subprocess.SubprocessError, KeyError, ValueError):
            return self.reply(503)
        self.reply(404)

    def do_GET(self):
        match = re.fullmatch(r"/nodes/(" + UUID + r")", self.path)
        if not match:
            return self.reply(404)
        sandbox_id = match[1]
        try:
            nodes = json.loads(tctl("nodes", "ls", "--format=json", f"sandbox_id={sandbox_id}"))
            registered = any(node.get("spec", {}).get("hostname") == f"sbx-{sandbox_id}" for node in nodes or [])
            self.reply(200, {"registered": registered})
        except (subprocess.SubprocessError, ValueError, AttributeError):
            self.reply(503)


def main():
    credentials = Path(os.environ["CREDENTIALS_DIRECTORY"])
    tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    tls.minimum_version = ssl.TLSVersion.TLSv1_2
    tls.load_cert_chain(credentials / "sandbox-issuer-cert", credentials / "sandbox-issuer-key")
    tls.load_verify_locations(cafile=credentials / "sandbox-issuer-ca")
    tls.verify_mode = ssl.CERT_REQUIRED
    with Issuer(("0.0.0.0", int(os.environ["ISSUER_PORT"])), Handler) as server:
        server.tls = tls
        server.serve_forever()


if __name__ == "__main__":
    main()
