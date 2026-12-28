#!/usr/bin/env bats
load common

@test "install — does not empty a file copied onto itself" {
  cd "$TMP"
  echo one >a
  run "$BIN/install" a a
  assert_failure 1
  assert_equal "$(cat a)" one
}

@test "install — modes and times" {
  cd "$TMP"
  echo one >a
  touch -d '2001-02-03 04:05:06' a
  run "$BIN/install" -p -m u=rw,g=r a b
  assert_success
  assert_equal "$(stat -c '%a %Y' b)" "640 $(stat -c %Y a)"
  run "$BIN/install" -m u=q a c
  assert_failure 1
  [ ! -e c ]
}

@test "install — directories" {
  cd "$TMP"
  echo one >a
  run "$BIN/install" -d x/y/z
  assert_success
  run "$BIN/install" -D a p/q/b
  assert_success
  run "$BIN/install" -v -t x/y a
  assert_success
  assert_equal "$(cat p/q/b x/y/a)" $'one\none'
}

@test "install — replaces a file that is in use" {
  cd "$TMP"
  echo new >a
  echo old >b
  ln b c
  run "$BIN/install" a b
  assert_success
  assert_equal "$(cat b c)" $'new\nold'
}
