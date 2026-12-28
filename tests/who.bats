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
  TZ=UTC run "$BIN/who" "$TMP/utmp"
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

@test "who — other kinds of records" {
  python3 - "$TMP/utmp" <<'PY'
import struct, sys
def record(kind, user, line, when, pid=0, ident=b"", end=(0, 0)):
    r = bytearray(384)
    struct.pack_into("<h", r, 0, kind)
    struct.pack_into("<i", r, 4, pid)
    r[8:8 + len(line)] = line
    r[40:40 + len(ident)] = ident
    r[44:44 + len(user)] = user
    struct.pack_into("<hh", r, 332, *end)
    struct.pack_into("<I", r, 340, when)
    return bytes(r)
open(sys.argv[1], "wb").write(
    record(2, b"reboot", b"~", 1000)
    + record(1, b"runlevel", b"~", 2000, ord("N") << 8 | ord("5"))
    + record(3, b"date", b"|", 2500)
    + record(6, b"LOGIN", b"tty1", 4000, 88, b"1")
    + record(7, b"bob", b"none-0", 5000, 99)
    + record(8, b"", b"pts/3", 5000, 66, b"ts/3", (15, 1)))
PY
  TZ=UTC run "$BIN/who" -aH "$TMP/utmp"
  assert_success
  assert_output "$(printf '%s\n' \
    'NAME       LINE         TIME             IDLE          PID COMMENT  EXIT' \
    '           system boot  1970-01-01 00:16' \
    '           run-level 5  1970-01-01 00:33                   last=S' \
    '           clock change 1970-01-01 00:41' \
    'LOGIN      tty1         1970-01-01 01:06                88 id=1' \
    'bob      ? none-0       1970-01-01 01:23   ?            99' \
    '           pts/3        1970-01-01 01:23                66 id=ts/3  term=15 exit=1')"
  TZ=XYZ-2 run "$BIN/who" -b "$TMP/utmp"
  assert_output "         system boot  1970-01-01 02:16"
}
