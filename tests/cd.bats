#!/usr/bin/env bats
load common

@test "cd — a missing directory is an error, not a crash" {
  run "$BIN/cd" "$TMP/nodir"
  assert_failure 1
  assert_output --partial "No such file or directory"
}

@test "cd — succeeds for a directory it can enter" {
  run "$BIN/cd" "$TMP"
  assert_success
}
