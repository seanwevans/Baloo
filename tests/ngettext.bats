#!/usr/bin/env bats
load common

@test "ngettext — chooses by count" {
  run "$BIN/ngettext" apple apples 1
  assert_success
  assert_output "apple"
  run "$BIN/ngettext" apple apples 0
  assert_output "apples"
}

@test "ngettext — rejects a count that is not a number" {
  run "$BIN/ngettext" apple apples x
  assert_failure 1
}
