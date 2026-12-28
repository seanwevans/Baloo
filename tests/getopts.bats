#!/usr/bin/env bats
load common

@test "getopts — puts options in a standard form" {
  run "$BIN/getopts" ab:c -a -bfoo -cb bar x y
  assert_success
  assert_output "-a -b foo -c -b bar -- x y"
}

@test "getopts — stops at --" {
  run "$BIN/getopts" a -- -a
  assert_output -- "-- -a"
}

@test "getopts — reports a bad option and a missing argument" {
  run "$BIN/getopts" a -z
  assert_failure 1
  assert_output --partial "z"
  run "$BIN/getopts" a: -a
  assert_failure 1
}
