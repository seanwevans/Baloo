#!/usr/bin/env bats
load common

@test "tail — many files" {
  echo text >"$TMP/f"
  assert_equal "$(yes "$TMP/f" 2>/dev/null | head -300 | xargs "$BIN/tail" -q | wc -l)" 300
}

@test "tail — no lines" {
  seq 5 >"$TMP/f"
  run "$BIN/tail" -n 0 "$TMP/f"
  assert_success
  assert_output ""
  run "$BIN/tail" -2 "$TMP/f"
  assert_output $'4\n5'
}

@test "tail — reports errors" {
  run "$BIN/tail" -n x
  assert_failure 1
  run "$BIN/tail" /
  assert_failure 1
  assert_output --partial "Is a directory"
  run bash -c "echo a | '$BIN/tail' >/dev/full"
  assert_failure 1
  run "$BIN/tail" "$(printf 'a%.0s' {1..60000})"
  assert_failure 1
}

@test "tail — +N emits while the writer is still open" {
  python3 - "$BIN/tail" <<'PY'
import os, select, subprocess, sys
for flag, count, data in [('-c','+1',b'ok'), ('-c','+3',b'abok'), ('-n','+2',b'a\nok')]:
    proc = subprocess.Popen([sys.argv[1],flag,count], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    try:
        proc.stdin.write(data)
        proc.stdin.flush()
        assert select.select([proc.stdout], [], [], 3)[0], flag
        assert os.read(proc.stdout.fileno(), 10) == b'ok'
    finally:
        proc.stdin.close()
        assert proc.wait(timeout=3) == 0
PY
}

@test "tail — windows, block boundaries and inherited offsets" {
  python3 - "$BIN/tail" <<'PY'
import subprocess, sys, tempfile
for data in (b'a\n'*100000, b'x'*140000+b'\nend', b'a\nb\n'+b'z'*65535+b'\n', b'a\0b\nc'):
    with tempfile.TemporaryFile() as f:
        f.write(b'prefix\n'+data)
        for flag in ('-n','-c'):
            for count in ('0','1','2','65537','+0','+3'):
                args = [flag,count]
                expected = subprocess.check_output(['/usr/bin/tail',*args], input=data)
                f.seek(7)
                for source in (dict(stdin=f),dict(input=data)):
                    assert subprocess.check_output([sys.argv[1],*args],timeout=4,**source) == expected, args
PY
}
