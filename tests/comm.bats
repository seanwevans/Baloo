#!/usr/bin/env bats
load common

@test "comm — options can be combined" {
  printf 'a\nb\nc\n' >"$TMP/1"
  printf 'b\nc\nd\n' >"$TMP/2"
  run "$BIN/comm" -12 "$TMP/1" "$TMP/2"
  assert_output $'b\nc'
  run "$BIN/comm" -3 "$TMP/1" "$TMP/2"
  assert_output $'a\n\td'
  run "$BIN/comm" -2 -3 "$TMP/1" - <"$TMP/2"
  assert_output "a"
}

@test "comm — handles long lines" {
  head -c 9000 /dev/zero | tr '\0' a >"$TMP/1"
  { cat "$TMP/1"; echo; echo b; } >"$TMP/2"
  run bash -c "'$BIN/comm' -13 '$TMP/1' '$TMP/2'"
  assert_output "b"
}

@test "comm — reports missing files and unsorted input" {
  printf 'b\na\n' >"$TMP/1"
  printf 'b\nc\n' >"$TMP/2"
  run "$BIN/comm" "$TMP/1" "$TMP/2"
  assert_failure 1
  assert_output --partial "not in sorted order"
  run "$BIN/comm" "$TMP/1" "$TMP/nofile"
  assert_failure 1
}
