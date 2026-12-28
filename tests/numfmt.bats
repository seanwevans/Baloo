#!/usr/bin/env bats
load common

@test "numfmt — to a readable form" {
  run "$BIN/numfmt" --to=iec 999 1024 1536 10240 1048575 -1500
  assert_output $'999\n1.0K\n1.5K\n10K\n1.0M\n-1.5K'
  run "$BIN/numfmt" --to=si 1500 999999 9951
  assert_output $'1.5K\n1.0M\n10K'
  run "$BIN/numfmt" --to=iec-i 4096
  assert_output "4.0Ki"
}

@test "numfmt — from a readable form" {
  run "$BIN/numfmt" --from=iec 1.2345K 2M
  assert_output $'1265\n2097152'
  run "$BIN/numfmt" --from=auto 1K 1Ki
  assert_output $'1000\n1024'
  run "$BIN/numfmt" --from=si --to=iec 1M
  assert_output "977K"
}

@test "numfmt — reads lines and keeps the rest of them" {
  run bash -c "printf '  2048 x y\\n4096\\n' | '$BIN/numfmt' --to=iec"
  assert_output $'  2.0K x y\n4.0K'
}

@test "numfmt — rounding and padding" {
  run "$BIN/numfmt" --round=down --to=si 1590
  assert_output "1.5K"
  run "$BIN/numfmt" --padding=6 --to=si 5000
  assert_output "  5.0K"
}

@test "numfmt — rejects bad input" {
  run "$BIN/numfmt" x
  assert_failure 2
  run "$BIN/numfmt" 5K
  assert_failure 2
  run "$BIN/numfmt" --from=si 19E
  assert_failure 2
}
