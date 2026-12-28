#!/usr/bin/env bats
load common

@test "tty — -s only sets the exit status" {
  run bash -c "'$BIN/tty' -s </dev/null"
  assert_failure 1
  assert_output ""
}

@test "tty — a bad option exits 2" {
  run bash -c "'$BIN/tty' -z </dev/null"
  assert_failure 2
}

@test "tty — names a terminal" {
  run python3 -c "import pty; pty.spawn(['$BIN/tty'])"
  assert_output --partial "/dev/"
}
