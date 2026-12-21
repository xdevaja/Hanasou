"""Exercise model management against a disposable loopback endpoint."""
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
import json, subprocess, threading, time

class Fixture(BaseHTTPRequestHandler):
    def send_json(self, obj):
        self.wfile.write(json.dumps(obj).encode() + b'\n')
        self.wfile.flush()

    def respond(self):
        self.send_response(200)
        self.send_header('Content-Type', 'application/json')
        self.end_headers()

    def do_GET(self):
        assert self.path == '/api/tags'
        self.respond()
        self.send_json({'models': self.server.models})

    def body(self):
        return json.loads(self.rfile.read(int(self.headers['content-length'])))

    def do_DELETE(self):
        assert self.path == '/api/delete' and self.body()['model'] == 'demo:latest'
        self.server.models.clear()
        self.respond()

    def do_POST(self):
        name = self.body()['model']
        self.respond()
        if self.path == '/api/show':
            return self.send_json({'capabilities':['completion']})
        assert self.path == '/api/pull'
        if name == 'bad:latest':
            return self.send_json({'error':'test error'})
        self.send_json({'status':'pulling abc','digest':'abc','total':100,'completed':5})
        if name == 'slow:latest':
            time.sleep(8)
            return
        self.send_json({'status':'pulling abc','digest':'abc','total':100,'completed':100})
        self.server.models.append({'name':name,'size':100,'digest':'abc','details':{'format':'gguf'}})
        self.send_json({'status':'success'})

if __name__ == '__main__':
    with ThreadingHTTPServer(('127.0.0.1',0),Fixture) as server:
        server.models = []
        threading.Thread(target=server.serve_forever,daemon=True).start()
        subprocess.run(['.build/ollama-test',str(server.server_port)],check=True,timeout=30)
