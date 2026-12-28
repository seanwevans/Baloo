#!/usr/bin/env bats
load common

@test "mesg — changes and reports the terminal it runs on" {
  local before
  before=$(stat -c %a /dev/tty)
  run python3 - "$BIN/mesg" <<'PY'
import os, pty, stat, subprocess, sys
master, slave = pty.openpty()
def mesg(*args):
    p = subprocess.run([sys.argv[1], *args], stdin=slave, capture_output=True, text=True)
    return p.returncode, bool(os.fstat(slave).st_mode & stat.S_IWGRP), p.stdout.strip()
assert mesg("y")[1] is True
assert mesg() == (0, True, "is y"), mesg()
assert mesg("n")[1] is False
assert mesg() == (1, False, "is n"), mesg()
PY
  assert_success
  assert_equal "$(stat -c %a /dev/tty)" "$before"
}

@test "mesg — exits 2 without a terminal" {
  run bash -c "'$BIN/mesg' </dev/null 2>&1 | cat; exit \${PIPESTATUS[0]}"
  assert_failure 2
}
