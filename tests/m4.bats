#!/usr/bin/env bats
load common

@test "m4 — many macros and long texts" {
  {
    for i in {1..2000}; do echo "define(\`name$i', \`value$i')dnl"; done
    echo "define(\`long', \`$(printf 'z%.0s' {1..5000})')dnl"
    for i in {1..2000}; do echo "name$i and some more text for a large file"; done
    echo long
  } >"$TMP/f"
  "$BIN/m4" "$TMP/f" >"$TMP/o"
  assert_equal "$(wc -l <"$TMP/o")" 2001
  assert_equal "$(sed -n 1999p "$TMP/o")" "value1999 and some more text for a large file"
  assert_equal "$(tail -n1 "$TMP/o" | wc -c)" 5001
}

@test "m4 — reports errors" {
  echo text >"$TMP/f"
  run "$BIN/m4" "$TMP/nofile" "$TMP/f"
  assert_failure 1
  assert_output --partial "nofile: No such file or directory"
  assert_line text
  run bash -c "'$BIN/m4' - <'$TMP/f' >/dev/full"
  assert_failure 1
}
