"""Minimal OpenRouter-style endpoint for test.sh: answers PONG and records requests in /tmp/req.jsonl."""
import json, http.server
class H(http.server.BaseHTTPRequestHandler):
    def log_message(s,*a): pass
    def out(s,b,t):
        s.send_response(200); s.send_header("content-type",t); s.send_header("content-length",str(len(b))); s.end_headers(); s.wfile.write(b)
    def do_GET(s):
        s.out(json.dumps({"data":[{"id":"fake/model","name":"Fake","context_length":131072,"architecture":{"input_modalities":["text"],"output_modalities":["text"]},"supported_parameters":["tools"],"pricing":{"prompt":"0","completion":"0"}}]}).encode(),"application/json")
    def do_POST(s):
        body=s.rfile.read(int(s.headers["content-length"])); open("/tmp/req.jsonl","ab").write(body+b"\n")
        c=lambda d,f=None:"data: "+json.dumps({"id":"x","object":"chat.completion.chunk","created":1,"model":"fake/model","choices":[{"index":0,"delta":d,"finish_reason":f}]})+"\n\n"
        s.out((c({"role":"assistant","content":"PONG"})+c({},"stop")+"data: [DONE]\n\n").encode(),"text/event-stream")
http.server.ThreadingHTTPServer(("127.0.0.1",9000),H).serve_forever()
