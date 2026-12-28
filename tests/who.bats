#!/usr/bin/env bats
load common

utmp() { # FILE
  python3 - "$1" <<'PY'
import struct, sys
def record(kind, user, line, when, host=b""):
    r = bytearray(384)
    struct.pack_into("<h", r, 0, kind)
    r[8:8 + len(line)] = line
    r[44:44 + len(user)] = user
    r[76:76 + len(host)] = host
    struct.pack_into("<I", r, 340, when)
    return bytes(r)
open(sys.argv[1], "wb").write(
    record(2, b"reboot", b"~", 1)
    + record(7, b"alice", b"pts/0", 1234567890)
    + record(8, b"", b"pts/3", 5)
    + record(7, b"bob", b"tty1", 1709164800, b"\x1b[2Jhost"))
PY
}

@test "who — shows only users, with readable times" {
  utmp "$TMP/utmp"
  run "$BIN/who" "$TMP/utmp"
  assert_success
  assert_output "$(printf '%s\n' \
    "alice    pts/0        2009-02-13 23:31" \
    "bob      tty1         2024-02-29 00:00 (?[2Jhost)")"
}

@test "who — -q counts" {
  utmp "$TMP/utmp"
  run "$BIN/who" -q "$TMP/utmp"
  assert_output $'alice bob\n# users=2'
}

@test "who — reports a missing file" {
  run "$BIN/who" "$TMP/nofile"
  assert_failure 1
  assert_output --partial "nofile: No such file or directory"
}

@test "pinky — prints headings" {
  run "$BIN/pinky" no-such-user
  assert_success
  assert_output --regexp '^Login +Name +TTY +When +Where$'
  run "$BIN/pinky" -f no-such-user
  assert_success
  assert_output ""
}
