#!/usr/bin/env bats
load common

@test "write — writes to a terminal device" {
  run python3 - "$BIN/write" <<'PY'
import os, pty, subprocess, sys
master, slave = pty.openpty()
subprocess.run([sys.argv[1], os.ttyname(slave)], input=b"hello there\n", check=True)
print(os.read(master, 4096).decode())
PY
  assert_success
  assert_output --partial "hello there"
}

@test "write — a user who is not logged in is an error" {
  run bash -c "echo hi | '$BIN/write' nosuchuser"
  assert_failure 1
  assert_output --partial "not logged in"
}
