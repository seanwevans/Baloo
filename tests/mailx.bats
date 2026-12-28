#!/usr/bin/env bats
load common

@test "mailx — long messages" {
  seq 400000 >"$TMP/m"
  run bash -c "'$BIN/mailx' -s long -f '$TMP/box' a <'$TMP/m'"
  assert_success
  assert_equal "$(grep -c '^[0-9][0-9]*$' "$TMP/box")" 400000
}

@test "mailx — lines that begin a message" {
  run bash -c "printf 'one\\nFrom here\\n' | '$BIN/mailx' -s \$'a\\nBcc: b' -f '$TMP/box' a"
  assert_success
  assert_equal "$(grep -c '^From ' "$TMP/box")" 1
  assert_equal "$(grep -c '^>From here' "$TMP/box")" 1
  assert_equal "$(grep -c '^Bcc' "$TMP/box")" 0
}
