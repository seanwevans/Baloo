#!/usr/bin/env bats
load common

@test "shred — writes random data of the same length" {
  head -c 100000 /dev/zero >"$TMP/f"
  run "$BIN/shred" "$TMP/f"
  assert_success
  assert_equal "$(stat -c %s "$TMP/f")" 100000
  [ "$(tr -d '\0' <"$TMP/f" | wc -c)" -gt 90000 ]
}

@test "shred — -z ends with zeros" {
  head -c 70000 /dev/urandom >"$TMP/f"
  run "$BIN/shred" -n 1 -z "$TMP/f"
  assert_success
  cmp "$TMP/f" <(head -c 70000 /dev/zero)
}

@test "shred — -u removes several files" {
  echo a >"$TMP/f"
  echo b >"$TMP/g"
  run "$BIN/shred" -u "$TMP/f" "$TMP/g"
  assert_success
  [ ! -e "$TMP/f" ]
  [ ! -e "$TMP/g" ]
}

@test "shred — reports errors and goes on" {
  echo a >"$TMP/g"
  run "$BIN/shred" -u "$TMP/nofile" "$TMP/g"
  assert_failure 1
  assert_output --partial "nofile: No such file or directory"
  [ ! -e "$TMP/g" ]
}
