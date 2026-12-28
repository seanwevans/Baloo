#!/usr/bin/env bats
load common

@test "whoami — matches the system" {
  run "$BIN/whoami"
  assert_success
  assert_output "$(whoami)"
}

@test "whoami — a full disk is an error" {
  run bash -c "'$BIN/whoami' >/dev/full"
  assert_failure 1
}
