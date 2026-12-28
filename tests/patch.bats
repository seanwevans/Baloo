#!/usr/bin/env bats
load common

@test "patch — large files" {
  cd "$TMP"
  seq 2000000 >f
  sed '1000d;1900000s/$/x/' f >new
  diff -u f new >d || true
  run "$BIN/patch" -i d f
  assert_success
  cmp f new
}

@test "patch — keeps a missing last newline" {
  cd "$TMP"
  printf 'a\nb' >f
  printf 'c\nb' >new
  diff -u f new >d || true
  run "$BIN/patch" -i d f
  assert_success
  cmp f new
  printf 'c\nd' >new
  diff -u f new >d || true
  run "$BIN/patch" -i d f
  assert_success
  cmp f new
}

@test "patch — reports a target it cannot read" {
  cd "$TMP"
  mkdir f
  printf -- '--- f\n+++ f\n@@ -1 +1 @@\n-a\n+b\n' >d
  run "$BIN/patch" -i d
  assert_failure 1
}
