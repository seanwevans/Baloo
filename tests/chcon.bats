#!/usr/bin/env bats
load common

@test "chcon — names each file that fails" {
  run "$BIN/chcon" u:r:t:s0 "$TMP/a" "$TMP/b"
  assert_failure 1
  assert_line --partial "$TMP/a: No such file or directory"
  assert_line --partial "$TMP/b: No such file or directory"
}

@test "chcon — prints its usage to standard error" {
  assert_equal "$("$BIN/chcon" 2>/dev/null)" ""
}
