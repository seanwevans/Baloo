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

@test "numfmt — --field and --delimiter" {
  run "$BIN/numfmt" --field=2- --to=si <<<"1000 2000 3000"
  assert_output "1000 2.0K 3.0K"
  run "$BIN/numfmt" -d: --field=1,3 --to=si <<<"1000:2000:3000"
  assert_output "1.0K:2000:3.0K"
  run "$BIN/numfmt" --field=3-2 1
  assert_failure 1
}

@test "numfmt — --format" {
  run "$BIN/numfmt" --to=si --format='<%8.2f>' 1500 -999999
  assert_output $'<   1.50K>\n<  -1.00M>'
  run "$BIN/numfmt" --format='%06.1f%%' 2.5
  assert_output "0002.5%"
  run "$BIN/numfmt" --to=iec --format='%-8f|' 2048
  assert_output "2.0K    |"
  run "$BIN/numfmt" --format='%d' 1
  assert_failure 1
}

@test "numfmt — --suffix, units, --header and -z" {
  run "$BIN/numfmt" --suffix=B --from=si 5KB 6K
  assert_output $'5000B\n6000B'
  run "$BIN/numfmt" --from-unit=512 --to-unit=Ki 4
  assert_output 2
  run "$BIN/numfmt" --header --to=si <<<$'1000\n1000'
  assert_output $'1000\n1.0K'
  run bash -c "printf '1000\\0002000\\000' | '$BIN/numfmt' -z --to=si | tr '\\0' @"
  assert_output "1.0K@2.0K@"
}

@test "numfmt — --invalid" {
  run --separate-stderr "$BIN/numfmt" --invalid=fail --to=si <<<$'x\n1000'
  assert_failure 2
  assert_output $'x\n1.0K'
  run "$BIN/numfmt" --invalid=ignore --to=si <<<$'x\n1000'
  assert_success
  assert_output $'x\n1.0K'
}

@test "numfmt — large numbers are exact" {
  run "$BIN/numfmt" --from=iec 7E
  assert_output 8070450532247928832
  run "$BIN/numfmt" --from=si --to=si 1000R
  assert_output 1.0Q
}
