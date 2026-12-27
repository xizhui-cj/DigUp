#!/usr/bin/env python3
"""Exercise a supplied DigUp CLI using only disposable synthetic indexes."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

p = argparse.ArgumentParser()
p.add_argument('binary', type=Path)
p.add_argument('--models', type=Path, required=True)
p.add_argument('--baseline', type=Path, help='build indexes with this older CLI and recheck after candidate use')
p.add_argument('--extended', action='store_true', help='require PR 178 semantics')
p.add_argument('--out', type=Path, required=True, help='new evidence directory')
a = p.parse_args()
binary = a.binary.resolve(strict=True)
baseline = a.baseline.resolve(strict=True) if a.baseline else binary
models = a.models.resolve(strict=True)
out = a.out.resolve()
out.mkdir(parents=True, exist_ok=False)
checks = {}
log = out / 'commands.jsonl'
(out / 'build.json').write_text(json.dumps(dict(binary=str(binary), baseline=str(baseline),
    sha256=hashlib.sha256(binary.read_bytes()).hexdigest(), extended=a.extended)))
env = {k: os.environ[k] for k in ['PATH','LANG','LC_ALL','TMPDIR'] if k in os.environ}


def run(*args, cwd=None, offline=False, error=False, raw=False, program=binary):
    argv = [str(program), args[0], '--index', str(index), *map(str, args[1:])]
    if not raw:
        argv.append('--json')
    result = subprocess.run(argv, cwd=cwd or root, capture_output=True, text=True, timeout=180,
                            env=dict(env, HOME=str(root), CFFIXED_USER_HOME=str(root),
                                     DIGUP_DEVICE='cpu', DIGUP_MODELS=str(empty if offline else model_copy)))
    with log.open('a') as f:
        print(json.dumps(dict(argv=argv, cwd=str(cwd or root), offline=offline,
                              exit=result.returncode, stdout=result.stdout, stderr=result.stderr),
                         ensure_ascii=False), file=f)
    if isinstance(error, str):
        return result.returncode > 0 and error in result.stderr.lower() and result.stdout == ''
    if error:
        return result.returncode > 0 and bool(result.stderr.strip())
    if result.returncode:
        raise RuntimeError(f'{args[0]} exited {result.returncode}, see {log}')
    return result.stdout if raw else json.loads(result.stdout)


def check(name, test):
    try:
        ok = bool(test())
        detail = ''
    except (ValueError, KeyError, IndexError, TypeError, RuntimeError, subprocess.TimeoutExpired) as exc:
        ok, detail = False, str(exc)
    checks[name] = ok
    print('PASS' if ok else 'FAIL', name, detail, flush=True)


def paths(rows):
    return [Path(r['path']).resolve() for r in rows]


def keyword(*args, cwd=None):
    return run('search', 'moonquartz', '--keyword', *args, offline=True, cwd=cwd)


def extended():
    check('model unavailable control', lambda: run('search','moonquartz',offline=True,error=True))
    check('keyword without model', lambda: set(paths(keyword())) == {weak, strong})
    check('Chinese scope before limit', lambda: paths(keyword('--in', left, '-n', 1)) == [weak])
    check('single file search', lambda: paths(keyword('--in',weak)) == [weak])
    check('union', lambda: set(paths(keyword('--in',left,'--in',right))) == {weak,strong})
    check('empty scope', lambda: keyword('--in',empty) == [])
    check('unknown scope no leakage', lambda: keyword('--in',root/'absent') == [])
    check('here', lambda: paths(keyword('--here',cwd=left)) == [weak])
    check('short here', lambda: paths(keyword('-C',cwd=right)) == [strong])
    alias = root/'alias'
    alias.symlink_to(left, target_is_directory=True)
    check('symlink', lambda: paths(keyword('--in',alias)) == [weak])
    check('kind', lambda: keyword('--kind','pdf') == [])
    check('keyword code', lambda: paths(keyword('--code')) == [source])
    check('all stores', lambda: set(paths(keyword('--all'))) == {weak,strong,source})
    check('semantic all', lambda: set(paths(run('search','moonquartz','--all'))) == {weak,strong,source})
    check('semantic scope', lambda: paths(run('search','moonquartz','--in',left)) == [weak])
    check('full text', lambda: keyword('--in',weak,'--text')[0]['text'].strip() == weak.read_text().strip())
    check('show path', lambda: run('show',weak,offline=True)[0]['text'].strip() == weak.read_text().strip())
    check('show missing id', lambda: run('show','987654321',offline=True,error=True))
    check('missing in value', lambda: run('search','moonquartz','--in',error=True,raw=True,offline=True))
    def same_segment(row, hit):
        return all(row[k] == hit[k] for k in ['path','text','segment_id','segment_ref'])

    def by_id(path, store, *flags, qualified=False):
        hit = keyword('--code' if store == 'code' else '--all','--in',path,'--text')[0]
        number = hit['segment_id']
        if type(number) is not int or hit['segment_ref'] != f'{store}:{number}':
            return False
        rows = run('show',hit['segment_ref'] if qualified else number,*flags,offline=True)
        return paths(rows) == [path] and same_segment(rows[0],hit)

    check('document id',lambda: by_id(strong,'main'))
    check('code id qualified',lambda: by_id(source,'code','--code'))
    check('main reference',lambda: by_id(weak,'main',qualified=True))
    check('code reference',lambda: by_id(source,'code',qualified=True))

    def collision():
        document = keyword('--in',weak,'--text')[0]
        code = keyword('--code','--text')[0]
        number = code['segment_id']
        rejected = run('show',number,offline=True,error='ambiguous')
        plain = run('show',number,offline=True,error='ambiguous',raw=True)
        rows = run('show',number,'--all',offline=True)
        return (number == document['segment_id'] and rejected and plain
                and paths([document,code]) == [weak,source] and len(rows) == 2
                and all(any(same_segment(row,hit) for row in rows) for hit in [document,code]))
    check('ambiguous id and explicit all',collision)
    def numeric_filename():
        number = keyword('--code')[0]['segment_id']
        (root/str(number)).write_text('unindexed numeric filename')
        return run('show',number,offline=True,error='ambiguous')
    check('numeric filename cannot shadow id', numeric_filename)
    check('folder status',lambda: run('status','--in',left,offline=True)['segments']==1)
    check('file status',lambda: run('status','--in',weak,offline=True)['segments']==1)
    check('code file status',lambda: run('status','--code','--in',source,offline=True)['segments']==1)
    def combined_status(main, code, *flags):
        rows = run('status','--all',*flags,offline=True)
        return len(rows)==2 and {Path(r['index']).name:r['segments'] for r in rows} == {
            'index.sqlite': main, 'code.sqlite': code}
    check('combined status',lambda: combined_status(2,1))
    check('code only status',lambda: combined_status(0,1,'--in',source))
    check('mixed status',lambda: combined_status(1,1,'--in',weak,'--in',source))
    check('folder and file status',lambda: combined_status(2,0,'--in',left,'--in',strong))
    check('BM25 first',lambda: paths(keyword('-n',1))==[strong])
    def ranking(expected, *flags):
        results = [paths(keyword('--all',*flags,'-n',n)) for n in (1,2,3)]
        return results == [expected[:n] for n in (1,2,3)]
    check('all preserves top result',lambda: ranking([strong,weak,source]))
    check('equal scores across stores',lambda: ranking([strong,source,weak],'--word-weight',2))
    def threshold():
        args = ['search','moonquartz violetstone','--keyword','--all']
        rows = run(*args,offline=True)
        keep = [r for r in rows if r['score'] >= rows[0]['score'] * .5]
        return (0 < len(keep) < len(rows) and [r for r in rows if r['strong']]==keep
                and run(*args,'--strong',offline=True)==keep)
    check('strong threshold',threshold)
    wt = root/'checkout'
    wt.mkdir()
    (wt/'.git').write_text(f'gitdir: {repo}/.git/worktrees/checkout\n')
    check('worktree pointer',lambda: paths(keyword('--code','--here',cwd=wt))==[source])


with tempfile.TemporaryDirectory(prefix='digup-verify-') as tmp:
    root = Path(tmp).resolve()
    index, empty, model_copy = root/'db', root/'empty', root/'models'
    docs, repo = root/'notes', root/'repo'
    left, right = docs/'课程 A', docs/'课程 A2'
    for folder in [index, empty, left, right, repo/'.git', model_copy]:
        folder.mkdir(parents=True)
    for file in models.glob('*.gguf'):
        shutil.copyfile(file, model_copy/file.name)
    if not list(model_copy.iterdir()):
        raise SystemExit('No local GGUF files')
    weak, strong, source = left/'first.txt', right/'second.txt', repo/'demo.py'
    weak.write_text('moonquartz ' + 'lecture material about probability ' * 12 + '课程结束。')
    strong_text = 'moonquartz violetstone ' * 8
    (repo/'.git/HEAD').write_text('ref: refs/heads/main\n')
    source.write_text('def moonquartz(value):\n    """Return the revised amount."""\n    return value + 17\n')
    check('doctor',lambda: 'digup' in run('help',raw=True))
    run('index',docs,raw=True,program=baseline)
    strong.write_text(strong_text)
    run('index',docs,raw=True,program=baseline)
    run('index',repo,'--code',raw=True,program=baseline)
    check('status legacy',lambda: 'index.sqlite' in run('status',raw=True))
    check('search legacy',lambda: set(paths(run('search','moonquartz'))) == {weak,strong})
    check('code prefix',lambda: paths(run('search','code: moonquartz')) == [source])
    if a.extended:
        extended()
    strong.rename(right/'renamed.txt')
    weak.unlink()
    run('index',docs,raw=True)
    check('resync move and remove',lambda: paths(run('search','moonquartz'))==[right/'renamed.txt'])
    if a.baseline:
        check('rollback document', lambda: paths(run('search','moonquartz',program=baseline))==[right/'renamed.txt'])
        check('rollback code', lambda: paths(run('search','code: moonquartz',program=baseline))==[source])
if root.exists() or not log.is_file():
    raise RuntimeError('scratch cleanup or evidence retention failed')
(out/'checks.json').write_text(json.dumps(checks, indent=2))
print(sum(checks.values()),'/',len(checks),out)
raise SystemExit(0 if all(checks.values()) else 1)
