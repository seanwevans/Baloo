#!/usr/bin/env bats
load common

@test "head — a negative count leaves out the end" {
  seq 5 >"$TMP/f"
  run "$BIN/head" -n -3 "$TMP/f"
  assert_output $'1\n2'
  run "$BIN/head" -c -4 "$TMP/f"
  assert_output $'1\n2\n3'
  run "$BIN/head" -n -9 "$TMP/f"
  assert_output ""
}

@test "head — accepts suffixes and rejects other counts" {
  run bash -c "seq 3000 | '$BIN/head' -n 1K | tail -1"
  assert_output "1024"
  run "$BIN/head" -n x /dev/null
  assert_failure 1
  run "$BIN/head" /dev/null -c
  assert_failure 1
}

@test "head — leaves the rest of its input for the next command" {
  seq 9 >"$TMP/f"
  run bash -c "('$BIN/head' -n 2; cat) <'$TMP/f'"
  assert_output "$(seq 9)"
  run bash -c "seq 9 | ('$BIN/head' -n 2; cat)"
  assert_output "$(seq 9)"
}

@test "head — reports a missing file or a directory and goes on" {
  seq 3 >"$TMP/f"
  run "$BIN/head" -q "$TMP/nofile" "$TMP" "$TMP/f" -n 1
  assert_failure 1
  assert_line "1"
  assert_line --partial "Is a directory"
}
