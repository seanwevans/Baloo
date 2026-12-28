#!/usr/bin/env bats
load common

@test "batch — runs a script of any length" {
  { echo 'echo start'; head -c 9000 /dev/zero | tr '\0' '#'; echo; echo 'echo end'; } >"$TMP/cmds"
  run bash -c "'$BIN/batch' <'$TMP/cmds'"
  assert_success
  assert_output $'start\nend'
}
