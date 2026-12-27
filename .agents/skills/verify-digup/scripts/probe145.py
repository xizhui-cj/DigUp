"""Compare two binaries against the same temporary index, including pipelined shutdown."""
import json, os, subprocess, sys, tempfile, zipfile
from pathlib import Path

baseline, candidate, models = [Path(x).resolve(strict=True) for x in sys.argv[1:]]
with tempfile.TemporaryDirectory(dir=Path.cwd().resolve()) as tmp:
    home = Path(tmp).resolve()
    docs, db = home/'docs', home/'index'
    docs.mkdir()
    db.mkdir()
    env = dict(PATH=os.environ['PATH'], HOME=str(home), CFFIXED_USER_HOME=str(home),
               DIGUP_MODELS=str(models), DIGUP_DEVICE='cpu', TMPDIR=str(home))
    (docs/'note.txt').write_text('violetstone sample for preview')
    deck = docs/'lecture.pptx'
    with zipfile.ZipFile(deck, 'w') as z:
        z.writestr('ppt/presentation.xml', '''<p:presentation xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main"
            xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
            <p:sldIdLst><p:sldId id="256" r:id="rId2"/></p:sldIdLst></p:presentation>''')
        z.writestr('ppt/_rels/presentation.xml.rels', '''<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
            <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide"
            Target="slides/slide1.xml"/></Relationships>''')
        z.writestr('ppt/slides/slide1.xml', '''<p:sld xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"
            xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main"><p:cSld><p:spTree>
            <p:sp><p:txBody><a:p><a:r><a:t>amberlantern observations for the lecture</a:t></a:r></a:p></p:txBody></p:sp>
            </p:spTree></p:cSld></p:sld>''')
        with z.open('ppt/media/padding.bin','w') as stream:
            for _ in range(65):
                stream.write(bytes(1 << 20))

    def run(binary, op, *args, requests=()):
        data = ''.join(json.dumps(dict(r, id=i))+'\n' for i,r in enumerate(requests))
        p = subprocess.run([binary, op, '--index', db, *args], env=env, cwd=home,
                           text=True, input=data, capture_output=True, timeout=120, check=True)
        return p.stdout

    def service(binary, batch):
        rows = [json.loads(line) for line in run(binary, 'search-service', docs, requests=batch).splitlines()]
        assert rows[0]['event'] == 'ready'
        return [r for r in rows[1:] if "event" not in r]

    for binary in [baseline, candidate, baseline]:
        print(binary, run(binary, 'index', docs).strip()[-300:])
        hits = json.loads(run(binary, 'search', 'amberlantern', '--json'))
        print('deck', deck.stat().st_size, 'bytes, hit:', any(Path(h['path']) == deck for h in hits))
    for binary in [baseline, candidate]:
        for batch in [[dict(op='prewarm'),dict(op='status'),dict(op='quit')],
                      [dict(op='search',meaning=False,q='violetstone'),dict(op='quit')]]:
            print(binary, batch[0]['op'], [[r['id'] for r in service(binary,batch)] for _ in range(5)])
        search = dict(op='search',q='violetstone')
        batch = [dict(op='embed_ahead', q='violetstone'[:i]) for i in range(1,12)]
        rows = service(binary, batch+[search,dict(op='reload'),search])
        print('EOF IDs', [r['id'] for r in rows], 'reload',rows[-2], 'search',
              [(r.get('meaning'),r.get('strong')) for r in (rows[-3],rows[-1])])
        assert [r['id'] for r in rows] == list(range(len(batch)+3))
        assert all(r.get('ok') for r in rows[:-3]) and rows[-2]['vectors'] > 0
        for r in [rows[-3],rows[-1]]:
            assert r['meaning'] and Path(r['hits'][0]['path']).resolve() == docs/'note.txt'
