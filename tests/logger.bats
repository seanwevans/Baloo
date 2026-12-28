#!/usr/bin/env bats
load common

@test "logger — -s shows the tag and the whole message" {
  run bash -c "'$BIN/logger' -s -t mytag several words here 2>&1 >/dev/null"
  assert_success
  assert_output "mytag: several words here"
}

@test "logger — rejects an unknown option" {
  run "$BIN/logger" -Z message
  assert_failure
}
