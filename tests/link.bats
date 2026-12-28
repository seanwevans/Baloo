#!/usr/bin/env bats
load common

@test "link — makes a hard link" {
  cd "$TMP"
  echo hi >a
  run "$BIN/link" a b
  assert_success
  [ a -ef b ]
}

@test "link — wants exactly two operands, and never prompts" {
  run "$BIN/link" "$TMP/a" </dev/null
  assert_failure 1
  refute_output --partial ">"
  run "$BIN/link" a b c </dev/null
  assert_failure 1
}

@test "link — says why it failed" {
  run "$BIN/link" "$TMP/nofile" "$TMP/b"
  assert_failure 1
  assert_output --partial "No such file or directory"
}
