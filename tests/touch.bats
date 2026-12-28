#!/usr/bin/env bats
load common

@test "touch — sets the date" {
  local d
  for d in 2020-01-01 2024-02-29T12:34:56 "1999-12-31 23:59" 2001-02-03T04:05:06.25Z @86400 @-1.5; do
    "$BIN/touch" -d "$d" "$TMP/f"
    TZ=UTC0 touch -d "$d" "$TMP/g"
    assert_equal "$(stat -c %.Y "$TMP/f")" "$(stat -c %.Y "$TMP/g")"
  done
  "$BIN/touch" -t 202401020304.05 "$TMP/f"
  assert_equal "$(TZ=UTC0 stat -c %y "$TMP/f" | cut -c1-19)" "2024-01-02 03:04:05"
}

@test "touch — rejects dates that do not exist" {
  local d
  for d in 2023-02-29 2020-13-01 2020-01-01T25:00 x 2020-01-01x; do
    run "$BIN/touch" -d "$d" "$TMP/f"
    assert_failure 1
    [ ! -e "$TMP/f" ]
  done
  run "$BIN/touch" -t 13010000 "$TMP/f"
  assert_failure 1
}

@test "touch — reports what it cannot create" {
  run "$BIN/touch" "$TMP/nodir/f"
  assert_failure 1
  assert_output --partial "nodir/f: No such file or directory"
  run "$BIN/touch" -c "$TMP/nofile"
  assert_success
  [ ! -e "$TMP/nofile" ]
}

@test "touch — does not wait for a named pipe" {
  mkfifo "$TMP/p"
  run timeout 5 "$BIN/touch" "$TMP/p"
  assert_success
}

@test "touch — dates are in the local time zone" {
  cd "$TMP"
  TZ=EST5EDT,M3.2.0,M11.1.0 "$BIN/touch" -d '2024-07-01 12:00' summer
  assert_equal "$(stat -c %Y summer)" 1719849600
  TZ=EST5EDT,M3.2.0,M11.1.0 "$BIN/touch" -t 202401011200.30 winter
  assert_equal "$(stat -c %Y winter)" 1704128430
  TZ=EST5EDT,M3.2.0,M11.1.0 "$BIN/touch" -d 2024-07-01T12:00Z utc
  assert_equal "$(stat -c %Y utc)" 1719835200
  TZ=EST5EDT,M3.2.0,M11.1.0 "$BIN/touch" -d @5 seconds
  assert_equal "$(stat -c %Y seconds)" 5
}
