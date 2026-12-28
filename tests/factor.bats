#!/usr/bin/env bats
load common

@test "factor — large numbers" {
  run timeout 10 "$BIN/factor" 18446744073709551615 18446744073709551557 18446743979220271189 1000000016000000063
  assert_success
  assert_line --index 0 "18446744073709551615: 3 5 17 257 641 65537 6700417"
  assert_line --index 1 "18446744073709551557: 18446744073709551557"
  assert_line --index 2 "18446743979220271189: 4294967279 4294967291"
  assert_line --index 3 "1000000016000000063: 1000000007 1000000009"
}

@test "factor — matches coreutils" {
  command -v factor >/dev/null || skip "nothing to compare with"
  run bash -c "seq 0 20000 | '$BIN/factor' | cmp - <(seq 0 20000 | factor)"
  assert_success
}

@test "factor — reports bad numbers and goes on" {
  run "$BIN/factor" x 99999999999999999999 1 12
  assert_failure 1
  assert_line "1:"
  assert_line "12: 2 2 3"
}
