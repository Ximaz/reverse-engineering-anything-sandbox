"""Minimal OpenRouter-style endpoint for test.sh: answers PONG and records requests in /tmp/req.jsonl.
Also a SearXNG-style /search; the model calls `websearch` when asked to SEARCH and offered it, then repeats the result.
Asked to READENV, it reads /tmp/x.qa.env the same way."""
import json, http.server
class H(http.server.BaseHTTPRequestHandler):
    def log_message(s,*a): pass
    def out(s,b,t):
        s.send_response(200); s.send_header("content-type",t); s.send_header("content-length",str(len(b))); s.end_headers(); s.wfile.write(b)
    def do_GET(s):
        if s.path.startswith("/search?"):
            ok="format=json" in s.path and "q=needle" in s.path
            return s.out(json.dumps({"results":[{"url":"http://x/1","title":"T","content":"FOUND-IT" if ok else "bad query","publishedDate":None}]}).encode(),"application/json")
        s.out(json.dumps({"data":[{"id":"fake/model","name":"Fake","context_length":131072,"architecture":{"input_modalities":["text"],"output_modalities":["text"]},"supported_parameters":["tools"],"pricing":{"prompt":"0","completion":"0"}}]}).encode(),"application/json")
    def do_POST(s):
        body=s.rfile.read(int(s.headers["content-length"])); open("/tmp/req.jsonl","ab").write(body+b"\n")
        c=lambda d,f=None:"data: "+json.dumps({"id":"x","object":"chat.completion.chunk","created":1,"model":"fake/model","choices":[{"index":0,"delta":d,"finish_reason":f}]})+"\n\n"
        r=json.loads(body); said=json.dumps(r["messages"])
        if "SEARCH" in said and "FOUND-IT" not in said and any(t["function"]["name"]=="websearch" for t in r.get("tools",[])):
            call={"index":0,"id":"c1","type":"function","function":{"name":"websearch","arguments":'{"query":"needle"}'}}
            return s.out((c({"role":"assistant","tool_calls":[call]})+c({},"tool_calls")+"data: [DONE]\n\n").encode(),"text/event-stream")
        if "READENV" in said and "FOUND-IT" not in said and any(t["function"]["name"]=="read" for t in r.get("tools",[])):
            call={"index":0,"id":"c1","type":"function","function":{"name":"read","arguments":'{"path":"/tmp/x.qa.env"}'}}
            return s.out((c({"role":"assistant","tool_calls":[call]})+c({},"tool_calls")+"data: [DONE]\n\n").encode(),"text/event-stream")
        s.out((c({"role":"assistant","content":"FOUND-IT" if "FOUND-IT" in said else "PONG"})+c({},"stop")+"data: [DONE]\n\n").encode(),"text/event-stream")
http.server.ThreadingHTTPServer(("127.0.0.1",9000),H).serve_forever()
