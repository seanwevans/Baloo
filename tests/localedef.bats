#!/usr/bin/env bats

load common

# A small locale of its own, with its character map, so that these tests need no
# files of the system. `field FILE N` prints the element N of a compiled category.

charmap() {
  {
    echo '<code_set_name> TINY'
    echo '<mb_cur_max> 1'
    echo '<comment_char> %'
    echo '<escape_char> /'
    echo 'CHARMAP'
    printf '<U%04X> /x%02x\n' $(for i in {0..127}; do echo "$i" "$i"; done)
    echo '<U00E4> /xe4'
    echo 'END CHARMAP'
  } >"$TMP/map"
}

# locale_source CTYPE COLLATE: the lines of these two categories
locale_source() {
  cat >"$TMP/src" <<END
comment_char %
escape_char /
% a comment
LC_CTYPE
$1
END LC_CTYPE
LC_COLLATE
$2
END LC_COLLATE
LC_NUMERIC
decimal_point ","
thousands_sep "."
grouping 3;2
END LC_NUMERIC
END
}

order='order_start forward
<U0061>
<U0062>
<U0063>
order_end'

compile() {
  "$BIN/localedef" -c -i "$TMP/src" -f "$TMP/map" "$@" "$TMP/out/" 2>"$TMP/err" || true
}

field() {
  python3 - "$TMP/out/$1" "$2" <<'END'
import struct, sys
data = open(sys.argv[1], 'rb').read()
n = struct.unpack('<I', data[4:8])[0]
offsets = list(struct.unpack('<%dI' % n, data[8:8 + 4 * n])) + [len(data)]
i = int(sys.argv[2])
print(data[offsets[i]:offsets[i + 1]].hex())
END
}

# class_of NUMBER CHAR: is the bit for this byte in the classes set?
class_of() {
  python3 - "$TMP/out/LC_CTYPE" "$1" "$2" <<'END'
import struct, sys
data = open(sys.argv[1], 'rb').read()
offset = struct.unpack('<I', data[8:12])[0] + 2 * (128 + ord(sys.argv[3]))
bits = struct.unpack('>H', data[offset:offset + 2])[0]
print(bits >> int(sys.argv[2]) & 1)
END
}

@test "localedef — writes a file for each category" {
  charmap
  locale_source 'upper <U0041>..<U005A>' "$order"
  compile
  run ls "$TMP/out"
  assert_line "LC_CTYPE"
  assert_line "LC_COLLATE"
  assert_line "LC_NUMERIC"
  assert_line "LC_MESSAGES"
  [ -f "$TMP/out/LC_MESSAGES/SYS_LC_MESSAGES" ]
}

@test "localedef — LC_NUMERIC has what the source says" {
  charmap
  locale_source '' "$order"
  compile
  assert_equal "$(field LC_NUMERIC 0)" 2c00
  assert_equal "$(field LC_NUMERIC 1)" 2e00
  assert_equal "$(field LC_NUMERIC 2)" 03020000 # with what aligns the next
}

@test "localedef — classes, ranges and defaults in LC_CTYPE" {
  charmap
  locale_source $'upper <U0041>..<U0043>\nblank <U0020>;<U0009>\npunct <U0021>;<U002E>' "$order"
  compile
  assert_equal "$(class_of 0 B)" 1
  assert_equal "$(class_of 0 D)" 0      # upper is given, so D is not in it
  assert_equal "$(class_of 1 d)" 1      # lower is not
  assert_equal "$(class_of 2 B)" 1      # upper makes alpha
  assert_equal "$(class_of 10 !)" 1
  assert_equal "$(field LC_CTYPE 14)" 54494e5900000000  # the name of the map
}

@test "localedef — maps in LC_CTYPE, and tolower from toupper" {
  charmap
  locale_source 'toupper (<U0061>,<U005A>)' "$order"
  compile
  run python3 - "$TMP/out/LC_CTYPE" <<'END'
import struct, sys
data = open(sys.argv[1], 'rb').read()
offsets = struct.unpack('<17I', data[8:76])
at = lambda n, c: chr(struct.unpack_from('<I', data, offsets[n] + 4 * ord(c))[0])
print(at(15, 'a'), at(15, 'b'), at(16, 'Z'), at(16, 'B'))
END
  assert_output "Z b a B"
}

@test "localedef — a character that is missing gets a replacement" {
  charmap
  locale_source $'translit_start\n<U00F6> <U00E5>;"<U006F><U0065>"\ntranslit_end' "$order"
  sed -i 's/^decimal_point.*/decimal_point "<U00F6>"/' "$TMP/src"
  compile
  assert_equal "$(field LC_NUMERIC 0)" 6f6500
}

