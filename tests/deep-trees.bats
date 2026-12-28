#!/usr/bin/env bats
load common

# deep_tree DIR: a file below 300 levels of directories, with a file next to
# each of them
deep_tree() {
  python3 - "$1" <<'PY'
import os, sys
os.mkdir(sys.argv[1])
os.chdir(sys.argv[1])
for i in range(300):
    os.mkdir("d")
    open("z", "w").close()
    os.chdir("d")
open("leaf", "w").write("needle\n")
PY
}

@test "find — reaches the bottom of a deep tree" {
  deep_tree "$TMP/t"
  assert_equal "$("$BIN/find" "$TMP/t" | wc -l | tr -d ' ')" "602"
}

@test "grep — -r reaches the bottom of a deep tree" {
  deep_tree "$TMP/t"
  run "$BIN/grep" -rl needle "$TMP/t"
  assert_success
  assert_output --partial "/leaf"
}

@test "rm — -r removes a deep tree" {
  deep_tree "$TMP/t"
  run "$BIN/rm" -r "$TMP/t"
  assert_success
  [ ! -e "$TMP/t" ]
}
