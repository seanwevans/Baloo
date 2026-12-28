#!/usr/bin/env bats
load common

@test "shuf — -n limits, -e and -i choose the input" {
  run bash -c "seq 100 | '$BIN/shuf' -n 7 | sort -u | wc -l"
  assert_output --regexp '^ *7$'
  run bash -c "'$BIN/shuf' -e a b c | sort | tr -d '\\n'"
  assert_output "abc"
  run bash -c "'$BIN/shuf' -i 8-12 | sort -n | tr '\\n' ' '"
  assert_output "8 9 10 11 12 "
  run bash -c "'$BIN/shuf' -i 1-1000000000 -n 3 | wc -l"
  assert_output --regexp '^ *3$'
}

@test "shuf — -r repeats and -o can be the input" {
  run bash -c "'$BIN/shuf' -r -n 200 -e a b | sort -u | tr -d '\\n'"
  assert_output "ab"
  seq 50 >"$TMP/f"
  run "$BIN/shuf" -o "$TMP/f" "$TMP/f"
  assert_success
  assert_equal "$(sort -n "$TMP/f")" "$(seq 50)"
}

@test "shuf — reports errors" {
  run "$BIN/shuf" "$TMP/nofile"
  assert_failure 1
  run "$BIN/shuf" -n x /dev/null
  assert_failure 1
  run "$BIN/shuf" -i 5-3
  assert_failure 1
}
