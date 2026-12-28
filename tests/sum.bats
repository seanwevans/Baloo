#!/usr/bin/env bats
load common

@test "sum — matches coreutils" {
  cd "$TMP"
  printf 'hello\n' >a
  head -c 10007 /dev/zero | tr '\0' z >b
  : >c
  assert_equal "$("$BIN/sum" a b c)" "$(sum a b c)"
  assert_equal "$("$BIN/sum" -s a b c)" "$(sum -s a b c)"
  assert_equal "$("$BIN/sum" <b)" "$(sum <b)"
}

@test "sum — a missing file is an error, the rest are still summed" {
  cd "$TMP"
  echo hi >a
  run "$BIN/sum" nofile a
  assert_failure 1
  assert_line --partial " a"
}
