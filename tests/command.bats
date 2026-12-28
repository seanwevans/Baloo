#!/usr/bin/env bats
load common

@test "command — exits 127 for a missing command" {
  run -127 "$BIN/command" nosuchcommand
  assert_output --partial "nosuchcommand: No such file or directory"
}

@test "command — exits 126 for one that cannot be run" {
  echo x >"$TMP/f"
  run "$BIN/command" "$TMP/f"
  assert_failure 126
}

@test "command — accepts --" {
  run "$BIN/command" -- echo hi
  assert_success
  assert_output "hi"
}

@test "command — -v prints where a utility is" {
  mkdir "$TMP/a" "$TMP/b"
  printf '#!/bin/sh\necho found\n' >"$TMP/b/tool"
  : >"$TMP/a/tool"                      # cannot be run
  chmod +x "$TMP/b/tool"
  PATH="$TMP/a:$TMP/b" run "$BIN/command" -v tool
  assert_success
  assert_output "$TMP/b/tool"
  cd "$TMP"
  run "$BIN/command" -v b/tool
  assert_output "$TMP/b/tool"
  run "$BIN/command" -v no-such-tool
  assert_failure 1
  assert_output ""
}

@test "command — -V describes" {
  run "$BIN/command" -V if exit no-such-tool
  assert_failure 1
  assert_line "if is a shell keyword"
  assert_line "exit is a special shell builtin"
  assert_line "command: no-such-tool: not found"
}

@test "command — -p uses a standard path" {
  PATH=/nonexistent run "$BIN/command" -p sh -c 'echo "$PATH"'
  assert_success
  assert_output /nonexistent
}
