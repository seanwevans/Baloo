#!/usr/bin/env bats
load common

@test "cat — a directory is an error" {
  run "$BIN/cat" "$TMP"
  assert_failure 1
  assert_output --partial "Is a directory"
}

@test "cat — carries on after a missing file, then fails" {
  echo hi >"$TMP/f"
  run "$BIN/cat" "$TMP/nofile" "$TMP/f"
  assert_failure 1
  assert_line "hi"
}

@test "cat — accepts -u" {
  echo hi >"$TMP/f"
  run "$BIN/cat" -u "$TMP/f"
  assert_success
  assert_output "hi"
}

@test "cat — a full disk is an error" {
  echo hi >"$TMP/f"
  run bash -c "'$BIN/cat' '$TMP/f' >/dev/full"
  assert_failure 1
}
