#!/usr/bin/env bats
load common

@test "tput — survives long names" {
  local long
  long="$(head -c 9000 /dev/zero | tr '\0' x)"
  run env TERM="$long" "$BIN/tput" cols
  assert_failure 3
  run env TERMINFO="$long" TERM=no-such-terminal "$BIN/tput" cols
  assert_failure 3
}

@test "tput — survives a damaged entry" {
  mkdir -p "$TMP/e"
  printf '\032\001\377\377\377\377\005\000' >"$TMP/e/evil"
  run env TERMINFO="$TMP" TERM=evil "$BIN/tput" cols
  assert_failure 3
}

@test "tput — -T chooses the terminal" {
  mkdir -p "$TMP/t"
  printf '\032\001\002\000\000\000\001\000\000\000\000\000t\000\173\000' >"$TMP/t/t"
  run env -u TERM COLUMNS=50 TERMINFO="$TMP" "$BIN/tput" -T t cols
  assert_success
  assert_output 123
  run env -u TERM TERMINFO="$TMP" "$BIN/tput" -Tt cols
  assert_output 123
}
