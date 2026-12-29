"""Stand-in for the Anthropic and OpenAI-style APIs. Checks the request format, returns a fixed answer.

The key "refuse" produces a refusal, "bad" is rejected.
"""
import base64, json, sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

ITEM = {"name": "Test hammer", "description": "Claw hammer with a grey handle.", "quantity": 2,
        "tags": ["General"], "newTag": "Tools", "manufacturer": "", "modelNumber": ""}
ANSWER = json.dumps({"items": [ITEM]})


def check(image, prompt, schema):
    assert base64.b64decode(image)[:2] == b"\xff\xd8", "not a JPEG"
    assert "Existing tags:\nAppliances" in prompt, prompt
    assert set(schema["properties"]["items"]["items"]["required"]) == set(ITEM), schema


def anthropic(body, refuse):
    image, text = body["messages"][0]["content"]
    check(image["source"]["data"], text["text"], body["output_config"]["format"]["schema"])
    if refuse:
        return {"content": [], "stop_reason": "refusal"}
    return {"content": [{"type": "thinking", "thinking": ""}, {"type": "text", "text": ANSWER}], "stop_reason": "end_turn"}


def openai(body, refuse):
    image, text = body["messages"][0]["content"]
    prefix, data = image["image_url"]["url"].split(",", 1)
    assert prefix == "data:image/jpeg;base64" and "JSON" in text["text"]
    assert body["response_format"]["type"] == "json_schema" and body["response_format"]["json_schema"]["strict"] is True
    check(data, text["text"], body["response_format"]["json_schema"]["schema"])
    message = {"content": None, "refusal": "No"} if refuse else {"content": ANSWER, "reasoning": "..."}
    return {"choices": [{"index": 0, "message": message, "finish_reason": "stop"}]}


class Handler(BaseHTTPRequestHandler):
    def key(self):
        return self.headers["x-api-key"] or (self.headers["Authorization"] or "").removeprefix("Bearer ")

    def reply(self, status, value):
        data = json.dumps(value).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        ok = self.path == "/v1/models" and self.key() not in ("", "bad")
        self.reply(200 if ok else 401, {"data": []} if ok else {"error": {"message": "invalid key"}})

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        handler = {"/v1/messages": anthropic, "/v1/chat/completions": openai}[self.path]
        try:
            self.reply(200, handler(body, self.key() == "refuse"))
        except (AssertionError, KeyError, ValueError) as error:
            self.reply(400, {"error": {"message": f"bad request: {error!r}"}})

    def log_message(self, *args):
        pass


ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), Handler).serve_forever()
