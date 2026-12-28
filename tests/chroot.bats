#!/usr/bin/env bats
load common

@test "chroot — tells its own failure from the command's" {
  [ "$(id -u)" = 0 ] || skip "needs root"
  run "$BIN/chroot" "$TMP/nodir" true
  assert_failure 125
  run -127 "$BIN/chroot" / nosuchcommand
  run "$BIN/chroot" / /bin/sh -c 'exit 3'
  assert_failure 3
}

@test "chroot — a missing operand exits 125" {
  run "$BIN/chroot"
  assert_failure 125
}
