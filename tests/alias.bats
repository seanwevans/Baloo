#!/usr/bin/env bats
load common

@test "alias — defines, replaces and shows" {
  export HOME="$TMP"
  run "$BIN/alias" "ll=ls -l" "q=it's"
  assert_success
  "$BIN/alias" "ll=ls -la"
  run "$BIN/alias"
  assert_line "ll='ls -la'"
  assert_line "q='it'\\''s'"
  assert_equal "${#lines[@]}" 2
  run "$BIN/alias" nope
  assert_failure 1
}

@test "alias — keeps definitions private to the user" {
  export HOME="$TMP"
  "$BIN/alias" a=b
  assert_equal "$(stat -c %a "$TMP/.baloo_aliases")" 600
}

@test "unalias — removes one or all" {
  export HOME="$TMP"
  "$BIN/alias" a=1 b=2 c=3
  run "$BIN/unalias" b
  assert_success
  run "$BIN/alias"
  assert_output $'a=\'1\'\nc=\'3\''
  run "$BIN/unalias" b
  assert_failure 1
  "$BIN/unalias" -a
  run "$BIN/alias"
  assert_output ""
}
