#!/usr/bin/env bats
load common

@test "cmp — finds a difference after the first MiB" {
  head -c 3000000 /dev/zero >"$TMP/a"
  cp "$TMP/a" "$TMP/b"
  run "$BIN/cmp" "$TMP/a" "$TMP/b"
  assert_success
  printf x | dd of="$TMP/b" bs=1 seek=2999999 conv=notrunc status=none
  run "$BIN/cmp" "$TMP/a" "$TMP/b"
  assert_failure 1
  assert_output "$TMP/a $TMP/b differ: char 3000000, line 1"
}

@test "cmp — skips and limits" {
  echo xxabc >"$TMP/a"
  echo abd >"$TMP/b"
  run "$BIN/cmp" -n 2 "$TMP/a" "$TMP/b" 2 0
  assert_success
  run "$BIN/cmp" -l "$TMP/a" "$TMP/b" 2 0
  assert_failure 1
  assert_output "3 143 144"
  run "$BIN/cmp" "$TMP/a" "$TMP/b" 100 100
  assert_success
}

@test "cmp — names a missing file" {
  echo a >"$TMP/a"
  run "$BIN/cmp" "$TMP/a" "$TMP/nofile"
  assert_failure 2
  assert_output --partial "nofile: No such file or directory"
  run "$BIN/cmp" "$TMP/a" "$TMP/a" x
  assert_failure 2
}
