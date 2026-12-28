#!/usr/bin/env bats
load common

@test "cut — handles long lines" {
  { head -c 20000 /dev/zero | tr '\0' a; echo :end; } >"$TMP/f"
  assert_equal "$("$BIN/cut" -d: -f1 "$TMP/f" | wc -c)" 20001
  assert_equal "$("$BIN/cut" -d: -f2 "$TMP/f")" end
  assert_equal "$("$BIN/cut" -c 20001- "$TMP/f")" :end
}

@test "cut — fields can be empty, and lists in any order" {
  printf ':a:b\nx:y:z\nplain\n' >"$TMP/f"
  run "$BIN/cut" -d: -f 3,1-1 "$TMP/f"
  assert_output "$(printf ':b\nx:z\nplain')"
  run "$BIN/cut" -s -d: -f 2- "$TMP/f"
  assert_output "$(printf 'a:b\ny:z')"
}

@test "cut — reads all files and reports missing ones" {
  echo ab >"$TMP/f"
  echo cd >"$TMP/g"
  run "$BIN/cut" -c1 "$TMP/f" "$TMP/nofile" "$TMP/g"
  assert_failure 1
  assert_line a
  assert_line --partial "nofile: No such file or directory"
  assert_line c
}

@test "cut — rejects invalid lists" {
  local l
  for l in 0 - 3-1 a 1, 1--2; do
    run "$BIN/cut" -f "$l" /dev/null
    assert_failure 1
  done
}
