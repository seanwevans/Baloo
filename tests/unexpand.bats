#!/usr/bin/env bats
load common

@test "unexpand — only leading blanks by default" {
  printf '        a       b\n' >"$TMP/f"
  run "$BIN/unexpand" "$TMP/f"
  assert_output $'\ta       b'
  run "$BIN/unexpand" -a "$TMP/f"
  assert_output $'\ta\tb'
}

@test "unexpand — tab stops match coreutils" {
  local o
  printf 'a  \tb   \t\tc \td\n   \t x          y\n' >"$TMP/f"
  for o in -a -t4 -t1 -t3,7,11 -t2; do
    assert_equal "$("$BIN/unexpand" $o "$TMP/f")" "$(unexpand $o "$TMP/f")"
  done
}
