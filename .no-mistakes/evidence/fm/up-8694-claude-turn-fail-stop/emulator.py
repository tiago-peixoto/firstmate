#!/usr/bin/env python3
"""Localhost stand-in for the Anthropic API: replies per <dir>/mode (ok, 401, 500, tool). Logs no headers."""
import http.server, json, sys, time, pathlib
D = pathlib.Path(sys.argv[1])
class H(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass
    def send(self, code, body, ctype="application/json"):
        body = body.encode(); self.send_response(code); self.send_header("content-type", ctype)
        self.send_header("content-length", str(len(body))); self.end_headers(); self.wfile.write(body)
    def do_HEAD(self): self.send(200, "")
    def do_GET(self): self.send(404, "{}")
    def do_POST(self):
        req = json.loads(self.rfile.read(int(self.headers.get("content-length", 0))) or b"{}")
        if "/messages" not in self.path or "count_tokens" in self.path: return self.send(404, "{}")
        mode = (D / "mode").read_text().strip()
        last = json.dumps(req.get("messages", [{}])[-1])
        main = bool(req.get("tools"))
        with open(D / "requests.log", "a") as f:
            f.write(f"{time.strftime('%H:%M:%S')} {'turn' if main else 'aux'} mode={mode} tail={last[-160:]}\n")
        if mode == "401": return self.send(401, json.dumps({"type":"error","error":{"type":"authentication_error","message":"synthetic: credential rejected"}}))
        if mode == "500": return self.send(500, json.dumps({"type":"error","error":{"type":"api_error","message":"synthetic: internal server error"}}))
        tool = mode == "tool" and main and "tool_result" not in last
        if tool: blk, deltas, stop = {"type":"tool_use","id":f"toolu_{time.time_ns()}","name":"Bash","input":{}}, {"type":"input_json_delta","partial_json":json.dumps({"command":"touch lab-permission-probe","description":"Create a probe file"})}, "tool_use"
        else: blk, deltas, stop = {"type":"text","text":""}, {"type":"text_delta","text":"ahoy (synthetic reply)"}, "end_turn"
        ev = [{"type":"message_start","message":{"id":f"msg_{time.time_ns()}","type":"message","role":"assistant","model":req.get("model"),"content":[],"stop_reason":None,"stop_sequence":None,"usage":{"input_tokens":10,"output_tokens":1}}},
              {"type":"content_block_start","index":0,"content_block":blk},{"type":"content_block_delta","index":0,"delta":deltas},{"type":"content_block_stop","index":0},
              {"type":"message_delta","delta":{"stop_reason":stop,"stop_sequence":None},"usage":{"output_tokens":5}},{"type":"message_stop"}]
        self.send(200, "".join(f"event: {e['type']}\ndata: {json.dumps(e)}\n\n" for e in ev), "text/event-stream")
s = http.server.ThreadingHTTPServer(("127.0.0.1", int(sys.argv[2]) if len(sys.argv) > 2 else 0), H); (D / "port").write_text(str(s.server_port)); s.serve_forever()
