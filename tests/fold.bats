#!/usr/bin/env bats
load common

@test "fold — folds every file" {
  echo 1234567 >"$TMP/1"
  echo abcde >"$TMP/2"
  run "$BIN/fold" -w5 "$TMP/1" "$TMP/2"
  assert_output $'12345\n67\nabcde'
}

@test "fold — keeps long lines when the width allows" {
  head -c 200000 /dev/zero | tr '\0' a >"$TMP/1"
  run bash -c "'$BIN/fold' -w 150000 '$TMP/1' | wc -lc"
  assert_success
  assert_equal "$(echo "$output" | tr -s ' ' | sed 's/^ //')" "1 200001"
}

@test "fold — matches coreutils" {
  local o
  printf 'one two  three\tfour\n\r123456789\babc some-long-word x\n\nend' >"$TMP/1"
  for o in "-w 1" "-w 9" "-sw 9" "-bw 9" "-bsw 12" "-s"; do
    # shellcheck disable=SC2086
    assert_equal "$("$BIN/fold" $o "$TMP/1")" "$(fold $o "$TMP/1")"
  done
}

@test "fold — reports errors" {
  run "$BIN/fold" "$TMP/nofile"
  assert_failure 1
  run "$BIN/fold" -w 0 /dev/null
  assert_failure 1
}
