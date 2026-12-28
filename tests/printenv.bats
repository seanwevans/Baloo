#!/usr/bin/env bats
load common

@test "printenv — prints every variable named" {
  run env A=1 B=2 "$BIN/printenv" A B
  assert_success
  assert_output $'1\n2'
}

@test "printenv — an unset variable fails but does not hide the others" {
  run env -u NOPE A=1 "$BIN/printenv" NOPE A
  assert_failure 1
  assert_output "1"
}
