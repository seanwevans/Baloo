#!/usr/bin/env bats
load common

@test "wc — reports what it cannot read" {
  echo a b >"$TMP/f"
  run "$BIN/wc" "$TMP/nofile" "$TMP/f"
  assert_failure 1
  assert_line --partial "nofile: No such file or directory"
  run "$BIN/wc" "$TMP"
  assert_failure 1
  assert_output --partial "Is a directory"
  run "$BIN/wc" -q "$TMP/f"
  assert_failure 1
}

@test "wc — counts any number of files" {
  local i a=()
  echo a b >"$TMP/f"
  for i in $(seq 700); do a+=("$TMP/f"); done
  run bash -c '"$0" "$@" | tail -n 1 | tr -s " "' "$BIN/wc" "${a[@]}"
  assert_output " 700 1400 2800 total"
}

@test "wc — byte counts respect inherited offsets and consume stdin" {
  truncate -s 1048576 "$TMP/f"
  run bash -c 'head -c 17 >/dev/null; "$1" -c; "$1" -c' _ "$BIN/wc" <"$TMP/f"
  assert_success
  assert_output $'1048559\n0'
  run bash -c 'head -c 131073 /dev/zero | "$1" -c' _ "$BIN/wc"
  assert_success
  assert_output 131073
  run "$BIN/wc" -c "$TMP"
  assert_failure 1
}
