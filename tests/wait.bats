#!/usr/bin/env bats
load common

@test "wait — a process that is not a child exits 127" {
  run -127 "$BIN/wait" 99999999
}

@test "wait — returns the exit status of a child" {
  run bash -c "sh -c 'sleep 0.1; exit 7' & exec '$BIN/wait' \$!"
  assert_failure 7
}

@test "wait — rejects an operand that is not a number" {
  run "$BIN/wait" x
  assert_failure 2
}
