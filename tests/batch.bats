#!/usr/bin/env bats
load common

@test "batch — runs a script when the load allows it" {
  export HOME="$TMP" MAIL="$TMP/box" PATH="$BIN:$PATH"
  { echo 'echo start'; head -c 9000 /dev/zero | tr '\0' '#'; echo; echo 'echo end'; } >"$TMP/cmds"
  run "$BIN/batch" <"$TMP/cmds"
  assert_success
  assert_output --partial "job 1 at "
  # it ran already, or waits in its queue on a busy system
  for _ in {1..50}; do
    grep -q '^end' "$TMP/box" 2>/dev/null && return 0
    sleep 0.1
  done
  run "$BIN/at" -l
  assert_output --partial " b "
  "$BIN/at" -r 1
}
