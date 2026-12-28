#!/usr/bin/env bats
load common

TOOLS="md5sum sha1sum sha224sum sha256sum sha384sum sha512sum b2sum"

@test "digests — match coreutils around the block boundaries" {
  local n t
  for n in 0 1 55 56 63 64 65 111 112 119 127 128 129 1000 70000; do
    head -c "$n" /dev/zero | tr '\0' 'a' >"$TMP/f$n"
  done
  cd "$TMP"
  for t in $TOOLS; do
    assert_equal "$("$BIN/$t" f*)" "$("$t" f*)"
  done
}

@test "digests — -c accepts a good file and rejects a changed one" {
  local t
  cd "$TMP"
  for t in $TOOLS; do
    echo good >f
    "$t" f >sums
    run "$BIN/$t" -c sums
    assert_success
    assert_output "f: OK"
    echo bad >f
    run "$BIN/$t" -c sums
    assert_failure 1
    assert_line "f: FAILED"
  done
}

@test "digests — a missing file fails and is named" {
  run "$BIN/sha256sum" "$TMP/nofile"
  assert_failure 1
  assert_output --partial "nofile"
}
