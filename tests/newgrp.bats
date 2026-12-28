#!/usr/bin/env bats
load common

@test "newgrp — looks up a group by name" {
  [ "$(id -u)" = 0 ] || skip "needs root"
  run "$BIN/newgrp" daemon id -g
  assert_success
  assert_output "$(getent group daemon | cut -d: -f3)"
}

@test "newgrp — refuses an unknown group" {
  run "$BIN/newgrp" nosuchgroup echo ran
  assert_failure 1
  refute_line "ran"
}
