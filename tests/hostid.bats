#!/usr/bin/env bats
load common

@test "hostid — agrees with the system when the host is in /etc/hosts" {
  command -v hostid >/dev/null || skip "no hostid to compare with"
  grep -qwF "$(uname -n)" /etc/hosts || [ -e /etc/hostid ] || skip "host is only known to DNS"
  run "$BIN/hostid"
  assert_success
  assert_output "$(hostid)"
}

@test "hostid — prints eight hex digits" {
  run "$BIN/hostid"
  assert_success
  assert_output --regexp '^[0-9a-f]{8}$'
}
