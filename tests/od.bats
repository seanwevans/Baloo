#!/usr/bin/env bats
load common

@test "od — matches coreutils" {
  local o
  head -c 1003 /bin/sh >"$TMP/f"
  head -c 100 /dev/zero >>"$TMP/f"
  printf 'text\n\t\0\377' >>"$TMP/f"
  for o in "" -v -c -a -b -d -o -x -s -i -l "-A x -t x1z" "-An -tx1" "-t d1 -t x8" "-tu4" \
      "-tcx2" "-j 5 -N 20 -c" "-j 0x10" "-w8" "-A d -w20 -tx1z" "-N 0"; do
    # shellcheck disable=SC2086
    assert_equal "$("$BIN/od" $o "$TMP/f")" "$(od $o "$TMP/f")"
  done
}

@test "od — joins its files and reports missing ones" {
  printf abc >"$TMP/1"
  printf def >"$TMP/2"
  run "$BIN/od" -An -c "$TMP/1" "$TMP/2"
  assert_output "   a   b   c   d   e   f"
  run "$BIN/od" "$TMP/1" "$TMP/nofile"
  assert_failure 1
}

@test "od — -N does not read past the count" {
  run bash -c "echo abcdef | ('$BIN/od' -N 3 -An -c; cat)"
  assert_line "def"
}

@test "od — floating point" {
  printf '\0\0\0\0\0\0\200\77\315\314\314\275\377\377\177\177\1\0\0\0\0\0\200\177' >"$TMP/f"
  run "$BIN/od" -An -w12 -tfF "$TMP/f"
  assert_output "               0               1            -0.1
   3.4028235e+38           1e-45             inf"
  printf '\232\231\231\231\231\231\271\77\0\0\0\0\0\0\360\377' >"$TMP/f"
  run "$BIN/od" -tf "$TMP/f"
  assert_output "0000000                      0.1                     -inf
0000020"
  printf '\315\314\314\314\314\314\314\314\373\77\0\0\0\0\0\0\1\0\0\0\0\0\0\0\0\200\0\0\0\0\0\0' >"$TMP/f"
  run "$BIN/od" -An -tfL "$TMP/f"
  assert_output "                           0.1
                      -4e-4951"
}

@test "od — bytes in the other order" {
  printf '\77\200\0\0\1\2\3\4' >"$TMP/f"
  run "$BIN/od" -An --endian=big -tfF -tx2 -tx1 "$TMP/f"
  assert_output "               1   2.3879393e-38
    3f80    0000    0102    0304
  3f  80  00  00  01  02  03  04"
}

@test "od — strings" {
  printf 'ab\0abcd\0\1xyz\0long enough\nno end' >"$TMP/f"
  run "$BIN/od" -S 3 "$TMP/f"
  assert_output "0000003 abcd
0000011 xyz"
  run "$BIN/od" --strings=4 -A n "$TMP/f"
  assert_output abcd
  run "$BIN/od" -S 3 -c "$TMP/f"
  assert_failure
}

@test "od — an offset without -j" {
  printf '0123456789abcdefghij' >"$TMP/f"
  run "$BIN/od" -c "$TMP/f" 20
  assert_output "0000020   g   h   i   j
0000024"
  run "$BIN/od" -c "$TMP/f" +0x12
  assert_line --index 0 "0000022   i   j"
  run bash -c "'$BIN/od' -c +16. <'$TMP/f'"
  assert_line --index 0 "0000020   g   h   i   j"
}

@test "od — long names, and a width that does not fit" {
  printf 'abcdefgh' >"$TMP/f"
  run "$BIN/od" --address-radix=n --format=x4 --width=4 --skip-bytes=2 --read-bytes 4 "$TMP/f"
  assert_output " 66656463"
  run "$BIN/od" -An -w5 -tx2 "$TMP/f"
  assert_success
  assert_line "od: warning: invalid width 5; using 2 instead"
  assert_line " 6261"
}
