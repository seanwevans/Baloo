#!/usr/bin/env bats
load common

@test "df — shows the file system of a file" {
  run "$BIN/df" -k "$TMP"
  assert_success
  assert_line --index 0 --regexp '^Filesystem +1024-blocks +Used +Available +Capacity +Mounted on$'
  assert_line --index 1 --regexp '^.+ +[0-9]+ +[0-9]+ +[0-9]+ +([0-9]+%|-) /'
  assert_equal "${#lines[@]}" 2
}

@test "df — the size is that of statfs" {
  read -r blocks size <<<"$(stat -f -c '%b %S' "$TMP")"
  run "$BIN/df" -k "$TMP"
  read -r _ total _ <<<"${lines[1]}"
  assert_equal "$total" "$((blocks * size / 1024))"
  run "$BIN/df" -P "$TMP"
  read -r _ total _ <<<"${lines[1]}"
  assert_equal "$total" "$((blocks * size / 512))"
}

@test "df — lists all file systems" {
  run "$BIN/df" -a
  assert_success
  assert_line --regexp ' /proc$'
}

@test "df — reports missing files" {
  run "$BIN/df" "$TMP/nofile"
  assert_failure 1
  assert_output --partial "nofile: No such file or directory"
}
