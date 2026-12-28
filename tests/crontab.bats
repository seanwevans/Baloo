#!/usr/bin/env bats
load common

@test "crontab — keeps the table when a new one cannot be read" {
  export HOME="$TMP"
  echo "0 0 * * * true" >"$TMP/f"
  run "$BIN/crontab" "$TMP/f"
  assert_success
  run "$BIN/crontab" "$TMP"
  assert_failure 1
  assert_output --partial "Is a directory"
  run "$BIN/crontab" -l
  assert_output "0 0 * * * true"
}

@test "crontab — survives a long HOME" {
  run env HOME="/$(head -c 6000 /dev/zero | tr '\0' x)" "$BIN/crontab" -l
  assert_failure 1
  assert_output --partial "HOME is too long"
}

@test "crontab — says why it cannot write" {
  run env HOME="$TMP/nodir" "$BIN/crontab" /dev/null
  assert_failure 1
  assert_output --partial "No such file or directory"
}
