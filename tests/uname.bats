#!/usr/bin/env bats
load common

@test "uname — single and combined options match the system" {
  local o
  for o in -s -n -r -v -m -o -sr -rs -snrvm; do
    assert_equal "$("$BIN/uname" $o)" "$(uname $o)"
  done
}

@test "uname — -a has every field the kernel reports" {
  run "$BIN/uname" -a
  assert_success
  assert_output "$(uname -snrvm) $(uname -o)"
}

@test "uname — rejects an unknown option" {
  run "$BIN/uname" -x
  assert_failure 1
}
