#!/usr/bin/env bats
load common

@test "yes — stops when it cannot write" {
  run timeout 5 bash -c "'$BIN/yes' >/dev/full"
  assert_failure 1
  assert_output --partial "No space left on device"
}

@test "yes — joins its operands" {
  run bash -c "'$BIN/yes' a b | head -n 2"
  assert_output $'a b\na b'
}
