#!/usr/bin/env bats
load common

@test "kill — signals several processes" {
  sleep 30 3>&- &
  local a=$!
  sleep 30 3>&- &
  local b=$!
  run "$BIN/kill" -s sigkill "$a" "$b"
  assert_success
  run wait "$a"
  assert_failure
  run wait "$b"
  assert_failure
  ! /bin/kill -0 "$a" 2>/dev/null
  ! /bin/kill -0 "$b" 2>/dev/null
}

@test "kill — gives the reason and goes on" {
  run "$BIN/kill" -0 99999999 x "$$"
  assert_failure 1
  assert_line "kill: 99999999: No such process"
  assert_line "kill: x: invalid process id"
}

@test "kill — -l translates" {
  run "$BIN/kill" -l 9 137 HUP sigterm
  assert_success
  assert_output $'KILL\nKILL\n1\n15'
}
