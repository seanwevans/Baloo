#!/usr/bin/env bats
load common

@test "alias — unknown options" {
  run "$BIN/alias" -z
  assert_failure
  assert_output --partial "invalid option"
}

@test "factor — unknown options" {
  run "$BIN/factor" -z
  assert_failure
  assert_output --partial "invalid option"
}
