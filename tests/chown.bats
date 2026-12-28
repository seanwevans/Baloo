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

@test "chown — unknown names are errors" {
  touch "$TMP/f"
  run "$BIN/chown" no-such-user "$TMP/f"
  assert_failure 1
  run "$BIN/chown" :no-such-group "$TMP/f"
  assert_failure 1
  run "$BIN/chgrp" no-such-group "$TMP/f"
  assert_failure 1
}

@test "chown — -R changes a whole tree, and links in it themselves" {
  cd "$TMP"
  deep_tree t
  touch outside
  ln -s ../outside t/link
  run "$BIN/chgrp" -Rv "$(id -g)" t
  assert_success
  assert_equal "${#lines[@]}" "$(find t | wc -l)"
  [ "$(id -u)" -eq 0 ] || skip "requires root"
  run "$BIN/chown" -R 12:34 t
  assert_success
  assert_equal "$(find t -uid 12 -gid 34 | wc -l)" "$(find t | wc -l)"
  assert_equal "$(stat -c %u outside)" 0
}

@test "chown — an owner with a colon sets the login group" {
  [ "$(id -u)" -eq 0 ] || skip "requires root"
  touch "$TMP/f"
  chown 1:2 "$TMP/f"
  "$BIN/chown" root: "$TMP/f"
  assert_equal "$(stat -c '%u %g' "$TMP/f")" "0 $(id -g root)"
}

@test "chown — names the file that fails" {
  run "$BIN/chown" "$(id -u)" "$TMP/nofile"
  assert_failure 1
  assert_output --partial "nofile: No such file or directory"
}
