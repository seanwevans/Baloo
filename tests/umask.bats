#!/usr/bin/env bats
load common

@test "umask — an invalid mode is reported without stray bytes" {
  "$BIN/umask" 999 2>"$TMP/err" || true
  [ -s "$TMP/err" ]
  assert_equal "$(tr -d '\0' <"$TMP/err" | wc -c)" "$(wc -c <"$TMP/err")"
}

@test "umask — prints the current mask" {
  run bash -c "umask 027; '$BIN/umask'"
  assert_success
  assert_output --regexp '^0+27$'
}
