#!/usr/bin/env bats
load common

@test "nproc — output ends in a newline" {
  "$BIN/nproc" >"$TMP/out"
  assert_equal "$(wc -l <"$TMP/out")" 1
  assert_equal "$(cat "$TMP/out")" "$(env -u OMP_NUM_THREADS -u OMP_THREAD_LIMIT nproc)"
}

@test "nproc — --ignore leaves at least one" {
  run "$BIN/nproc" --ignore=100000
  assert_success
  assert_output "1"
}
