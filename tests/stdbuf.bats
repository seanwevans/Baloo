#!/usr/bin/env bats
load common

@test "stdbuf — converts a size to bytes" {
  run bash -c "'$BIN/stdbuf' -o 2K env | grep _STDBUF_O="
  assert_output "_STDBUF_O=2048"
}

@test "stdbuf — rejects a bad mode" {
  run "$BIN/stdbuf" -oX true
  assert_failure 125
  run "$BIN/stdbuf" -iL true
  assert_failure 125
}

@test "stdbuf — exits 127 for a missing command" {
  run -127 "$BIN/stdbuf" -oL nosuchcommand
}
