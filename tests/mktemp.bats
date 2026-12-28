#!/usr/bin/env bats
load common

@test "mktemp — long templates" {
  run "$BIN/mktemp" "$TMP/$(printf 'a%.0s' {1..60000})XXXXXX"
  assert_failure 1
  assert_output --partial "too long"
  run "$BIN/mktemp" -p
  assert_failure 1
}

@test "mktemp — long options" {
  run "$BIN/mktemp" --tmpdir="$TMP" --suffix=.txt fooXXXXXX
  assert_success
  [[ "$output" == "$TMP"/foo??????.txt ]]
  [ -f "$output" ]
  run "$BIN/mktemp" --directory --tmpdir="$TMP"
  assert_success
  [ -d "$output" ]
}

@test "mktemp — leaves no file when it cannot print the name" {
  mkdir "$TMP/d"
  run bash -c "'$BIN/mktemp' -p '$TMP/d' >/dev/full"
  assert_failure 1
  assert_equal "$(ls "$TMP/d" | wc -l)" 0
}
