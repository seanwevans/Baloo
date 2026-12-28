#!/usr/bin/env bats
load common

@test "grep — long lines" {
  { printf '%03000000d' 0; echo needle; } >"$TMP/f"
  run "$BIN/grep" -c 'needle' "$TMP/f"
  assert_output 1
  run "$BIN/grep" -o 'nee.*$' "$TMP/f"
  assert_output needle
  run "$BIN/grep" -c '0.*n[a-z]*e$' "$TMP/f"
  assert_output 1
}

@test "grep — patterns that can match in many ways" {
  run timeout 10 "$BIN/grep" -E '^(a*)*(a|aa)+$' <<<"$(printf 'a%.0s' {1..5000})b"
  assert_failure 1
  run "$BIN/grep" -E '^(a*)*(a|aa)+$' <<<"aaaa"
  assert_success
}

@test "grep — special characters in basic expressions" {
  run "$BIN/grep" '^.b' <<<$'ab\nba'
  assert_output ab
  run "$BIN/grep" 'xa\?_\+b' <<<$'x__b\nxa?_+b'
  assert_output x__b
  run "$BIN/grep" 'x\|y' <<<$'ay\nz'
  assert_output ay
}

@test "grep — several patterns, -o, -w and -i" {
  run "$BIN/grep" -o -e c -e 'ab*' <<<abbcab
  assert_output $'abb\nc\nab'
  run "$BIN/grep" -ow 'a.*b' <<<'a b bc'
  assert_output 'a b'
  run "$BIN/grep" -i '^[[:upper:]]$' <<<$'a\n1'
  assert_output a
  run "$BIN/grep" -o '^a' <<<aaa
  assert_output a
}

@test "grep — much context and many patterns" {
  seq 1000 >"$TMP/f"
  assert_equal "$("$BIN/grep" -B500 '^1000$' "$TMP/f" | wc -l)" 501
  seq 1000 | sed 's/$/[xy]*$/' >"$TMP/p"
  run "$BIN/grep" -c -f "$TMP/p" "$TMP/f"
  assert_output 1000
}

@test "grep — reports a write error" {
  run bash -c "echo a | '$BIN/grep' a >/dev/full"
  assert_failure 2
}
