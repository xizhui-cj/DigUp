#!/usr/bin/env python3
"""Round-trip a real keyword hit through the line-based search-service protocol."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

p = argparse.ArgumentParser()
p.add_argument('binary', type=Path)
p.add_argument('--models', type=Path, required=True)
p.add_argument('--out', type=Path, required=True)
p.add_argument('--scratch', type=Path, default=Path(__file__).resolve().parents[4]/'.dev',
               help='existing parent for disposable data, prefer a non-aliased path on macOS')
args = p.parse_args()
args.scratch.mkdir(exist_ok=True)
exe = args.binary.resolve(strict=True)
with args.out.open('x') as proof, tempfile.TemporaryDirectory(dir=args.scratch.resolve(), prefix='digup-service-') as work:
    root = Path(work).resolve()
    docs, db, models = root/'notes', root/'index', root/'models'
    for d in [docs, db, models]:
        d.mkdir()
    for file in args.models.glob('*.gguf'):
        shutil.copyfile(file, models/file.name)
    note = docs/'fixture.txt'
    note.write_text('violetstone sample for the preview window')
    env = dict(PATH=os.environ['PATH'], HOME=str(root), CFFIXED_USER_HOME=str(root),
               DIGUP_DEVICE='cpu', DIGUP_MODELS=str(models))
    def invoke(command, requests=()):
        argv = [str(exe),command,'--index',str(db),str(docs)]
        result = subprocess.run(argv, input=''.join(json.dumps(r)+'\n' for r in requests),
                                text=True, capture_output=True, timeout=120, env=env, cwd=root)
        print(json.dumps(dict(argv=argv, requests=requests, exit=result.returncode,
                              stdout=result.stdout, stderr=result.stderr)), file=proof, flush=True)
        result.check_returncode()
        if requests:
            messages = [json.loads(line) for line in result.stdout.splitlines()]
            if messages[0].get('event')!='ready' or [m.get('id') for m in messages[1:]] != [r['id'] for r in requests] or not messages[-1]['ok']:
                raise RuntimeError('service lifecycle or response IDs')
            return messages[1:-1]
    invoke('index')
    quit_request = dict(op='quit',id=9)
    control = [str(exe), 'search', '--index', str(db), 'violetstone', '--json']
    direct = subprocess.run(control, capture_output=True, text=True, timeout=120, env=env, cwd=root)
    print(json.dumps(dict(argv=control, exit=direct.returncode, stdout=direct.stdout, stderr=direct.stderr)), file=proof, flush=True)
    if direct.returncode or [Path(x['path']).resolve() for x in json.loads(direct.stdout)] != [note]:
        raise RuntimeError('direct search control failed')
    hit, = invoke('search-service',[dict(op='search',q='violetstone',meaning=False,id=1),quit_request])
    if hit['meaning'] or hit['strong']!=1 or [Path(x['path']).resolve() for x in hit['hits']] != [note]:
        raise RuntimeError('keyword hit mismatch')
    preview, = invoke('search-service',[dict(op='text',segment=hit['hits'][0]['segment_id'],code=False,id=2),quit_request])
    if preview['text'].strip()!=note.read_text():
        raise RuntimeError('preview mismatch')
if root.exists() or not args.out.stat().st_size:
    raise RuntimeError('cleanup or evidence retention')
print('PASS',exe)
