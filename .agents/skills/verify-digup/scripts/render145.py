"""Run from checkout root. Compare live preview responses with immediate stdin EOF."""
import json, os, subprocess, sys, tempfile
from pathlib import Path

for exe in sys.argv[1:]:
    with tempfile.TemporaryDirectory(dir=Path.cwd()) as tmp:
        root = Path(tmp)
        env = dict(PATH=os.environ['PATH'], HOME=tmp, TMPDIR=tmp, CFFIXED_USER_HOME=tmp)
        argv = [Path(exe).resolve(strict=True), 'search-service', '--index', root/'index', root]
        image = Path('docs/logo.png').resolve(strict=True)
        data = ''.join(json.dumps(dict(op='render', id=i, path=str(image), pixels=128+i))+'\n'
                       for i in range(16))
        with subprocess.Popen(argv, cwd=root, env=env, text=True, stdin=subprocess.PIPE,
                              stdout=subprocess.PIPE) as p:
            assert json.loads(p.stdout.readline())['event'] == 'ready'
            p.stdin.write(data)
            p.stdin.flush()
            rows = [json.loads(p.stdout.readline()) for _ in range(16)]
            assert sorted(r['id'] for r in rows) == list(range(16))
            assert all(Path(r['image']).stat().st_size for r in rows)
            p.communicate('{"op":"quit","id":16}\n', timeout=15)
            assert p.returncode == 0
        result = subprocess.run(argv, input=data, capture_output=True, text=True, env=env, cwd=root,
                                timeout=20, check=True)
        print(exe, 'live 16/16, EOF replies', sum('id' in json.loads(line) for line in result.stdout.splitlines()))
