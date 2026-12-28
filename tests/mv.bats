#!/usr/bin/env bats
load common

@test "mv — several sources need a directory" {
  cd "$TMP"
  echo one >a
  echo two >b
  run "$BIN/mv" a b missing
  assert_failure 1
  assert_equal "$(cat a b)" $'one\ntwo'
  [ ! -e missing ]
}

@test "mv — does not overwrite a file it has just moved" {
  cd "$TMP"
  mkdir x y dir
  echo one >x/f
  echo two >y/f
  run "$BIN/mv" x/f y/f dir
  assert_failure 1
  assert_equal "$(cat dir/f y/f)" $'one\ntwo'
}

@test "mv — -n and -i keep an existing file" {
  cd "$TMP"
  echo one >a
  echo two >b
  run "$BIN/mv" -n a b
  assert_equal "$(cat b)" two
  run bash -c "echo n | '$BIN/mv' -i a b"
  assert_equal "$(cat a b)" $'one\ntwo'
}

@test "mv — moves into a directory and says why it cannot" {
  cd "$TMP"
  mkdir dir
  echo one >a
  run "$BIN/mv" a dir/
  assert_success
  assert_equal "$(cat dir/a)" one
  run "$BIN/mv" nofile dir
  assert_failure 1
  assert_output --partial "nofile: No such file or directory"
}
