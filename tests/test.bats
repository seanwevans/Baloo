#!/usr/bin/env bats
load common

@test "test — numbers have to be numbers" {
  run "$BIN/test" 1 -eq x
  assert_failure 2
  run "$BIN/test" "" -lt 1
  assert_failure 2
  run "$BIN/test" 99999999999999999999 -gt 1
  assert_failure 2
  run "$BIN/test" " 7 " -eq +7
  assert_success
}

@test "test — combines expressions" {
  run "$BIN/test" a = a -a b = b
  assert_success
  run "$BIN/test" a = b -o "(" -n x -a ! -z y ")"
  assert_success
  run "$BIN/test" "(" a = b -o a = c ")" -a a = a
  assert_failure 1
}

@test "test — operands can look like operators" {
  run "$BIN/test" -a = -a
  assert_success
  run "$BIN/test" "(" = "("
  assert_success
  run "$BIN/test" ! = x
  assert_failure 1
  run "$BIN/test" -f
  assert_success
}
