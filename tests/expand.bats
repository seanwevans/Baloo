#!/usr/bin/env bats
load common

@test "expand — converts every file" {
  printf 'a\tb\n' >"$TMP/1"
  printf '\tc\td\n' >"$TMP/2"
  run "$BIN/expand" -t 4 "$TMP/1" "$TMP/2"
  assert_output $'a   b\n    c   d'
  run "$BIN/expand" -i -t 4 "$TMP/1" "$TMP/2"
  assert_output $'a\tb\n    c\td'
  run "$BIN/expand" -t 2,5 "$TMP/2"
  assert_output "  c  d"
}

@test "expand — reports a missing file and goes on" {
  printf 'a\tb\n' >"$TMP/1"
  run "$BIN/expand" "$TMP/nofile" "$TMP/1"
  assert_failure 1
  assert_line "a       b"
  assert_line --partial "nofile: No such file or directory"
}

@test "expand — rejects invalid tab stops" {
  run "$BIN/expand" -t 0 /dev/null
  assert_failure 1
  run "$BIN/expand" -t 5,2 /dev/null
  assert_failure 1
}
