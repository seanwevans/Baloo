#!/usr/bin/env bats
load common

@test "ls — -n shows numbers" {
  echo >"$TMP/f"
  run "$BIN/ls" -n "$TMP/f"
  assert_success
  assert_output --regexp "^-[rwx-]{9} 1 $(id -u) $(id -g) 1 "
  run "$BIN/ls" -gn "$TMP/f"
  assert_output --regexp "^-[rwx-]{9} 1 $(id -g) 1 "
}

@test "ls — -s shows the space taken" {
  mkdir "$TMP/d"
  head -c 100000 /dev/urandom >"$TMP/d/big"
  : >"$TMP/d/none"
  local kb width
  kb=$(($(stat -c %b "$TMP/d/big") / 2))
  width=${#kb}
  run "$BIN/ls" -s1 "$TMP/d"
  assert_output "total $kb
$kb big
$(printf "%${width}d" 0) none"
}

@test "ls — daylight saving time follows the rule of the zone" {
  touch -d @4085000000 "$TMP/summer"     # after the table in a zone file
  touch -d @4100000000 "$TMP/winter"
  TZ='EST5EDT,M3.2.0,M11.1.0' run "$BIN/ls" --full-time "$TMP"
  assert_line --partial "2099-06-12 22:13:20.000000000 -0400 summer"
  assert_line --partial "2099-12-03 11:53:20.000000000 -0500 winter"
}
