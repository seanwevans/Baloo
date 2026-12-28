#!/usr/bin/env bats
load common

# same OPTION...: compare with the reference for a file with all kinds of lines
same() {
  assert_equal "$("$BIN/sort" "$@" "$TMP/f" | od -c)" "$(LC_ALL=C sort "$@" "$TMP/f" | od -c)"
}

@test "sort — orders like coreutils" {
  printf '%s\n' "b 10" "a 9.5" "a 9.25" "B -3" "" "Feb 2K" "jan 1M" "JAN 900" \
    "f-1.10.tar.gz 1" "f-1.9.tar.gz 99999999999999999999" "f-1.9 99999999999999999998" \
    "a-c 1e3" "ab 0x1f" "  x 007" "~ nan" "f-1.9~ inf" >"$TMP/f"
  same
  same -r
  same -f
  same -d
  same -i
  same -M
  same -V
  same -k2n
  same -k2g
  same -k2h
  same -k2,2nr -k1,1
  same -k1.2,1.3
  same -u -k1,1f
  same -b -k2.2
  same -s -k1.1,1.1
}

@test "sort — keeps NUL bytes" {
  printf 'b\0z\na\0y\na\nlast' >"$TMP/f"
  same
  printf 'b\0a\nc\0' >"$TMP/f"
  same -z
}

@test "sort — ends the last line of each file" {
  printf 'b\na' >"$TMP/f"
  printf c >"$TMP/g"
  run "$BIN/sort" "$TMP/f" "$TMP/g"
  assert_output "$(printf 'a\nb\nc')"
}

@test "sort — fails when a file cannot be read" {
  run "$BIN/sort" "$TMP/nofile"
  assert_failure 2
  assert_output --partial "nofile: No such file or directory"
  run "$BIN/sort" -o "$TMP/nodir/f" /dev/null
  assert_failure 2
}

@test "sort — -c finds disorder" {
  printf '1\n10\n9\n' >"$TMP/f"
  run "$BIN/sort" -c "$TMP/f"
  assert_success
  run "$BIN/sort" -c -n "$TMP/f"
  assert_failure 1
  assert_output --partial "line 3"
}
