#!/usr/bin/env bats
load common

@test "nice — prints the current niceness" {
  run "$BIN/nice"
  assert_success
  assert_output "$(nice)"
}

@test "nice — applies -n N and -N, 10 by default" {
  local base
  base=$(nice)
  [ "$base" -le 9 ] || skip "already too nice to tell"
  run "$BIN/nice" -n 5 nice
  assert_output "$((base + 5))"
  run "$BIN/nice" -3 nice
  assert_output "$((base + 3))"
  run "$BIN/nice" nice
  assert_output "$((base + 10))"
}

@test "nice — a bad adjustment exits 125, a missing command 127" {
  run "$BIN/nice" -n x true
  assert_failure 125
  run -127 "$BIN/nice" nosuchcommand
}
