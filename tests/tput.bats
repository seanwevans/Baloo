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

# make_entry: a terminal "made", with some capabilities and two extensions
make_entry() {
  command -v python3 >/dev/null 2>&1 || skip "python3 needed to make an entry"
  mkdir -p "$TMP/m"
  python3 -c '
import struct, sys
flags = bytes([0, 1])
numbers = [70, -1, 20] + [-1] * 10 + [8]
strings = {5: b"\x1b[H\x1b[J$<50>", 10: b"\x1b[%i%p1%d;%p2%dH", 45: b"!$<5/>?", 27: b"\x1b[1m",
           359: b"\x1b[%?%p1%{8}%<%t3%p1%d%e%p1%{16}%<%t9%p1%{8}%-%d%e38;5;%p1%d%;m",
           115: b"<%p1%:-5d|%p1%05d|%p1%x|%p2%s|%p2%l%d>"}
def table(values):
    offsets = []; text = b""
    for v in values:
        offsets.append(-1 if v is None else len(text))
        if v is not None: text += v + b"\0"
    return offsets, text
names = b"made|a made up terminal\0"
o, t = table([strings.get(i) for i in range(360)])
e = struct.pack("<6h", 0o432, len(names), len(flags), len(numbers), len(o), len(t)) + names + flags
e += b"\0" * (len(e) % 2) + struct.pack("<%dh" % len(numbers), *numbers) + struct.pack("<%dh" % len(o), *o) + t
e += b"\0" * (len(e) % 2)
vo, vt = table([b"\x1b[3J"]); no, nt = table([b"Tc", b"E3"])
e += struct.pack("<5h", 1, 0, 1, 3, len(vt + nt)) + b"\1\0" + struct.pack("<3h", *(vo + no)) + vt + nt
open(sys.argv[1], "wb").write(e)' "$TMP/m/made"
  export TERMINFO="$TMP" TERM=made
}

@test "tput — flags, numbers and strings" {
  make_entry
  run "$BIN/tput" am
  assert_success
  run "$BIN/tput" bw
  assert_failure 1
  run "$BIN/tput" -T made cols it colors longname
  assert_success
  assert_output $'70\n-1\n8\na made up terminal'
  run "$BIN/tput" smul
  assert_failure 1
  assert_output ""
  run "$BIN/tput" Tc
  assert_success
}

@test "tput — fills in parameters" {
  make_entry
  run "$BIN/tput" cup 2 5 bold setaf 1 setaf 9 setaf 200
  assert_success
  assert_output $'\e[3;6H\e[1m\e[31m\e[91m\e[38;5;200m'
  run "$BIN/tput" pfkey 42 text
  assert_output "<42   |00042|2a|text|4>"
  run "$BIN/tput" cup
  assert_output $'\e[%i%p1%d;%p2%dH'
}

@test "tput — clear and delays" {
  make_entry
  run "$BIN/tput" clear flash
  assert_success
  assert_output $'\e[H\e[J\e[3J!?'
  run "$BIN/tput" -x clear
  assert_output $'\e[H\e[J'
}

@test "tput — reads lines with -S" {
  make_entry
  run "$BIN/tput" -S <<<$'cup 0 0\n\n  bold  \nbw\nsmul\nam'
  assert_failure 6
  assert_output $'\e[1;1H\e[1m'
  run "$BIN/tput" -S <<<$'bold\nnosuch\nbold'
  assert_failure 4
  assert_output "$(printf "\e[1mtput: unknown terminfo capability 'nosuch'")"
}
