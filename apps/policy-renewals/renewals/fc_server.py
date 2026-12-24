"""HTTP wrapper for Alibaba Cloud Function Compute: `python -m renewals.fc_server`.

A timer trigger calls a custom container with POST /invoke, and passes the
temporary credentials of the function's RAM role in request headers.
"""

import json
import os
import traceback
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from . import job

CREDENTIAL_HEADERS = ("x-fc-access-key-id", "x-fc-access-key-secret", "x-fc-security-token")


class Handler(BaseHTTPRequestHandler):
    def _reply(self, status: int, body: dict) -> None:
        data = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self) -> None:
        self._reply(*((200, {"status": "ok"}) if self.path == "/healthz" else (404, {"error": "Not found"})))

    def do_POST(self) -> None:
        self.rfile.read(int(self.headers.get("Content-Length", 0)))  # timer payload, not used
        if self.path != "/invoke":
            return self._reply(404, {"error": "Not found"})
        values = tuple(self.headers.get(name, "") for name in CREDENTIAL_HEADERS)
        try:
            self._reply(200, job.run(oss_credentials=values if all(values) else None))
        except Exception:
            traceback.print_exc()
            self._reply(500, {"error": "Renewal run failed, see the function log"})

    def log_message(self, *args) -> None:
        """Requests are already logged by the platform."""


def main() -> None:
    ThreadingHTTPServer(("", int(os.environ.get("PORT", "8080"))), Handler).serve_forever()


if __name__ == "__main__":
    main()
