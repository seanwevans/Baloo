#!/usr/bin/env bats
load common

@test "pwd — prints the path and a newline, nothing else" {
  cd "$TMP"
  "$BIN/pwd" -P >"$TMP/out"
  (pwd -P) | cmp - "$TMP/out"
}

@test "pwd — -L keeps a symbolic link, -P resolves it" {
  mkdir "$TMP/real"
  ln -s real "$TMP/link"
  cd "$TMP/link"
  run "$BIN/pwd" -L
  assert_output "$TMP/link"
  run "$BIN/pwd" -P
  assert_output "$(cd "$TMP/real" && pwd -P)"
}
