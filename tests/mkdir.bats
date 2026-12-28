#!/usr/bin/env bats
load common

@test "mkdir — symbolic modes" {
  cd "$TMP"
  run "$BIN/mkdir" -m u=rwx,go= a
  assert_success
  assert_equal "$(stat -c %a a)" 700
  run "$BIN/mkdir" -m u=q b
  assert_failure 1
  run "$BIN/mkdir" -m
  assert_failure 1
}

@test "mkdir — -p and files" {
  cd "$TMP"
  touch f
  run "$BIN/mkdir" -p f
  assert_failure 1
  assert_output --partial "File exists"
  run "$BIN/mkdir" -p f/g
  assert_failure 1
  run "$BIN/mkdir" -p x/y x/y//z/
  assert_success
  [ -d x/y/z ]
}

@test "rmdir — -p reports a parent that is not empty" {
  cd "$TMP"
  mkdir -p a/b/c
  touch a/f
  run "$BIN/rmdir" -p a/b/c
  assert_failure 1
  assert_output --partial "Directory not empty"
  [ ! -e a/b ]
}

@test "mkdir and rmdir — long names" {
  long="$(printf 'a/%.0s' {1..30000})"
  run "$BIN/mkdir" -p "$TMP/$long"
  assert_failure 1
  assert_output --partial "too long"
  run "$BIN/rmdir" -p "$TMP/$long"
  assert_failure 1
  assert_output --partial "too long"
}
