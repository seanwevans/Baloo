#!/usr/bin/env bats
load common

@test "diff — finds a change after 200000 lines" {
  seq 250000 >"$TMP/a"
  { seq 249999; echo x; } >"$TMP/b"
  run "$BIN/diff" "$TMP/a" "$TMP/b"
  assert_failure 1
  assert_output $'250000c250000\n< 250000\n---\n> x'
}

@test "diff — copes with many repeated lines" {
  yes '' | head -n 100000 >"$TMP/a"
  { echo a; yes '' | head -n 90000; echo b; } >"$TMP/b"
  run timeout 10 "$BIN/diff" -q "$TMP/a" "$TMP/b"
  assert_failure 1
}

@test "diff — marks a missing newline" {
  printf 'a\nb' >"$TMP/a"
  printf 'a\nb\n' >"$TMP/b"
  run "$BIN/diff" "$TMP/a" "$TMP/b"
  assert_failure 1
  assert_output $'2c2\n< b\n\\ No newline at end of file\n---\n> b'
}

@test "diff — errors win over differences" {
  mkdir "$TMP/x" "$TMP/y"
  ln -s nowhere "$TMP/x/a"
  ln -s nowhere "$TMP/y/a"
  echo 1 >"$TMP/x/b"
  echo 2 >"$TMP/y/b"
  run "$BIN/diff" "$TMP/x" "$TMP/y"
  assert_failure 2
  assert_line "diff $TMP/x/b $TMP/y/b"
}

@test "diff — goes into subdirectories only with -r" {
  mkdir -p "$TMP/x/s" "$TMP/y/s"
  echo 1 >"$TMP/x/s/f"
  run "$BIN/diff" "$TMP/x" "$TMP/y"
  assert_success
  assert_output "Common subdirectories: $TMP/x/s and $TMP/y/s"
  run "$BIN/diff" -r "$TMP/x" "$TMP/y"
  assert_failure 1
  assert_output "Only in $TMP/x/s: f"
}

@test "diff — takes the file of the same name in a directory" {
  mkdir "$TMP/x"
  echo 1 >"$TMP/f"
  echo 1 >"$TMP/x/f"
  run "$BIN/diff" "$TMP/f" "$TMP/x"
  assert_success
}
