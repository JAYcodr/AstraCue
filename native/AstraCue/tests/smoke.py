"""Exercise the native model, helper process and local scorer against synthetic accounts."""
import json, os, subprocess, sys, tempfile, threading
from datetime import datetime, timedelta, timezone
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
    warming = False
    def log_message(self,*args):
        pass

    def reply(self,body):
        self.send_response(200)
        self.end_headers()
        self.wfile.write(json.dumps(body).encode())

    def quotas(self):
        Handler.warming = True
        reset = (datetime.now(timezone.utc) + timedelta(hours=2)).isoformat()
        self.reply(dict(data=[
            dict(provider='codex', pin='codex/work01', windows=[dict(name='5 hours',used=0), dict(name='7 days',used=18)]),
            dict(provider='codex', pin='codex/studio', windows=[dict(name='5 hours',used=35,resetsAt=reset), dict(name='7 days',used=100)])
        ]))

    def do_GET(self):
        if self.path.startswith('/v1/magpie/quotas'):
            self.quotas()
            return
        assert self.path == '/v1/magpie/accounts?provider=codex&models=1'
        self.reply(dict(data=[dict(id=v, label=v+'.astracue.test@example.com', plan='plus', on=i in (0,2),
                                   provider='codex', pin='codex/'+v, kind='account', models=['gpt-6.3-astra','outside'] + (['gpt-6-luna'] if Handler.warming and i in (0,2) else []) + (['codex/gpt-5.6-luna'] if i==2 else []))
                              for i,v in enumerate(ids)]))

    def do_POST(self):
        if self.path.startswith('/v1/magpie/quotas'):
            self.quotas()
            return
        assert self.path == '/v1/responses'
        data=json.loads(self.rfile.read(int(self.headers['content-length'])))
        if data['model']=='codex/gpt-6-luna':
            assert self.headers['X-Magpie-Account']=='codex/work01'
            calls.append('orbit')
            self.reply(dict(status='completed',output=[dict(type='message',role='assistant',content=[dict(type='output_text',text=answers['gpt-5.6-luna'][calls.count('orbit')-1])])]))
            return
        assert data['model'] in ('codex/gpt-6.3-astra','codex/gpt-5.6-luna')
        key = self.headers['X-Magpie-Account'].split('/')[1]
        if data['model']=='codex/gpt-5.6-luna':
            assert key=='studio'
            key='luna'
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
    now = datetime.now(timezone.utc).isoformat()
    (directory/'usage.jsonl').write_text('\n'.join(json.dumps(dict(t=now,model=model,status=status,**fields)) for model,status,fields in [
        ('gpt-6.3-astra',200,dict(ms=3500,ttft_ms=500,out=270,tries=2)),
        ('gpt-6.3-astra',529,{}), ('gpt-6-luna',200,{}), ('gpt-6-luna',499,dict(err_type='agent_canceled'))]))
    threading.Thread(target=server.serve_forever,daemon=True).start()
    subprocess.run([binary,output],env=dict(os.environ, HOME=home, ASTRACUE_TEST='fixture'),check=True,timeout=85)
    server.shutdown()
    assert calls[-3:]==['orbit']*3 and calls.count('orbit')==3, calls
    print(len(calls),'pinned requests including three Luna 6 warm-up prompts OK')
    del calls[-3:]
    assert calls[:3]==['spare']*3 and calls[-3:]==['luna']*3, calls
    assert calls[-6:-3] == ["studio"]*3, calls
    assert sorted(calls[3:-6]) == sorted(k for k in ids for _ in range(2 if k=='north' else 3)), calls
    print(len(calls), 'pinned requests OK')
