#!/usr/bin/env bats
load common

@test "strings — all the files" {
  printf 'first\1' >"$TMP/a"
  printf 'second\1' >"$TMP/b"
  run "$BIN/strings" "$TMP/a" "$TMP/b"
  assert_success
  assert_output $'first\nsecond'
  run "$BIN/strings" "$TMP/nofile" "$TMP/b"
  assert_failure 1
  assert_output --partial "nofile: No such file or directory"
  assert_output --partial second
}

@test "strings — long strings" {
  printf '\1%0100000d\1' 7 >"$TMP/a"
  assert_equal "$("$BIN/strings" "$TMP/a" | wc -c)" 100001
}

@test "strings — reports a write error" {
  run bash -c "echo hello | '$BIN/strings' >/dev/full"
  assert_failure 1
}
