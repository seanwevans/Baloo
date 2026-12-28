#!/usr/bin/env bats
load common

export TZ=UTC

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

@test "stat — times are local" {
  touch -d "2020-07-01 12:00:00 UTC" "$TMP/f"
  TZ=EST5EDT,M3.2.0,M11.1.0 run "$BIN/stat" -c '%y' "$TMP/f"
  assert_output "2020-07-01 08:00:00.000000000 -0400"
}

@test "stat — -f describes the file system" {
  run "$BIN/stat" -f -c '%n %T %t' /proc
  assert_output "/proc proc 9fa0"
  run "$BIN/stat" -f /proc
  assert_success
  assert_line '  File: "/proc"'
  assert_line --regexp '^Block size: [0-9]+ +Fundamental block size: [0-9]+$'
}

@test "stat — --printf, -t, %m and standard input" {
  run "$BIN/stat" --printf 'a\tb\x41\101\\%%\n%m\n' /proc/version
  assert_output $'a\tbAA\\%\n/proc'
  printf 12345 >"$TMP/f"
  run "$BIN/stat" -t "$TMP/f"
  assert_output --regexp "^$TMP/f 5 [0-9 a-f]+$"
  run bash -c "'$BIN/stat' -c %s - <'$TMP/f'"
  assert_output 5
}
