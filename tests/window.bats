#!/usr/bin/env bats
load common

@test "fold and negative head emit complete output before pipe EOF" {
  python3 - "$BIN" <<'PY'
import os, select, subprocess, sys
for name, args, data, expected in [
    ('head', ['-n','-1'], b'a\nb', b'a\n'),
    ('head', ['-c','-2'], b'abcd', b'ab'),
    ('fold', ['-w','2'], b'abc', b'ab\n'),
]:
    proc = subprocess.Popen([sys.argv[1]+'/'+name,*args], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    try:
        proc.stdin.write(data)
        proc.stdin.flush()
        assert select.select([proc.stdout], [], [], 3)[0], name
        assert os.read(proc.stdout.fileno(), 10) == expected
    finally:
        proc.stdin.close()
        assert proc.wait(timeout=3) == 0
PY
}

@test "fold and head preserve partial records across window growth and compaction" {
  python3 - "$BIN" <<'PY'
import subprocess, sys
data = b'x\n'*30000 + b'a '*40000 + b'z'*170000 + b'\n' + b'abc\n'*50000 + b'last'
for name, args in [('fold',['-s','-w','100000']),('head',['-c','-90000']),
                   ('head',['-n','-50001']),('head',['-n','-0'])]:
    def run(path):
        return subprocess.check_output([path+'/'+name,*args], input=data, timeout=5)
    assert run(sys.argv[1]) == run('/usr/bin'), args
PY
}
