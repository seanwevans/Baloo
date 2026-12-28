#!/usr/bin/env bats
load common

@test "stat — prints owners, times and widths" {
  echo hello >"$TMP/f"
  chmod 640 "$TMP/f"
  touch -d "2020-02-29 12:34:56.789 UTC" "$TMP/f"
  run "$BIN/stat" -c '%U|%5s|%-5s|%05s|%#a|%.3Y|%y|%%' "$TMP/f"
  assert_success
  assert_output "$(id -un)|    6|6    |00006|0640|1582979696.789|2020-02-29 12:34:56.789000000 +0000|%"
}

@test "stat — times before 1970" {
  echo >"$TMP/f"
  touch -d "1960-02-29 00:00:00 UTC" "$TMP/f"
  run "$BIN/stat" -c '%y %Y' "$TMP/f"
  assert_output "1960-02-29 00:00:00.000000000 +0000 -310521600"
}

@test "stat — -L follows links" {
  echo >"$TMP/f"
  ln -s "$TMP/f" "$TMP/l"
  run "$BIN/stat" -c '%F %N' "$TMP/l"
  assert_output "symbolic link '$TMP/l' -> '$TMP/f'"
  run "$BIN/stat" -L -c %F "$TMP/l"
  assert_output "regular file"
}

@test "stat — device numbers" {
  run "$BIN/stat" -c '%t %T %F' /dev/null
  assert_output "1 3 character special file"
}

@test "stat — reports missing files and goes on" {
  echo >"$TMP/f"
  run "$BIN/stat" -c %n "$TMP/nofile" "$TMP/f"
  assert_failure 1
  assert_line --partial "nofile: No such file or directory"
  assert_line "$TMP/f"
}
