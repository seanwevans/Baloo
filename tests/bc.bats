#!/usr/bin/env bats
load common

@test "bc — large input" {
  assert_equal "$(seq 200000 | sed 's/$/+1/' | "$BIN/bc" | tail -n1)" 200001
  assert_equal "$(seq -s+ 300000 | "$BIN/bc")" 45000150000
}
