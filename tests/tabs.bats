#!/usr/bin/env bats
load common

stops() { "$BIN/tabs" "$@" | tr -d '\r' | sed 's/\x1b\[3g//; s/\x1bH/T/g'; }

@test "tabs — sets stops every N columns" {
  export COLUMNS=12
  assert_equal "$(stops -4)" "T    T    T"
  assert_equal "$(stops)" "T        T"
  assert_equal "$(stops -0)" ""
}

@test "tabs — sets stops from a list" {
  export COLUMNS=12
  assert_equal "$(stops 3,5,+4,40)" "  T  T    T"
  assert_equal "$(stops -T xterm 2 4)" " T  T"
  assert_equal "$(stops -a)" "T         T"
}

@test "tabs — rejects invalid lists without output" {
  local l
  for l in 5,3 0 x 3,3; do
    run "$BIN/tabs" "$l"
    assert_failure 1
    assert_output "tabs: invalid tab stop"
  done
}
