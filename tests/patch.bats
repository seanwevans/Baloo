#!/usr/bin/env bats
load common

@test "patch — large files" {
  cd "$TMP"
  seq 2000000 >f
  sed '1000d;1900000s/$/x/' f >new
  diff -u f new >d || true
  run "$BIN/patch" -i d f
  assert_success
  cmp f new
}

@test "patch — keeps a missing last newline" {
  cd "$TMP"
  printf 'a\nb' >f
  printf 'c\nb' >new
  diff -u f new >d || true
  run "$BIN/patch" -i d f
  assert_success
  cmp f new
  printf 'c\nd' >new
  diff -u f new >d || true
  run "$BIN/patch" -i d f
  assert_success
  cmp f new
}

@test "patch — reports a target it cannot read" {
  cd "$TMP"
  mkdir f
  printf -- '--- f\n+++ f\n@@ -1 +1 @@\n-a\n+b\n' >d
  run "$BIN/patch" -i d
  assert_failure 1
}

# old and new files, and the diffs between them
two_files() {
  cd "$TMP"
  printf '1\n2\n3\n4\n5\n6\n7\n8\n9\n' >f
  printf 'new\n1\n2\n3\n4\nfive\n6\n7\n9\n' >new
  cp f orig
}

@test "patch — context, normal and ed diffs" {
  two_files
  printf -- '*** f\n--- f\n***************\n*** 1,9 ****\n  1\n  2\n  3\n  4\n! 5\n  6\n  7\n- 8\n  9\n--- 1,9 ----\n+ new\n  1\n  2\n  3\n  4\n! five\n  6\n  7\n  9\n' >context
  printf '0a1\n> new\n5c6\n< 5\n---\n> five\n8d8\n< 8\n' >normal
  printf '8d\n5c\nfive\n.\n0a\nnew\n.\n' >script
  for d in context normal script; do
    cp orig f
    run "$BIN/patch" f "$d"
    assert_success
    assert_output "patching file f"
    cmp f new
  done
  run "$BIN/patch" -R f normal
  assert_success
  assert_output "patching file f"
}

@test "patch — a line with a dot in an ed script" {
  cd "$TMP"
  printf 'a\nb\n' >f
  printf '1a\n..\n.\ns/.//\na\nx\n.\n' >script
  run "$BIN/patch" -s -e f script
  assert_success
  assert_equal "$(cat f)" $'a\n.\nx\nb'
}

@test "patch — other places, fuzz and rejects" {
  cd "$TMP"
  printf -- '--- f\n+++ f\n@@ -1,3 +1,3 @@\n a\n-b\n+B\n c\n@@ -5,3 +5,3 @@\n e\n-f\n+F\n g\n' >d
  printf '0\na\nb\nc\nd\nx\nf\ng\n' >f
  run "$BIN/patch" -i d
  assert_success
  assert_output "patching file f
Hunk #1 succeeded at 2 (offset 1 line).
Hunk #2 succeeded at 6 with fuzz 1 (offset 1 line)."
  assert_equal "$(tr -d '\n' <f)" 0aBcdxFg
  printf 'a\nb\nc\nd\ne\nff\ng\n' >f
  run "$BIN/patch" -b -i d
  assert_failure 1
  assert_output "patching file f
Hunk #2 FAILED at 5.
1 out of 2 hunks FAILED -- saving rejects to file f.rej"
  assert_equal "$(tr -d '\n' <f)" aBcdeffg
  assert_equal "$(tr -d '\n' <f.orig)" abcdeffg
  assert_equal "$(cat f.rej)" $'--- f\n+++ f\n@@ -5,3 +5,3 @@\n e\n-f\n+F\n g'
}

@test "patch — finds out that it was applied already" {
  two_files
  printf '5c5\n< 5\n---\n> five\n' >d
  "$BIN/patch" -s f d
  cp f done
  run "$BIN/patch" -N -r - f d
  assert_failure 1
  assert_output "patching file f
Reversed (or previously applied) patch detected!  Skipping patch.
1 out of 1 hunk ignored"
  cmp f done
  run "$BIN/patch" -t f d
  assert_success
  cmp f orig
}

@test "patch — -o, -D, -d and --dry-run" {
  two_files
  printf '5c5\n< 5\n---\n> five\n' >d
  run "$BIN/patch" --dry-run f d
  assert_output "checking file f"
  cmp f orig
  mkdir sub
  mv f sub
  run "$BIN/patch" -d sub -o ../out -D NEW f ../d
  assert_success
  assert_output "patching file ../out (read from f)"
  cmp sub/f orig
  assert_equal "$(tr '\n' ' ' <out)" "1 2 3 4 #ifndef NEW 5 #else five #endif 6 7 8 9 "
  run "$BIN/patch" -l sub/f <<X
4,5d3
<     4
< 5
X
  assert_failure 1
}

@test "patch — makes and removes files" {
  cd "$TMP"
  printf -- '--- /dev/null\n+++ b/d/e/f\n@@ -0,0 +1 @@\n+x\n' >make
  printf -- '--- a/d/e/f\n+++ /dev/null\n@@ -1 +0,0 @@\n-x\n' >remove
  run "$BIN/patch" -p1 -i make
  assert_success
  assert_equal "$(cat d/e/f)" x
  run "$BIN/patch" -p1 -i remove
  assert_success
  [ ! -e d ]
  printf -- '--- ../x\n+++ /tmp/x\n@@ -0,0 +1 @@\n+x\n' >bad
  run "$BIN/patch" -p0 -i bad
  assert_failure 1
  [ ! -e ../x ]
}
