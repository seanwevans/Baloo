#!/usr/bin/env bats
load common

@test "groups — rejects operands" {
  run "$BIN/groups" root
  assert_failure 1
  assert_output --partial "Usage: groups"
}

@test "groups — shows all groups" {
  [ "$(id -u)" -eq 0 ] || skip "needs root to set groups"
  command -v setpriv >/dev/null || skip "needs setpriv"
  run setpriv --regid 5 --groups "$(seq -s, 1000 1400)" "$BIN/groups"
  assert_success
  assert_output "5 $(seq -s' ' 1000 1400)"
}
