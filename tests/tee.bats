#!/usr/bin/env bats
load common

@test "tee — writes to several files" {
  cd "$TMP"
  run bash -c "echo hi | '$BIN/tee' a b"
  assert_success
  assert_output "hi"
  assert_equal "$(cat a b)" $'hi\nhi'
}

@test "tee — -a appends" {
  cd "$TMP"
  echo one >a
  run bash -c "echo two | '$BIN/tee' -a a"
  assert_equal "$(cat a)" $'one\ntwo'
}

@test "tee — one bad file does not stop the others" {
  cd "$TMP"
  run bash -c "echo hi | '$BIN/tee' nodir/x y"
  assert_failure 1
  assert_equal "$(cat y)" "hi"
}
