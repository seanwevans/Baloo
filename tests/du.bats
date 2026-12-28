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

@test "du — goes through deep trees" {
  deep_tree "$TMP/t"
  run "$BIN/du" -a "$TMP/t"
  assert_success
  assert_equal "${#lines[@]}" "$(find "$TMP/t" | wc -l)"
}

@test "du — matches coreutils" {
  local o
  mkdir -p "$TMP/t/a/b" "$TMP/t/c"
  head -c 300000 /dev/zero >"$TMP/t/a/b/f"
  ln "$TMP/t/a/b/f" "$TMP/t/c/same"
  echo x >"$TMP/t/c/g"
  for o in "" -a -s -h -ah -sc "-d 1" "-hd 0" -x -k; do
    # shellcheck disable=SC2086
    assert_equal "$("$BIN/du" $o "$TMP/t" | sort)" "$(du $o "$TMP/t" | sort)"
  done
}

@test "du — reports a missing file" {
  run "$BIN/du" "$TMP/nofile"
  assert_failure 1
  assert_output --partial "nofile: No such file or directory"
}
