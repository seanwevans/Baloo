#!/usr/bin/env bats
load common

@test "make — rebuilds after a change to an include file, in parallel" {
  local root="$BATS_TEST_DIRNAME/.."
  mkdir "$TMP/src"
  cp "$root/Makefile" "$TMP/"
  cp -r "$root/include" "$TMP/"
  cp "$root"/src/{true,false,yes}.asm "$TMP/src/"
  cd "$TMP"
  run make -s -j 8
  assert_success
  [ -x bin/true ] && [ -x bin/false ] && [ -x bin/yes ]
  run make -q bin/true
  assert_success
  touch -d "1 hour" include/regex.inc
  run make -q bin/true
  assert_success
  touch -d "1 hour" include/sysdefs.inc
  run make -q bin/true
  assert_failure
}
