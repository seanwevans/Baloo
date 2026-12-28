#!/usr/bin/env bats
load common

@test "nl — counts in steps" {
  run "$BIN/nl" -v5 -i2 -w3 -s: <<<$'a\nb\n\nc'
  assert_output $'  5:a\n  7:b\n    \n  9:c'
}

@test "nl — numbers sections" {
  printf '%s\n' '\:\:\:' head '\:\:' one two '\:' foot >"$TMP/f"
  run "$BIN/nl" -w1 -s: -h a "$TMP/f"
  assert_output $'\n1:head\n\n1:one\n2:two\n\n  foot'
  run "$BIN/nl" -p -w1 -s: -h a "$TMP/f"
  assert_output $'\n1:head\n\n2:one\n3:two\n\n  foot'
}

@test "nl — matches expressions" {
  run "$BIN/nl" -w1 -s: -b 'p^b[0-9]*$' <<<$'b12\nab1\nbx\nb'
  assert_output $'1:b12\n  ab1\n  bx\n2:b'
}

@test "nl — reports errors" {
  run "$BIN/nl" "$TMP/nofile"
  assert_failure 1
  assert_output --partial "nofile: No such file or directory"
  run "$BIN/nl" -w x /dev/null
  assert_failure 1
  run "$BIN/nl" -b q /dev/null
  assert_failure 1
}

@test "nl — groups and back references" {
  run "$BIN/nl" -w1 -s: -b 'p^\(.\)\(.\)\2\1$' <<<$'abba\nabab\nxxxx'
  assert_output $'1:abba\n  abab\n2:xxxx'
  run "$BIN/nl" -w1 -s: -b 'p^\(ab\|c\)\{2\}$' <<<$'abc\nab\ncab'
  assert_output $'1:abc\n  ab\n2:cab'
  run "$BIN/nl" -b 'p\(a' </dev/null
  assert_failure 1
}
