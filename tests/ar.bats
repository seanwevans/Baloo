#!/usr/bin/env bats
load common

files() {
  cd "$TMP"
  echo hello >a.txt
  printf odd >b
  echo long >a_very_long_member_name.txt
}

@test "ar — archives are what other tools expect" {
  files
  run "$BIN/ar" rc x.a a.txt b a_very_long_member_name.txt
  assert_success
  run "$BIN/ar" t x.a
  assert_output $'a.txt\nb\na_very_long_member_name.txt'
  command -v ar >/dev/null || skip "no ar to compare with"
  ar rcD y.a a.txt b a_very_long_member_name.txt
  cmp x.a y.a
}

@test "ar — replaces, deletes, prints and extracts" {
  files
  "$BIN/ar" rc x.a a.txt b a_very_long_member_name.txt
  echo new >a.txt
  "$BIN/ar" r x.a a.txt
  run "$BIN/ar" p x.a a.txt
  assert_output "new"
  "$BIN/ar" d x.a b
  rm -- *.txt
  run "$BIN/ar" xv x.a
  assert_output $'x - a.txt\nx - a_very_long_member_name.txt'
  assert_equal "$(cat a.txt a_very_long_member_name.txt)" $'new\nlong'
}

@test "ar — reports missing members and malformed archives" {
  files
  "$BIN/ar" rc x.a b
  run "$BIN/ar" t x.a nofile
  assert_failure 1
  echo garbage >g.a
  run "$BIN/ar" t g.a
  assert_failure 1
}

@test "ar — does not extract outside the current directory" {
  mkdir "$TMP/d"
  cd "$TMP/d"
  printf '!<arch>\n%-16s%-12s%-6s%-6s%-8s%-10s`\nhi' ../evil/ 0 0 0 644 2 >e.a
  run "$BIN/ar" x e.a
  assert_failure 1
  [ ! -e ../evil ]
}
