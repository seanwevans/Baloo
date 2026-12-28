#!/usr/bin/env bats
load common

data() {
  printf 'a 1 x\nb 2\nb 3 y z\nd 4\n' >"$TMP/1"
  printf 'a A\nb B\nb BB q\nc C\n' >"$TMP/2"
}

@test "join — joins every pair of a repeated key" {
  data
  run "$BIN/join" "$TMP/1" "$TMP/2"
  assert_success
  assert_output $'a 1 x A\nb 2 B\nb 2 BB q\nb 3 y z B\nb 3 y z BB q'
}

@test "join — prints lines without a match" {
  data
  run "$BIN/join" -v1 -v2 "$TMP/1" "$TMP/2"
  assert_output $'c C\nd 4'
  run "$BIN/join" -a1 -a2 -e - -o 0,1.3,2.2 "$TMP/1" "$TMP/2"
  assert_line --index 0 "a x A"
  assert_line --index 5 "c - C"
  assert_line --index 6 "d - -"
}

@test "join — separators, fields and case" {
  printf 'a:1::x\nb::2\n' >"$TMP/1"
  printf '1:A:q\n2:B:\n' >"$TMP/2"
  run "$BIN/join" -i -t: -2 2 "$TMP/1" "$TMP/2"
  assert_output $'a:1::x:1:q\nb::2:2:'
}

@test "join — reports missing files and unsorted input" {
  data
  run "$BIN/join" "$TMP/1" "$TMP/nofile"
  assert_failure 1
  printf 'b 1\na 2\n' >"$TMP/1"
  run "$BIN/join" "$TMP/1" "$TMP/2"
  assert_failure 1
  assert_output --partial "not in sorted order"
}
