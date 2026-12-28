#!/usr/bin/env bats
load common

@test "pathchk — -p checks for portable names" {
  run "$BIN/pathchk" -p a/b.c_d-e
  assert_success
  run "$BIN/pathchk" -p "a b"
  assert_failure 1
  assert_output --partial "a b: "
  run "$BIN/pathchk" -p abcdefghijklmno
  assert_failure 1
}

@test "pathchk — -P rejects a leading dash" {
  run "$BIN/pathchk" -P a/-b
  assert_failure 1
  run "$BIN/pathchk" -P a/b-
  assert_success
}

@test "pathchk — parts have to be directories" {
  touch "$TMP/f"
  run "$BIN/pathchk" "$TMP/f/x" "$TMP/new"
  assert_failure 1
  assert_output "pathchk: $TMP/f/x: Not a directory"
}
