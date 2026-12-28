#!/usr/bin/env bats
load common

@test "at — runs a script of any length" {
  { echo 'echo start'; head -c 9000 /dev/zero | tr '\0' '#'; echo; echo 'echo end'; } >"$TMP/cmds"
  run bash -c "'$BIN/at' 0 <'$TMP/cmds'"
  assert_success
  assert_output $'start\nend'
}

@test "at — rejects a time that is not a number" {
  run bash -c "echo 'echo ran' | '$BIN/at' xyz"
  assert_failure
  refute_line "ran"
}
