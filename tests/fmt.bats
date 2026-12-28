#!/usr/bin/env bats
load common

@test "fmt — many files" {
  echo word >"$TMP/f"
  assert_equal "$(yes "$TMP/f" 2>/dev/null | head -2000 | xargs "$BIN/fmt" | wc -w)" 2000
}

@test "fmt — reports errors" {
  echo word >"$TMP/f"
  run "$BIN/fmt" "$TMP/nofile" "$TMP/f"
  assert_failure 1
  assert_output --partial "nofile: No such file or directory"
  assert_line word
  run "$BIN/fmt" -w x "$TMP/f"
  assert_failure 1
  run "$BIN/fmt" -w
  assert_failure 1
  run bash -c "'$BIN/fmt' '$TMP/f' >/dev/full"
  assert_failure 1
}

@test "fmt — breaks lines evenly" {
  run "$BIN/fmt" -w 20 <<<"aaaa bbbb cccc dddd eeee ffff gggg hhhh"
  assert_output $'aaaa bbbb cccc dddd\neeee ffff gggg hhhh'
  run "$BIN/fmt" -20 <<<"aaaa bbbb cccc ddddd e"
  assert_output $'aaaa bbbb cccc\nddddd e'
}

@test "fmt — -s, -u, -c and -t" {
  run "$BIN/fmt" -s -w 9 <<<$'aa bb cc dd\nee'
  assert_output $'aa bb\ncc dd\nee'
  run "$BIN/fmt" -u <<<$'One.   Two  x\ny'
  assert_output 'One.  Two x y'
  run "$BIN/fmt" -c <<<$'  a\nb\nc'
  assert_output '  a b c'
  run "$BIN/fmt" -t <<<$'a\nb\n\n  c\nd'
  assert_output $'a\nb\n\n  c d'
}

@test "fmt — -p keeps the prefix and leaves other lines alone" {
  run "$BIN/fmt" -w 10 -p '#' <<<$'# aa bb cc dd\n# ee\nxx yy zz ww vv'
  assert_output $'# aa\n# bb cc\n# dd ee\nxx yy zz ww vv'
}
