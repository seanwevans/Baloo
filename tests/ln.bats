#!/usr/bin/env bats
load common

@test "ln — -f keeps the file when it cannot make the link" {
  cd "$TMP"
  echo one >a
  echo two >b
  run "$BIN/ln" -f a a
  assert_failure 1
  assert_equal "$(cat a)" one
  run "$BIN/ln" -f missing b
  assert_failure 1
  assert_output --partial "No such file or directory"
  assert_equal "$(cat b)" two
  run "$BIN/ln" -f a b
  assert_success
  assert_equal "$(cat b)" one
}

@test "ln — -r finds the way through links" {
  cd "$TMP"
  mkdir -p x/y z
  echo one >x/f
  ln -s ../x/y z/l
  run "$BIN/ln" -sr x/f z/l/g
  assert_success
  assert_equal "$(cat x/y/g)" one
  assert_equal "$(readlink x/y/g)" ../f
}

@test "ln — many and long operands" {
  cd "$TMP"
  mkdir d
  touch f{1..600}
  run "$BIN/ln" -t d f{1..600}
  assert_success
  assert_equal "$(ls d | wc -l)" 600
  run "$BIN/ln" "$(printf 'a%.0s' {1..60000})" d
  assert_failure 1
  run "$BIN/ln" -t
  assert_failure 1
}
