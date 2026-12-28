#!/usr/bin/env bats
load common

@test "sleep — rejects intervals that are not numbers" {
  local t
  for t in abc 1x '' . -1; do
    run timeout 5 "$BIN/sleep" "$t"
    assert_failure 1
  done
}

@test "sleep — accepts fractions" {
  run timeout 5 "$BIN/sleep" 0.01
  assert_success
}
