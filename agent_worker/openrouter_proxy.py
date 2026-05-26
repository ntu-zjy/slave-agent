#!/usr/bin/env python3

import json
import os
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen


OPENROUTER_BASE_URL = os.getenv("OPENROUTER_BASE_URL", "https://openrouter.ai/api/v1").rstrip("/")
OPENROUTER_API_KEY = os.getenv("OPENROUTER_API_KEY", "")
APP_TITLE = os.getenv("NIUMA_PROXY_APP_TITLE", "Niuma Agent")
REFERER = os.getenv("NIUMA_PROXY_REFERER", "https://niuma.local")


class OpenRouterProxyHandler(BaseHTTPRequestHandler):
    server_version = "NiumaOpenRouterProxy/0.1"

    def do_GET(self) -> None:
        if self.path in {"/", "/health"}:
            self.send_json(200, {"ok": True, "service": "niuma-openrouter-proxy"})
            return
        self.send_json(404, {"error": "not found"})

    def do_POST(self) -> None:
        if not OPENROUTER_API_KEY.strip():
            self.send_json(500, {"error": "OPENROUTER_API_KEY is not configured"})
            return

        content_length = int(self.headers.get("Content-Length", "0"))
        body = self.rfile.read(content_length)
        target_url = OPENROUTER_BASE_URL + self.openrouter_path()

        request = Request(
            target_url,
            data=body,
            method="POST",
            headers={
                "Authorization": f"Bearer {OPENROUTER_API_KEY}",
                "Content-Type": self.headers.get("Content-Type", "application/json"),
                "HTTP-Referer": REFERER,
                "X-Title": APP_TITLE,
            },
        )

        try:
            with urlopen(request, timeout=120) as response:
                data = response.read()
                self.send_response(response.status)
                self.send_header("Content-Type", response.headers.get("Content-Type", "application/json"))
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)
        except HTTPError as error:
            data = error.read()
            self.send_response(error.code)
            self.send_header("Content-Type", error.headers.get("Content-Type", "application/json"))
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
        except URLError as error:
            self.send_json(502, {"error": str(error.reason)})

    def openrouter_path(self) -> str:
        path = self.path.split("?", 1)[0]
        if path.startswith("/v1/"):
            path = path[3:]
        if not path.startswith("/"):
            path = "/" + path
        return path

    def send_json(self, status: int, payload: dict) -> None:
        data = json.dumps(payload).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, format: str, *args) -> None:
        if os.getenv("NIUMA_PROXY_LOGS", "1") != "0":
            super().log_message(format, *args)


def main() -> None:
    host = os.getenv("HOST", "127.0.0.1")
    port = int(os.getenv("PORT", "8787"))
    server = ThreadingHTTPServer((host, port), OpenRouterProxyHandler)
    print(f"Listening on http://{host}:{port}")
    server.serve_forever()


if __name__ == "__main__":
    main()
