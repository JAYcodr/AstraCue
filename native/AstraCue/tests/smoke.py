"""Exercise the native model, helper process and local scorer against synthetic accounts."""
import json, os, subprocess, sys, tempfile, threading
from http.server import HTTPServer, BaseHTTPRequestHandler
from pathlib import Path

binary, bank, output = map(Path, sys.argv[1:])
answers = {}
for line in (bank / 'samples.jsonl').read_text().splitlines():
    r = json.loads(line)
    if r['status'] == 'accepted' and r['group_id'] == 'group-1':
        answers.setdefault(r['model'], []).append(r['text'])
ids = ['work01','spare','studio','north','extra']
calls = []

class Handler(BaseHTTPRequestHandler):
    def log_message(self,*args):
        pass

    def reply(self,body):
        self.send_response(200)
        self.end_headers()
        self.wfile.write(json.dumps(body).encode())

    def do_GET(self):
        assert self.path == '/v1/magpie/accounts?provider=codex&models=1'
        self.reply(dict(data=[dict(id=v, label=v+'.astracue.test@example.com', plan='plus', on=i in (0,2),
                                   provider='codex', pin='codex/'+v, kind='account', models=['gpt-6.3-astra'])
                              for i,v in enumerate(ids)]))

    def do_POST(self):
        assert self.path == '/v1/responses'
        data=json.loads(self.rfile.read(int(self.headers['content-length'])))
        assert data['model']=='codex/gpt-6.3-astra'
        key = self.headers['X-Magpie-Account'].split('/')[1]
        calls.append(key)
        if key=='north':
            self.send_error(529)
            return
        group='gpt-6.3-astra' if key in ('work01','spare') else 'gpt-5.6-luna'
        text=answers[group][(calls.count(key)-1)%3]
        self.reply(dict(status='completed',output=[dict(type='message',role='assistant',content=[dict(type='output_text',text=text)])]))

with tempfile.TemporaryDirectory() as home, HTTPServer(('127.0.0.1',0),Handler) as server:
    directory=Path(home)/'.config/magpie'
    directory.mkdir(parents=True)
    (directory/'gateway.json').write_text(json.dumps({'addr':'127.0.0.1:'+str(server.server_port)}))
    threading.Thread(target=server.serve_forever,daemon=True).start()
    subprocess.run([binary,output],env=dict(os.environ, HOME=home, ASTRACUE_TEST='fixture'),check=True,timeout=85)
    server.shutdown()
    assert calls == ['spare']*3 + [k for k in ids for _ in range(1 if k=='north' else 3)], calls
    print(len(calls), 'pinned requests OK')
