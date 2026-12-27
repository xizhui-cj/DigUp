#!/usr/bin/env python3
"""Real model-backed sync protocol probe, never uses default stores."""
import argparse
import json
import os
import signal
import sqlite3
import subprocess
import tempfile
from pathlib import Path

p = argparse.ArgumentParser()
p.add_argument('binary', type=Path)
p.add_argument('--models', type=Path, required=True, help='disposable model directory')
p.add_argument('--out', type=Path, required=True)
p.add_argument('--check-omissions', action='store_true',
               help='verify complete per-root omission counts and examples after partial syncs')
a = p.parse_args()
exe = a.binary.resolve(strict=True)
models = a.models.resolve(strict=True)


def timeout(*_):
    raise TimeoutError('No idle event')


signal.signal(signal.SIGALRM, timeout)
with a.out.open('x') as log, tempfile.TemporaryDirectory(dir=a.out.parent.resolve()) as tmp:
    home = Path(tmp)
    db, left, right, repo = [home/name for name in ['index','课程 A','B','repo']]
    for d in [db,left,right,repo]:
        d.mkdir(parents=True)
    subprocess.run(['git','init','-q',str(repo)],check=True)
    one, two, code = left/'1.txt', right/'2.txt', repo/'demo.py'
    one.write_text('quartz alpha')
    two.write_text('silver beta')
    omitted = right/'omitted.zzzunknown'
    omitted.write_text('unsupported')
    code.write_text('def first_probe():\n    return 123\n')
    env = dict(HOME=tmp, TMPDIR=tmp, CFFIXED_USER_HOME=tmp, PATH=os.environ['PATH'],
               DIGUP_MODELS=str(models), DIGUP_DEVICE='cpu')
    cmd = [str(exe),'index-service','--index',str(db),str(left),str(right),'--code-root',str(repo),'--linger','60']
    proc = subprocess.Popen(cmd, cwd=home, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                            stderr=log, text=True)
    def cycle(command=None, *paths):
        if command:
            line = command + (' ' + json.dumps(list(map(str,paths))) if paths else '')
            print('>',line,file=log,flush=True)
            print(line,file=proc.stdin,flush=True)
        signal.alarm(100)
        events = []
        for line in proc.stdout:
            print(line,end='',file=log,flush=True)
            e = json.loads(line)
            if e['event']=='sync':
                events.append(e)
            if e['event']=='idle':
                signal.alarm(0)
                assert e.get('failed',0)==e.get('code_failed',0)==0 and e['pending']==e['code_pending']==0
                return events
            if e['event'] in ['error','waiting','exit']:
                raise RuntimeError(e)
        raise RuntimeError('unexpected EOF')

    def rows(name='index'):
        with sqlite3.connect((db/(name+'.sqlite')).as_uri()+'?mode=ro',uri=True) as c:
            return {Path(path):(key,size,state) for path,key,size,state in c.execute('select path,id,size,state from files')}

    def check_omissions(event, *left_paths):
        assert not event['code'], event
        expected = {str(right): [str(omitted)]}
        if left_paths:
            expected[str(left)] = sorted(map(str, left_paths))
        counts = {root: {'other type': len(paths)} for root, paths in expected.items()}
        groups = {root: {'other type': {'.zzzunknown': {
            'count': len(paths), 'paths': paths, 'folders': False
        }}} for root, paths in expected.items()}
        actual = event['omission_groups']
        # Directory enumeration may change example order between two scans.
        for reasons in actual.values():
            for buckets in reasons.values():
                for bucket in buckets.values():
                    bucket['paths'].sort()
        assert event['left_out'] == counts, (event['left_out'], counts)
        assert actual == groups, (actual, groups)
        return event['left_out'], actual

    try:
        start = cycle()
        assert len(start)==2 and set(rows())=={one,two} and set(rows('code'))=={code}
        if a.check_omissions:
            documents, = [event for event in start if not event['code']]
            check_omissions(documents)
        original = rows()
        one.write_text('quartz longer lecture one')
        two.write_text('silver changed elsewhere')
        partial, = cycle('sync',one)
        assert partial['changed']==1 and partial['unchanged']==0
        assert rows()[one][1]==one.stat().st_size and rows()[two]==original[two]
        if a.check_omissions:
            check_omissions(partial)
        full, = cycle('sync')
        assert full['changed']==1 and rows()[two][1]==two.stat().st_size
        if a.check_omissions:
            check_omissions(full)
            sibling = left/'sub-other'/'keep.zzzunknown'
            nested = left/'sub'/'added.zzzunknown'
            sibling.parent.mkdir()
            sibling.write_text('unsupported')
            update, = cycle('sync', sibling)
            check_omissions(update, sibling)
            nested.parent.mkdir()
            for adding in (True, False):
                if adding:
                    nested.write_text('unsupported')
                else:
                    nested.unlink()
                expected = (sibling, nested) if adding else (sibling,)
                update, = cycle('sync', nested)
                snapshot = check_omissions(update, *expected)
                reference, = cycle('sync')
                assert snapshot == check_omissions(reference, *expected)
            print('PASS omission counts and examples, sibling retention, full scan parity')
        dest = right/'moved.txt'
        one.rename(dest)
        move, = cycle('sync',one,dest)
        assert move['moved']==1 and rows()[dest][0]==original[one][0]
        two.unlink()
        deletion, = cycle('sync',two)
        assert deletion['removed']==1 and set(rows())=={dest}
        code.write_text('def second_probe(value):\n    return value + 765\n')
        changed, = cycle('sync code',code)
        assert changed['code'] and changed['changed']==1 and rows('code')[code][1]==code.stat().st_size
        same, = cycle('sync code')
        assert same['unchanged']==1 and same['code']
        assert rows()[dest][2]==rows('code')[code][2]=='done'
        print('stop',file=proc.stdin,flush=True)
        assert proc.wait(timeout=15)==0
        print('PASS startup, partial isolation, full catchup, move, delete, code partial/full, shutdown')
    finally:
        signal.alarm(0)
        if proc.poll() is None:
            proc.terminate()
            proc.wait(timeout=15)
