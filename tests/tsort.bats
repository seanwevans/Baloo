#!/usr/bin/env bats
load common

@test "tsort — sorts many names" {
  seq 1 5000 | awk '{ print $1, $1 + 1 }' | sort -R >"$TMP/f"
  assert_equal "$("$BIN/tsort" "$TMP/f" | cksum)" "$(seq 1 5001 | cksum)"
}

@test "tsort — a pair of the same word is no loop" {
  run "$BIN/tsort" <<<"a a"
  assert_success
  assert_output a
}

@test "tsort — reports loops and prints all names" {
  printf 'a b\nb c\nc b\n' >"$TMP/f"
  run "$BIN/tsort" "$TMP/f"
  assert_failure 1
  assert_line "tsort: b"
  assert_line "tsort: c"
  assert_line a
  assert_line b
  assert_line c
}

@test "tsort — rejects an odd number of words" {
  run "$BIN/tsort" <<<"a b c"
  assert_failure 1
  assert_output --partial "odd number"
}
