#!/usr/bin/env bats
load common

@test "command — exits 127 for a missing command" {
  run -127 "$BIN/command" nosuchcommand
  assert_output --partial "nosuchcommand: No such file or directory"
}

@test "command — exits 126 for one that cannot be run" {
  echo x >"$TMP/f"
  run "$BIN/command" "$TMP/f"
  assert_failure 126
}

@test "command — accepts --" {
  run "$BIN/command" -- echo hi
  assert_success
  assert_output "hi"
}