@test "localedef — the order of LC_COLLATE" {
  charmap
  locale_source '' 'order_start forward;backward,position
<U0063> <U0063>;IGNORE
<U0061> <U0061>;<U0063>
<U0062> "<U0061><U0063>";<U0062>
UNDEFINED IGNORE;IGNORE
order_end'
  compile
  assert_equal "$(field LC_COLLATE 0)" 02000000
  assert_equal "$(field LC_COLLATE 1)" 01060000 # forward; backward,position
  # the lengths and weights of c, then of a, b and c in the order of the bytes
  assert_equal "$(field LC_COLLATE 3)" 010301020203020103010200
  run python3 -c "
data = bytes.fromhex('$(field LC_COLLATE 16)')
print(data[ord('c')], data[ord('a')], data[ord('b')])"
  assert_output "0 1 2"
}

@test "localedef — collating elements, symbols and ranges" {
  charmap
  locale_source '' 'collating-element <c-h> from "<U0063><U0068>"
collating-symbol <LOW>
order_start forward;forward
<LOW>
<U0061> <U0061>;<LOW>
..      ..;<LOW>
<U0063> <U0063>;<LOW>
<c-h>   <c-h>;<LOW>
<U0064> <U0064>;<LOW>
order_end'
  compile
  assert_equal "$(cat "$TMP/err" | grep -c 'src:')" 0
  # "c-h", its bytes, and that it comes fourth
  [[ "$(field LC_COLLATE 15)" == *03632d68026368* ]]
  run python3 -c "
data = bytes.fromhex('$(field LC_COLLATE 16)')
print(data[ord('a')], data[ord('b')], data[ord('c')], data[ord('d')])"
  assert_output "0 1 2 3"
}

@test "localedef — ifdef, reorder-after and copy" {
  charmap
  locale_source '' "$order"
  mv "$TMP/src" "$TMP/first"
  locale_source '' "define TURNED
copy \"$TMP/first\"
ifdef TURNED
reorder-after <U0063>
<U0061>
reorder-end
else
nonsense
endif"
  compile
  assert_equal "$(grep -c 'src:' "$TMP/err")" 0
  run python3 -c "
data = bytes.fromhex('$(field LC_COLLATE 16)')
print(data[ord('b')], data[ord('c')], data[ord('a')])"
  assert_output "0 1 2"
}

@test "localedef — errors are told with their line, and nothing is written" {
  charmap
  locale_source 'upper <U0041>..<U005A>' $'order_start forward\n<U0061>\n<U0061>\norder_end'
  run -4 "$BIN/localedef" -i "$TMP/src" -f "$TMP/map" "$TMP/none/"
  assert_line --partial "src:10: this has a place in the order already: 'U00000061'"
  [ ! -e "$TMP/none" ]
}

@test "localedef — the system's locales are those of GNU localedef" {
  [ -e /usr/share/i18n/locales/de_DE ] || skip "there are no sources of locales"
  local gnu=/usr/bin/localedef
  [[ "$("$gnu" --version 2>/dev/null)" == *GLIBC*2.39* ]] || skip "there is no localedef 2.39"
  local name
  for name in de_DE:ISO-8859-1 tr_TR:ISO-8859-9 POSIX:UTF-8; do
    "$gnu" -c --no-archive -i "${name%:*}" -f "${name#*:}" "$TMP/gnu" >/dev/null 2>&1 || true
    "$BIN/localedef" -c -i "${name%:*}" -f "${name#*:}" "$TMP/ours/" 2>/dev/null || true
    diff -r "$TMP/gnu" "$TMP/ours"
    rm -r "$TMP/gnu" "$TMP/ours"
  done
}

@test "localedef — programs can use the locale" {
  [ -e /usr/share/i18n/locales/sv_SE ] || skip "there are no sources of locales"
  "$BIN/localedef" -i sv_SE -f UTF-8 "$TMP/sv_SE.UTF-8/"
  LOCPATH="$TMP" LC_ALL=sv_SE.UTF-8 /usr/bin/locale charmap 2>/dev/null | grep -qx UTF-8 ||
    skip "the C library here has another format"
  printf 'zebra\nöl\nofen\nåsna\nÄpfel\n' >"$TMP/words"
  run env LOCPATH="$TMP" LC_ALL=sv_SE.UTF-8 /usr/bin/sort "$TMP/words"
  assert_output $'ofen\nzebra\nåsna\nÄpfel\nöl'
}
