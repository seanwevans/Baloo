#!/usr/bin/env bats
load common

@test "printf — converts floating point numbers" {
  run "$BIN/printf" "%.10f|%e|%g|%G|%.3g|%+.0f\n" 12345678901 1234.5 0.00001 1e10 9999 2.5
  assert_output "12345678901.0000000000|1.234500e+03|1e-05|1E+10|1e+04|+2"
  run "$BIN/printf" "%f %08.2f %-8.1e|\n" inf -3.14159 12
  assert_output "inf -0003.14 1.2e+01 |"
}

@test "printf — converts integers" {
  run "$BIN/printf" "%5.3d|%+05d|%#x|%#o|%.0d|%u|%d\n" 7 42 255 8 0 -1 "'A"
  assert_output "  007|+0042|0xff|010||18446744073709551615|65"
}

@test "printf — takes the width and precision from arguments" {
  run "$BIN/printf" "%*d|%-*d|%.*s|%*s|\n" 5 42 5 42 2 abc -4 x
  assert_output "   42|42   |ab|x   |"
}

@test "printf — prints long strings whole" {
  assert_equal "$("$BIN/printf" %s "$(head -c 5000 /dev/zero | tr '\0' x)" | wc -c)" 5000
}

@test "printf — reports invalid numbers" {
  run "$BIN/printf" "%d\n" 12abc
  assert_failure 1
  assert_line 12
  assert_line --partial "12abc: value not completely converted"
  run "$BIN/printf" "%d\n" 9999999999999999999
  assert_failure 1
  assert_line 9223372036854775807
}

@test "printf — %b stops at \\c" {
  assert_equal "$("$BIN/printf" "%b|" 'a\cb' x)" a
}
