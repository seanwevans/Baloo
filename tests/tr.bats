#!/usr/bin/env bats
load common

@test "tr — ranges and classes" {
  run bash -c "echo Hello | '$BIN/tr' a-z A-Z"
  assert_output "HELLO"
  run bash -c "echo Hello | '$BIN/tr' '[:upper:]' '[:lower:]'"
  assert_output "hello"
}

@test "tr — complement, delete and squeeze" {
  run bash -c "echo a1b22c | '$BIN/tr' -cd '0-9\n'"
  assert_output "122"
  run bash -c "echo aabbcc | '$BIN/tr' -s a-b"
  assert_output "abcc"
  run bash -c "echo aabbcc | '$BIN/tr' -ds a b"
  assert_output "bcc"
  run bash -c "echo 'one  two' | '$BIN/tr' -cs '[:alnum:]' '\n'"
  assert_output $'one\ntwo'
}

@test "tr — escapes, repeats and padding" {
  run bash -c "echo abc | '$BIN/tr' '\\141' z"
  assert_output "zbc"
  run bash -c "echo abc | '$BIN/tr' abc '[x*2]y'"
  assert_output "xxy"
  run bash -c "echo abc | '$BIN/tr' abc x"
  assert_output "xxx"
}

@test "tr — rejects a backwards range" {
  run bash -c "echo abc | '$BIN/tr' z-a x"
  assert_failure 1
}
