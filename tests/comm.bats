#!/usr/bin/env bats
load common

@test "comm — options can be combined" {
  printf 'a\nb\nc\n' >"$TMP/1"
  printf 'b\nc\nd\n' >"$TMP/2"
  run "$BIN/comm" -12 "$TMP/1" "$TMP/2"
  assert_output $'b\nc'
  run "$BIN/comm" -3 "$TMP/1" "$TMP/2"
  assert_output $'a\n\td'
  run "$BIN/comm" -2 -3 "$TMP/1" - <"$TMP/2"
  assert_output "a"
}

@test "comm — handles long lines" {
  head -c 9000 /dev/zero | tr '\0' a >"$TMP/1"
  { cat "$TMP/1"; echo; echo b; } >"$TMP/2"
  run bash -c "'$BIN/comm' -13 '$TMP/1' '$TMP/2'"
  assert_output "b"
}

@test "comm — reports missing files and unsorted input" {
  printf 'b\na\n' >"$TMP/1"
  printf 'b\nc\n' >"$TMP/2"
  run "$BIN/comm" "$TMP/1" "$TMP/2"
  assert_failure 1
  assert_output --partial "not in sorted order"
  run "$BIN/comm" "$TMP/1" "$TMP/nofile"
  assert_failure 1
}

@test "comm — compare long records across refills with either delimiter" {
  python3 - "$BIN/comm" "$TMP" <<'PY'
import subprocess, sys
from pathlib import Path
a, b = (Path(sys.argv[2])/name for name in ('a','b'))
for delim, flags in [(b'\n', []), (b'\0', ['-z'])]:
    shared = [b'', b'a'*131075, b'c'*70000]
    a.write_bytes(delim.join([*shared,b'e']))
    b.write_bytes(delim.join([*shared,b'd',b'f'])+delim)
    for options in [[], ['-3'], ['-12']]:
        args = [*flags,*options,a,b]
        expected = subprocess.check_output(['/usr/bin/comm',*args])
        assert subprocess.check_output([sys.argv[1],*args],timeout=5) == expected
PY
}

@test "comm — a read error fails even after opening the operand" {
  run "$BIN/comm" "$TMP" /dev/null
  assert_failure 1
  assert_output --partial "Is a directory"
}
