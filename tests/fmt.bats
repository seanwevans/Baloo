#!/usr/bin/env bats
load common

@test "fmt — many files" {
  echo word >"$TMP/f"
  assert_equal "$(yes "$TMP/f" 2>/dev/null | head -2000 | xargs "$BIN/fmt" | wc -w)" 2000
}

@test "fmt — reports errors" {
  echo word >"$TMP/f"
  run "$BIN/fmt" "$TMP/nofile" "$TMP/f"
  assert_failure 1
  assert_output --partial "nofile: No such file or directory"
  assert_line word
  run "$BIN/fmt" -w x "$TMP/f"
  assert_failure 1
  run "$BIN/fmt" -w
  assert_failure 1
  run bash -c "'$BIN/fmt' '$TMP/f' >/dev/full"
  assert_failure 1
}
