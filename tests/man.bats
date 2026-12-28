#!/usr/bin/env bats
load common

@test "man — long names and paths" {
  long="$(printf 'a%.0s' {1..60000})"
  run "$BIN/man" "$long"
  assert_failure
  [ "$status" -lt 128 ]
  run "$BIN/man" -M "$long" ls
  assert_failure
  [ "$status" -lt 128 ]
}
