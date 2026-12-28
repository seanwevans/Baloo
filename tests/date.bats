#!/usr/bin/env bats
load common

@test "date — knows daylight saving time after 2037" {
  run env TZ=America/New_York "$BIN/date" -d @4086000000 "+%F %T %Z"
  assert_output "2099-06-24 12:00:00 EDT"
  run env TZ=Australia/Sydney "$BIN/date" -d @4070908800 "+%F %T %z"
  assert_output "2099-01-01 11:00:00 +1100"
}

@test "date — understands zone rules" {
  run env TZ=XYZ-3:30 "$BIN/date" -d @0 "+%F %T %Z %z"
  assert_output "1970-01-01 03:30:00 XYZ +0330"
  run env "TZ=<+05>-5<+07>-7,J60/1,300/-3" "$BIN/date" -d @1720000000 "+%T %Z"
  assert_output "16:46:40 +07"
}

@test "date — rejects dates that do not exist" {
  local d
  for d in 2020-02-30 2023-02-29 2020-13-01 2020-00-01 "2020-01-01 25:00" "2020-01-01 10:61"; do
    run "$BIN/date" -d "$d"
    assert_failure 1
  done
  run "$BIN/date" -d 2024-02-29 +%j
  assert_output 060
}

@test "date — prints weeks and names" {
  local d
  for d in 2020-12-31 2021-01-03 2021-01-04 2024-12-30 2026-06-15; do
    assert_equal "$(TZ=UTC0 "$BIN/date" -d "$d" "+%U %V %W %G %g %q %c %x %X %P")" \
      "$(TZ=UTC0 LC_ALL=C date -d "$d" "+%U %V %W %G %g %q %c %x %X %P")"
    assert_equal "$(TZ=UTC0 "$BIN/date" -d "$d" "+%-d %_m %^a %:z %3N %05d %Q")" \
      "$(TZ=UTC0 LC_ALL=C date -d "$d" "+%-d %_m %^a %:z %3N %05d %Q")"
  done
}
