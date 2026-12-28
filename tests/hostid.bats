#!/usr/bin/env bats
load common

@test "hostid — agrees with the system when the host is in /etc/hosts" {
  command -v hostid >/dev/null || skip "no hostid to compare with"
  local host files
  host=$(uname -n)
  files=$(getent -s files ahostsv4 "$host" | head -n 1)
  [ -e /etc/hostid ] || { [ -n "$files" ] && [ "$files" = "$(getent ahostsv4 "$host" | head -n 1)" ]; } ||
    skip "the system resolves this host by other means than /etc/hosts"
  run "$BIN/hostid"
  assert_success
  assert_output "$(hostid)"
}

@test "hostid — prints eight hex digits" {
  run "$BIN/hostid"
  assert_success
  assert_output --regexp '^[0-9a-f]{8}$'
}
