"""Local fixture endpoint for exercising SQL and counting actual HTTP requests."""
from collections import Counter
from http.server import BaseHTTPRequestHandler, HTTPServer
import json


ITEMS = [
    {"document_id": 201, "material": "Sheet steel", "quantity": 120, "unit": "kg"},
    {"document_id": 201, "material": "Copper", "quantity": 35, "unit": "kg"},
    {"document_id": 202, "material": "Aluminum", "quantity": 80, "unit": "kg"},
    {"document_id": 202, "material": "Sheet steel", "quantity": 50, "unit": "kg"},
]
HEADERS = [
    {"document_id": 201, "document_no": "001", "delivery_date": "2026-12-01"},
    {"document_id": 202, "document_no": "002", "delivery_date": "2026-12-03"},
]
TYPES = {"document_id": "bigint", "quantity": "numeric", "delivery_date": "date"}
COUNTS = Counter()


class API(BaseHTTPRequestHandler):
    def reply(self, body, status=200):
        body = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == "/counts":
            self.reply(COUNTS)
        elif self.path.endswith("/v1/models"):
            COUNTS[self.path] += 1
            self.reply({"data": [{"id": "invoice-mock", "object": "model"}]})
        else:
            self.reply({}, 404)

    def do_POST(self):
        COUNTS[self.path] += 1
        if not self.path.endswith("/v1/chat/completions"):
            self.reply({}, 404)
            return
        request = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        prompt = json.dumps(request["messages"], ensure_ascii=False)
        if "Invoice No. 001" in prompt and "Invoice No. 002" in prompt:
            rows = HEADERS if "delivery date" in prompt.lower() and (
                "invoice numbers" in prompt.lower() or "invoice-header" in prompt
                or "delivery_date" in prompt
            ) else ITEMS
            columns = [{"name": name, "type": TYPES.get(name, "text")} for name in rows[0]]
            content = json.dumps({"columns": columns, "rows": rows})
        else:
            content = "4"
        self.reply({
            "model": "invoice-mock",
            "choices": [{"message": {"content": content}, "finish_reason": "stop"}],
            "usage": {"prompt_tokens": 1, "completion_tokens": 1, "total_tokens": 2},
        })


if __name__ == "__main__":
    HTTPServer(("0.0.0.0", 8765), API).serve_forever()
