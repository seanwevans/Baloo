#!/usr/bin/env bats
load common

@test "ls — -n shows numbers" {
  echo >"$TMP/f"
  run "$BIN/ls" -n "$TMP/f"
  assert_success
  assert_output --regexp "^-[rwx-]{9} 1 $(id -u) $(id -g) 1 "
  run "$BIN/ls" -gn "$TMP/f"
  assert_output --regexp "^-[rwx-]{9} 1 $(id -g) 1 "
}

@test "ls — -s shows the space taken" {
  mkdir "$TMP/d"
  head -c 100000 /dev/urandom >"$TMP/d/big"
  : >"$TMP/d/none"
  local kb width
  kb=$(($(stat -c %b "$TMP/d/big") / 2))
  width=${#kb}
  run "$BIN/ls" -s1 "$TMP/d"
  assert_output "total $kb
$kb big
$(printf "%${width}d" 0) none"
}
