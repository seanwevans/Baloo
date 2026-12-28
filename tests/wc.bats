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
