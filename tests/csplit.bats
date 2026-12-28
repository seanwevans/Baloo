#!/usr/bin/env bats
load common

split() {
  cd "$TMP"
  run "$BIN/csplit" "$@"
}

@test "csplit — splits before a line" {
  seq 5 >"$TMP/f"
  split f 3
  assert_success
  assert_output $'4\n6'
  assert_equal "$(cat "$TMP/xx00")" $'1\n2'
  assert_equal "$(cat "$TMP/xx01")" $'3\n4\n5'
}

@test "csplit — expressions, offsets and repetitions" {
  seq 20 >"$TMP/f"
  split -s -f p -n 3 f '/^[[:digit:]]\{2\}$/-1' '%5%' '/7/' '{*}'
  assert_success
  assert_output ""
  assert_equal "$(cd "$TMP" && echo p*)" "p000 p001 p002"
  assert_equal "$(tail -n 1 "$TMP/p000")" 8
  assert_equal "$(head -n 1 "$TMP/p001")" 15
  assert_equal "$(head -n 1 "$TMP/p002")" 17
}

@test "csplit — removes the files after an error" {
  seq 5 >"$TMP/f"
  split f 2 9
  assert_failure 1
  assert_output --partial "9: line number out of range"
  [ ! -e "$TMP/xx00" ]
  split -k f 2 9
  assert_failure 1
  assert_equal "$(cat "$TMP/xx00")" 1
}

@test "csplit — rejects invalid patterns" {
  seq 5 >"$TMP/f"
  local p
  for p in 0 x /a '/[/' '/\(a/'; do
    split f "$p"
    assert_failure 1
  done
}

@test "csplit — reports a file that cannot be written" {
  seq 5 >"$TMP/f"
  split -f nodir/x f 2
  assert_failure 1
  assert_output --partial "nodir/x00: No such file or directory"
}

@test "csplit — groups and back references" {
  printf '%s\n' one two 'aa bb' 'ab ab' three >"$TMP/f"
  split f '/^\(.*\) \1$/'
  assert_success
  assert_equal "$(cat "$TMP/xx01")" $'ab ab\nthree'
  split f '/^\(one\|two\)$/1' '/\(b\)\{2\}/'
  assert_success
  assert_equal "$(cat "$TMP/xx01")" $'two'
}
