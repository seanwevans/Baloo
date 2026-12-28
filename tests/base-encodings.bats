#!/usr/bin/env bats
load common

@test "base32 — keeps input larger than 1 MiB" {
  head -c 1500000 /dev/urandom >"$TMP/f"
  "$BIN/base32" "$TMP/f" >"$TMP/enc"
  base32 "$TMP/f" | cmp - "$TMP/enc"
  "$BIN/base32" -d "$TMP/enc" | cmp - "$TMP/f"
}

@test "base64 — every length of tail round-trips" {
  local n
  for n in 0 1 2 3 4 5 6 7 8 9; do
    head -c "$n" /etc/passwd >"$TMP/f"
    assert_equal "$("$BIN/base64" "$TMP/f")" "$(base64 "$TMP/f")"
    "$BIN/base64" "$TMP/f" | "$BIN/base64" -d | cmp - "$TMP/f"
    "$BIN/base32" "$TMP/f" | "$BIN/base32" -d | cmp - "$TMP/f"
  done
}

@test "base64 — -d rejects invalid and truncated input" {
  local bad
  for bad in 'aG!k' 'aGk' 'a===' 'aG=k' 'aGk=='; do
    run bash -c "echo '$bad' | '$BIN/base64' -d"
    assert_failure 1
    assert_output --partial "invalid input"
  done
  run bash -c "echo 'aG!k=' | '$BIN/base64' -di"
  assert_success
  assert_output "hi"
}

@test "baseenc — known encodings" {
  # RFC 4648 test vectors
  run bash -c "printf foobar | '$BIN/baseenc' --base64"
  assert_output "Zm9vYmFy"
  run bash -c "printf fooba | '$BIN/baseenc' --base32"
  assert_output "MZXW6YTB"
  run bash -c "printf foob | '$BIN/baseenc' --base32hex"
  assert_output "CPNMUOG="
  run bash -c "printf foobar | '$BIN/baseenc' --base16"
  assert_output "666F6F626172"
  run bash -c "printf '\\373\\377' | '$BIN/baseenc' --base64url"
  assert_output "-_8="
  run bash -c "echo 666F6F | '$BIN/baseenc' -d --base16"
  assert_output "foo"
}

@test "baseenc — wants an encoding" {
  run "$BIN/baseenc" /dev/null
  assert_failure 1
}
