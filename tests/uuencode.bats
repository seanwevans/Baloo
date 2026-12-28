#!/usr/bin/env bats
load common

@test "uuencode, uudecode — large files" {
  cd "$TMP"
  head -c 3000000 /dev/urandom >f
  "$BIN/uuencode" f g >u
  "$BIN/uuencode" -m f h >m
  run "$BIN/uudecode" u m
  "$BIN/uudecode" u
  "$BIN/uudecode" m
  cmp f g
  cmp f h
}

@test "uudecode — python reads what uuencode writes" {
  cd "$TMP"
  seq 1000 >f
  "$BIN/uuencode" f x | sed '1d;$d' >u
  python3 -c '
import binascii, sys
print(b"".join(binascii.a2b_uu(l) for l in open("u", "rb")) == open("f", "rb").read())' >o
  assert_equal "$(cat o)" True
}

@test "uuencode, uudecode — report errors" {
  cd "$TMP"
  run bash -c "seq 9 | '$BIN/uuencode' x >/dev/full"
  assert_failure 1
  run "$BIN/uudecode" -o
  assert_failure 1
}
