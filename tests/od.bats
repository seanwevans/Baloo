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
