#!/usr/bin/env bats
load common

catgets() { # FILE SET NUMBER
  python3 - "$@" <<'PY'
import ctypes, sys
c = ctypes.CDLL(None)
c.catopen.restype = ctypes.c_void_p
c.catgets.restype = ctypes.c_char_p
c.catgets.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int, ctypes.c_char_p]
cat = ctypes.c_void_p(c.catopen(sys.argv[1].encode(), 0))
print(c.catgets(cat, int(sys.argv[2]), int(sys.argv[3]), b"(none)").decode())
PY
}

@test "gencat — the C library reads what it writes" {
  printf '$ comment\n1 one\n2 a\\tb\n$set 4\n$quote "\n7 "quoted "\n8 long \\\nline\n' >"$TMP/m"
  run "$BIN/gencat" "$TMP/c.cat" "$TMP/m"
  assert_success
  assert_equal "$(catgets "$TMP/c.cat" 1 1)" "one"
  assert_equal "$(catgets "$TMP/c.cat" 1 2)" $'a\tb'
  assert_equal "$(catgets "$TMP/c.cat" 4 7)" "quoted "
  assert_equal "$(catgets "$TMP/c.cat" 4 8)" "long line"
  assert_equal "$(catgets "$TMP/c.cat" 4 1)" "(none)"
}

@test "gencat — merges into an existing catalog" {
  printf '1 one\n2 two\n$set 2\n1 gone\n' >"$TMP/a"
  printf '2 TWO\n3 three\n$delset 2\n' >"$TMP/b"
  "$BIN/gencat" "$TMP/c.cat" "$TMP/a"
  run "$BIN/gencat" "$TMP/c.cat" "$TMP/b"
  assert_success
  assert_equal "$(catgets "$TMP/c.cat" 1 1)" "one"
  assert_equal "$(catgets "$TMP/c.cat" 1 2)" "TWO"
  assert_equal "$(catgets "$TMP/c.cat" 1 3)" "three"
  assert_equal "$(catgets "$TMP/c.cat" 2 1)" "(none)"
}

@test "gencat — an error in a source, or a file that is no catalog, changes nothing" {
  echo precious >"$TMP/f"
  run bash -c "echo '1 x' | '$BIN/gencat' '$TMP/f'"
  assert_failure 1
  assert_equal "$(cat "$TMP/f")" precious
  run bash -c "echo 'not a message' | '$BIN/gencat' '$TMP/new.cat'"
  assert_failure 1
  [ ! -e "$TMP/new.cat" ]
}
