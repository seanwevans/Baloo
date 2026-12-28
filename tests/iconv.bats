#!/usr/bin/env bats
load common

conv() { # FROM TO BYTES -> the bytes in hexadecimal
  # shellcheck disable=SC2059
  printf "$3" | "$BIN/iconv" -f "$1" -t "$2" | od -An -v -tx1 | tr -d ' \n'
}

@test "iconv — encodings of one byte" {
  assert_equal "$(conv UTF-8 ISO-8859-1 'caf\303\251')" 636166e9
  assert_equal "$(conv UTF-8 CP1252 '\342\202\254')" 80
  assert_equal "$(conv KOI8-R UTF-8 '\315\311\322')" d0bcd0b8d180
  assert_equal "$(conv UTF-8 IBM037 'Hi 1')" c88940f1
  assert_equal "$(conv CP437 UTF-8 '\263\341')" e29482c39f
  assert_equal "$(conv CP1258 UTF-8 'a\314')" c3a0
}

@test "iconv — Asian encodings" {
  assert_equal "$(conv UTF-8 SHIFT_JIS '\346\274\242\345\255\227')" 8abf8e9a
  assert_equal "$(conv UTF-8 EUC-JP '\346\274\242\345\255\227')" b4c1bbfa
  assert_equal "$(conv UTF-8 ISO-2022-JP 'a\346\274\242b')" 611b244234411b284262
  assert_equal "$(conv EUC-KR UTF-8 '\307\321')" ed959c
  assert_equal "$(conv BIG5 UTF-8 '\272~')" e6bca2
  assert_equal "$(conv GBK UTF-8 '\235h')" e6bca2
  assert_equal "$(conv UTF-8 GB18030 '\303\251\360\237\230\200')" a8a69439fc36
}

@test "iconv — the forms of Unicode" {
  assert_equal "$(conv UTF-8 UTF-16 'a\360\237\230\200')" fffe61003dd800de
  assert_equal "$(conv UTF-8 UTF-16BE 'a\360\237\230\200')" 0061d83dde00
  assert_equal "$(conv UTF-8 UTF-32 'a')" fffe000061000000
  assert_equal "$(conv UTF-16 UTF-8 '\376\377\0a')" 61
  assert_equal "$(conv UTF-8 UTF-7 'a+\303\251b')" "$(printf 'a+-+AOk-b' | od -An -tx1 | tr -d ' \n')"
  assert_equal "$(conv UTF-7 UTF-8 'a+-+AOk-b')" 612bc3a962
}

@test "iconv — input that is not valid" {
  run bash -c "printf 'ab\351c' | '$BIN/iconv' -f UTF-8 -t LATIN1"
  assert_failure 1
  assert_output "abiconv: cannot convert the input at position 2"
  run bash -c "printf 'ab\351c' | '$BIN/iconv' -c -f UTF-8 -t LATIN1"
  assert_success
  assert_output abc
  run bash -c "printf 'ab\303' | '$BIN/iconv' -f UTF-8 -t LATIN1"
  assert_failure 1
  assert_line --partial "ends inside a character"
}

@test "iconv — TRANSLIT and IGNORE" {
  printf 'x\303\251\342\202\254\342\200\234y\n' >"$TMP/f"
  run "$BIN/iconv" -f UTF-8 -t ASCII//TRANSLIT "$TMP/f"
  assert_success
  assert_output 'xeEUR"y'
  run "$BIN/iconv" -f UTF-8 -t ASCII//IGNORE "$TMP/f"
  assert_failure 1
  assert_line xy
}

@test "iconv — -o, names, and the list" {
  printf 'text\n' >"$TMP/f"
  run "$BIN/iconv" --from-code=latin1 --to-code=utf8 --output="$TMP/f" "$TMP/f"
  assert_success
  assert_equal "$(cat "$TMP/f")" text
  run "$BIN/iconv" -f NOSUCH "$TMP/f"
  assert_failure 1
  assert_output "iconv: conversion from 'NOSUCH' is not supported"
  run "$BIN/iconv" -l
  assert_line "KOI8-R//"
}
