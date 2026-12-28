#!/usr/bin/env bats
load common

@test "tail — many files" {
  echo text >"$TMP/f"
  assert_equal "$(yes "$TMP/f" 2>/dev/null | head -300 | xargs "$BIN/tail" -q | wc -l)" 300
}

@test "tail — no lines" {
  seq 5 >"$TMP/f"
  run "$BIN/tail" -n 0 "$TMP/f"
  assert_success
  assert_output ""
  run "$BIN/tail" -2 "$TMP/f"
  assert_output $'4\n5'
}

@test "tail — reports errors" {
  run "$BIN/tail" -n x
  assert_failure 1
  run "$BIN/tail" /
  assert_failure 1
  assert_output --partial "Is a directory"
  run bash -c "echo a | '$BIN/tail' >/dev/full"
  assert_failure 1
  run "$BIN/tail" "$(printf 'a%.0s' {1..60000})"
  assert_failure 1
}
