#!/usr/bin/env bats
load common

hash_() {
  HOME="$TMP" PATH="$TMP/a:$TMP/b" "$BIN/hash" "$@"
}

@test "hash — remembers where programs are" {
  mkdir "$TMP/a" "$TMP/b" "$TMP/a/two"
  printf '#!/bin/sh\n' | tee "$TMP/a/one" "$TMP/b/one" "$TMP/b/two" "$TMP/a/plain" >/dev/null
  chmod +x "$TMP/a/one" "$TMP/b/one" "$TMP/b/two"
  run hash_
  assert_success
  assert_output ""
  run hash_ one two one ./x
  assert_success
  assert_output ""
  run hash_
  assert_output "$TMP/b/two"$'\n'"$TMP/a/one"
  # what moved is found again
  rm "$TMP/a/one"
  hash_ one
  run hash_
  assert_output "$TMP/b/two"$'\n'"$TMP/b/one"
  run hash_ -r
  assert_success
  run hash_
  assert_output ""
}

@test "hash — reports what is not found" {
  mkdir "$TMP/a"
  : >"$TMP/a/plain"
  touch "$TMP/a/good"
  chmod +x "$TMP/a/good"
  run hash_ plain nope good
  assert_failure 1
  assert_line --index 0 "hash: plain: not found"
  assert_line --index 1 "hash: nope: not found"
  run hash_
  assert_output "$TMP/a/good"
  run hash_ -x
  assert_failure 1
  run hash_ -r good
  assert_failure 1
}
