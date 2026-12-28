#!/usr/bin/env bats
load common

@test "lp — sends the files it was given, not itself" {
  [ ! -e /dev/lp0 ] && [ ! -e /dev/usb/lp0 ] || skip "there is a real printer here"
  echo one >"$TMP/1"
  echo two >"$TMP/2"
  run bash -c "'$BIN/lp' '$TMP/1' '$TMP/2' 2>/dev/null"
  assert_output $'one\ntwo'
}

@test "lp — a missing file is named" {
  [ ! -e /dev/lp0 ] && [ ! -e /dev/usb/lp0 ] || skip "there is a real printer here"
  run "$BIN/lp" "$TMP/nofile"
  assert_failure 1
  assert_output --partial "nofile: No such file or directory"
}
