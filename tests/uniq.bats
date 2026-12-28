#!/usr/bin/env bats
load common

@test "uniq — keeps long lines whole" {
  head -c 70000 /dev/zero | tr '\0' x >"$TMP/f"
  echo >>"$TMP/f"
  "$BIN/uniq" "$TMP/f" >"$TMP/out"
  cmp "$TMP/f" "$TMP/out"
}

@test "uniq — options match coreutils" {
  local o
  printf 'a 1\na 1\nA 1\nb 2\nc 2\nc 2\nc 2\n' >"$TMP/f"
  for o in -c -d -u -i -ci -f1 -s1 -w1 -du; do
    assert_equal "$("$BIN/uniq" $o "$TMP/f")" "$(uniq $o "$TMP/f")"
  done
}

@test "uniq — a missing file is named" {
  run "$BIN/uniq" "$TMP/nofile"
  assert_failure 1
  assert_output --partial "nofile"
}
