#!/usr/bin/env bats
load common

@test "tac — reverse blocks, partial lines, long lines and stdin offsets" {
  python3 - "$BIN/tac" <<'PY'
import subprocess, sys, tempfile
for size in (65535, 65536, 65537, 262147):
    for ending in (b'', b'\n', b'\n\n', b'\nlast'):
        data = b'a\n\nb\0c\n'*12000 + b'x'*size + ending
        expected = subprocess.check_output(['/usr/bin/tac'], input=data)
        with tempfile.TemporaryFile() as src:
            src.write(b'skip\n'+data)
            src.seek(5)
            assert subprocess.check_output([sys.argv[1]], stdin=src, timeout=5) == expected
            assert src.tell() == len(data)+5
        assert subprocess.check_output([sys.argv[1]], input=data, timeout=5) == expected
PY
}
