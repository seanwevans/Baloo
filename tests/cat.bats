#!/usr/bin/env bats
load common

@test "cat — a directory is an error" {
  run "$BIN/cat" "$TMP"
  assert_failure 1
  assert_output --partial "Is a directory"
}

@test "cat — carries on after a missing file, then fails" {
  echo hi >"$TMP/f"
  run "$BIN/cat" "$TMP/nofile" "$TMP/f"
  assert_failure 1
  assert_line "hi"
}

@test "cat — accepts -u" {
  echo hi >"$TMP/f"
  run "$BIN/cat" -u "$TMP/f"
  assert_success
  assert_output "hi"
}

@test "cat — a full disk is an error" {
  echo hi >"$TMP/f"
  run bash -c "'$BIN/cat' '$TMP/f' >/dev/full"
  assert_failure 1
}

@test "cat — large regular input to files, pipes, append mode and full device" {
  cd "$TMP"
  head -c 1048589 /dev/urandom >f
  "$BIN/cat" f >out
  cmp f out
  "$BIN/cat" f | cat >out
  cmp f out
  "$BIN/cat" f >>out
  cat f f >expected
  cmp expected out
  run bash -c '"$1" f >/dev/full' _ "$BIN/cat"
  assert_failure 1
}

@test "cat — rejects an output hard link without growing the file" {
  cd "$TMP"
  echo hello >f
  ln f link
  run bash -c 'ulimit -f 128; "$1" f >>link' _ "$BIN/cat"
  assert_failure 1
  assert_output --partial 'input file is output file'
  assert_equal "$(cat f)" hello
}
