#!/usr/bin/env bats
load common

FMT="${BATS_TEST_DIRNAME}/../scripts/asmfmt.py"

@test "asmfmt — a colon in a string, constant or comment does not make a label" {
  printf '%s\n' 'msg db "x: y"' "cmp al, ':'" 'ret ;note: this' >"$TMP/a.asm"
  run python3 "$FMT" "$TMP/a.asm"
  assert_success
  run cat "$TMP/a.asm"
  assert_line --index 0 '    msg db "x: y"'
  assert_line --index 1 "    cmp al, ':'"
  assert_line --index 2 '    ret                                 ;note: this'
}

@test "asmfmt — labels stay at the left margin" {
  printf '%s\n' 'main:' '.local:' '%%macro_label:' >"$TMP/a.asm"
  cp "$TMP/a.asm" "$TMP/b.asm"
  run python3 "$FMT" "$TMP/a.asm"
  assert_success
  run cmp "$TMP/a.asm" "$TMP/b.asm"
  assert_success
}
