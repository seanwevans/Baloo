#!/usr/bin/env bats
load common

@test "logname — names the login user, and fails when there is none" {
  local uid
  uid=$(cat /proc/self/loginuid 2>/dev/null || echo 4294967295)
  run bash -c "'$BIN/logname' </dev/null"
  if [ "$uid" = 4294967295 ]; then
    assert_failure 1
    assert_output --partial "no login name"
  else
    assert_output "$(id -nu "$uid")"
  fi
}
