#!/usr/bin/env bats
load common

@test "time — passes on the exit status" {
  run "$BIN/time" sh -c 'exit 3'
  assert_failure 3
  run -127 "$BIN/time" nosuchcommand
}

@test "time — reports fractions of a second" {
  run "$BIN/time" -p sleep 0.2
  assert_success
  assert_line --regexp '^real 0\.[2-9][0-9]$'
}
