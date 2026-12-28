#!/usr/bin/env bats
load common

@test "realpath — long operands" {
  run "$BIN/realpath" "$(printf 'a%.0s' {1..60000})"
  assert_failure 1
}
