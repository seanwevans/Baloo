#!/usr/bin/env bats
load common

@test "PATH lookup — a name too long for any path is not found, not a crash" {
  local name
  name=$(printf 'a%.0s' {1..100000})
  local rc=0
  "$BIN/env" "$name" 2>/dev/null || rc=$?
  assert_equal "$rc" 127
}

@test "PATH lookup — finds a command past an overlong PATH entry" {
  local entry
  entry=/$(printf 'a%.0s' {1..100000})
  run "$BIN/env" "PATH=$entry:/usr/bin:/bin" true
  assert_success
}

@test "PATH lookup — an empty PATH entry is the current directory" {
  printf '#!/bin/sh\necho here\n' >"$TMP/prog"
  chmod +x "$TMP/prog"
  cd "$TMP"
  run "$BIN/env" "PATH=:/nonexistent" prog
  assert_success
  assert_output "here"
}
