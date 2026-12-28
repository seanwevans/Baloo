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

@test "chmod — -R reaches everything" {
  cd "$TMP"
  local i
  for i in $(seq 40); do
    mkdir -p "t/d$i/s"
    touch "t/x$i" "t/d$i/a" "t/d$i/b" "t/d$i/s/c"
  done
  run timeout 10 "$BIN/chmod" -R u=rwx,go= t
  assert_success
  assert_equal "$(find t ! -perm 700 | wc -l)" 0
  deep_tree deep
  run "$BIN/chmod" -R 700 deep
  assert_success
  assert_equal "$(find deep ! -perm 700 | wc -l)" 0
}

@test "chmod — copies permissions" {
  touch "$TMP/f"
  chmod 740 "$TMP/f"
  "$BIN/chmod" o=g,g=u "$TMP/f"
  assert_equal "$(stat -c %a "$TMP/f")" 774
}

@test "chmod — rejects invalid modes" {
  local m
  touch "$TMP/f"
  chmod 640 "$TMP/f"
  for m in 75x 8 77777 hello u u+rz u+r, ""; do
    run "$BIN/chmod" "$m" "$TMP/f"
    assert_failure 1
    assert_equal "$(stat -c %a "$TMP/f")" 640
  done
}

@test "chmod — names the file that fails" {
  run "$BIN/chmod" 755 "$TMP/nofile"
  assert_failure 1
  assert_output --partial "nofile: No such file or directory"
}
