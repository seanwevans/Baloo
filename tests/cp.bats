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

@test "cp — leaves a file alone when it is its own copy" {
  cd "$TMP"
  echo precious >a
  ln a hard
  ln -s a soft
  local t
  for t in a hard soft; do
    run "$BIN/cp" a "$t"
    assert_failure 1
    assert_output --partial "same file"
    assert_equal "$(cat a)" precious
  done
}

@test "cp — -r copies deep trees" {
  cd "$TMP"
  deep_tree t
  run "$BIN/cp" -r t copy
  assert_success
  assert_equal "$(find copy | wc -l)" "$(find t | wc -l)"
}

@test "cp — does not replace a file it has just made" {
  cd "$TMP"
  mkdir x y dir
  echo 1 >x/f
  echo 2 >y/f
  run "$BIN/cp" x/f y/f dir
  assert_failure 1
  assert_equal "$(cat dir/f)" 1
}

@test "cp — does not copy a directory into itself" {
  cd "$TMP"
  mkdir d
  echo x >d/f
  run timeout 10 "$BIN/cp" -r d d/sub
  assert_failure 1
  assert_equal "$(cat d/sub/f)" x
  [ ! -e d/sub/sub ]
}

@test "cp — -a keeps links, special files, modes and times" {
  cd "$TMP"
  mkdir d
  echo x >d/f
  chmod 640 d/f
  touch -d 2001-02-03 d/f
  ln -s nowhere d/l
  mkfifo d/p
  chmod 750 d
  touch -d 2002-02-02 d
  run timeout 10 "$BIN/cp" -a d e
  assert_success
  assert_equal "$(cd e && stat -c '%n %a %Y %F %N' . f l p)" \
    "$(cd d && stat -c '%n %a %Y %F %N' . f l p)"
}

@test "cp — says what is wrong and goes on" {
  cd "$TMP"
  mkdir d
  echo x >a
  run "$BIN/cp" nofile a d
  assert_failure 1
  assert_output --partial "nofile: No such file or directory"
  assert_equal "$(cat d/a)" x
}
