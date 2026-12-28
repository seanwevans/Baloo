#!/usr/bin/env bats
load common

unset LANG LC_ALL LC_TIME LC_CTYPE LC_NUMERIC LOCPATH

# a locale with only LC_NUMERIC: u32 magic, count, offsets, then the values
make_numeric() { # DIRECTORY
  mkdir -p "$1"
  printf '\024\021\003\040\006\0\0\0' >"$1/LC_NUMERIC"
  printf '\040\0\0\0\042\0\0\0\044\0\0\0\050\0\0\0\054\0\0\0\060\0\0\0' >>"$1/LC_NUMERIC"
  printf ',\0.\0\003\002\0\0,\0\0\0.\0\0\0UTF-8\0' >>"$1/LC_NUMERIC"
}

@test "locale — values of the C locale" {
  run "$BIN/locale" day charmap frac_digits
  assert_success
  assert_output "Sunday;Monday;Tuesday;Wednesday;Thursday;Friday;Saturday
ANSI_X3.4-1968
-1"
  run "$BIN/locale" -k LC_MESSAGES
  assert_output 'yesexpr="^[yY]"
noexpr="^[nN]"
yesstr=""
nostr=""
messages-codeset="ANSI_X3.4-1968"'
  run "$BIN/locale" -ck am_pm
  assert_output 'LC_TIME
am_pm="AM;PM"'
}

@test "locale — a compiled locale" {
  make_numeric "$TMP/xx_YY.utf8"
  LOCPATH="$TMP" LC_NUMERIC=xx_YY.UTF-8 run "$BIN/locale" -k LC_NUMERIC
  assert_success
  assert_output 'decimal_point=","
thousands_sep="."
grouping=3;2
numeric-decimal-point-wc=44
numeric-thousands-sep-wc=46
numeric-codeset="UTF-8"'
  LOCPATH="$TMP" LC_NUMERIC=xx_YY.UTF-8 run "$BIN/locale" decimal_point grouping
  assert_output ",
3;2"
}

@test "locale — settings, and one that is not there" {
  LANG=C LC_TIME=POSIX run "$BIN/locale"
  assert_line "LANG=C"
  assert_line "LC_TIME=POSIX"
  assert_line 'LC_CTYPE="C"'
  LOCPATH="$TMP" LC_ALL=nosuch run "$BIN/locale" decimal_point
  assert_success
  assert_line "locale: Cannot set LC_ALL to default locale: No such file or directory"
  assert_line .
}

@test "locale — lists, and a name that is unknown" {
  run "$BIN/locale" -a
  assert_success
  assert_line C
  assert_line POSIX
  run "$BIN/locale" -m
  assert_success
  run "$BIN/locale" nosuch
  assert_failure 1
  assert_output 'locale: unknown name "nosuch"'
}
