#!/usr/bin/env bats
load common

@test "pr — large files" {
  seq 400000 >"$TMP/f"
  assert_equal "$("$BIN/pr" -t "$TMP/f" | cksum)" "$(cksum <"$TMP/f")"
}

@test "pr — goes on after a missing file" {
  echo text >"$TMP/f"
  run "$BIN/pr" -t "$TMP/nofile" "$TMP/f"
  assert_failure 1
  assert_output --partial "nofile: No such file or directory"
  assert_line text
}

@test "pr — reports a write error" {
  echo text >"$TMP/f"
  run bash -c "'$BIN/pr' '$TMP/f' >/dev/full"
  assert_failure 1
}
