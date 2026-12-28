#!/usr/bin/env bats
load common

@test "truncate — an invalid size leaves the file alone" {
  local s
  for s in x 5x -s "" %0 /0 99999999999E; do
    echo precious >"$TMP/f"
    run "$BIN/truncate" -s "$s" "$TMP/f"
    assert_failure 1
    assert_equal "$(cat "$TMP/f")" precious
  done
}

@test "truncate — sizes, several files and references" {
  "$BIN/truncate" -s 1K "$TMP/a" "$TMP/b"
  assert_equal "$(stat -c %s "$TMP/a" "$TMP/b")" $'1024\n1024'
  "$BIN/truncate" -s 2KB "$TMP/a"
  assert_equal "$(stat -c %s "$TMP/a")" 2000
  "$BIN/truncate" -r "$TMP/a" -s +5 "$TMP/b"
  assert_equal "$(stat -c %s "$TMP/b")" 2005
  "$BIN/truncate" -s %100 "$TMP/b"
  assert_equal "$(stat -c %s "$TMP/b")" 2100
}

@test "truncate — -c does not create files" {
  run "$BIN/truncate" -c -s 5 "$TMP/new"
  assert_success
  [ ! -e "$TMP/new" ]
}
