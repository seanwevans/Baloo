#!/usr/bin/env bats
load common

@test "env — a later assignment replaces an earlier one" {
  run "$BIN/env" -i A=1 A=2
  assert_success
  assert_output "A=2"
}

@test "env — -C changes directory" {
  mkdir "$TMP/d"
  run "$BIN/env" -C "$TMP/d" pwd -P
  assert_success
  assert_output "$(cd "$TMP/d" && pwd -P)"
}

@test "env — exits 126 for a command that cannot be run, 127 for a missing one" {
  echo x >"$TMP/f"
  run "$BIN/env" "$TMP/f"
  assert_failure 126
  run -127 "$BIN/env" nosuchcommand
}
