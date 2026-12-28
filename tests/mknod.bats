#!/usr/bin/env bats
load common

@test "mknod — makes a FIFO, with -m its mode" {
  run "$BIN/mknod" -m 600 "$TMP/p" p
  assert_success
  assert_equal "$(stat -c '%F %a' "$TMP/p")" "fifo 600"
}

@test "mknod — encodes large device numbers" {
  mknod "$TMP/probe" b 7 0 2>/dev/null || skip "needs permission to make devices"
  run "$BIN/mknod" "$TMP/b" b 300 70000
  assert_success
  assert_equal "$(stat -c '%t %T' "$TMP/b")" "12c 11170"
}

@test "mknod — says why it failed" {
  touch "$TMP/f"
  run "$BIN/mknod" "$TMP/f" p
  assert_failure 1
  assert_output --partial "File exists"
}
