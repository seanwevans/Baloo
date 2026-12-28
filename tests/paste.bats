#!/usr/bin/env bats
load common

@test "paste — long lines" {
  head -c 3000000 /dev/zero | tr '\0' a >"$TMP/a"
  echo b >"$TMP/b"
  assert_equal "$("$BIN/paste" "$TMP/a" "$TMP/b" | wc -c)" 3000003
}

@test "paste — many files" {
  echo a >"$TMP/a"
  run bash -c "ulimit -n 1024; yes '$TMP/a' 2>/dev/null | head -600 | xargs '$BIN/paste' -d, | tr -d '\\n' | wc -c"
  assert_output 1199
}

@test "paste — reports errors" {
  echo a >"$TMP/a"
  run "$BIN/paste" -s "$TMP/nofile" "$TMP/a"
  assert_failure 1
  assert_line a
  assert_output --partial "nofile: No such file or directory"
  run bash -c "'$BIN/paste' '$TMP/a' >/dev/full"
  assert_failure 1
}
