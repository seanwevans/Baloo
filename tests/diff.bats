#!/usr/bin/env bats
load common

@test "diff — finds a change after 200000 lines" {
  seq 250000 >"$TMP/a"
  { seq 249999; echo x; } >"$TMP/b"
  run "$BIN/diff" "$TMP/a" "$TMP/b"
  assert_failure 1
  assert_output $'250000c250000\n< 250000\n---\n> x'
}

@test "diff — copes with many repeated lines" {
  yes '' | head -n 100000 >"$TMP/a"
  { echo a; yes '' | head -n 90000; echo b; } >"$TMP/b"
  run timeout 10 "$BIN/diff" -q "$TMP/a" "$TMP/b"
  assert_failure 1
}

@test "diff — marks a missing newline" {
  printf 'a\nb' >"$TMP/a"
  printf 'a\nb\n' >"$TMP/b"
  run "$BIN/diff" "$TMP/a" "$TMP/b"
  assert_failure 1
  assert_output $'2c2\n< b\n\\ No newline at end of file\n---\n> b'
}

@test "diff — errors win over differences" {
  mkdir "$TMP/x" "$TMP/y"
  ln -s nowhere "$TMP/x/a"
  ln -s nowhere "$TMP/y/a"
  echo 1 >"$TMP/x/b"
  echo 2 >"$TMP/y/b"
  run "$BIN/diff" "$TMP/x" "$TMP/y"
  assert_failure 2
  assert_line "diff $TMP/x/b $TMP/y/b"
}

@test "diff — goes into subdirectories only with -r" {
  mkdir -p "$TMP/x/s" "$TMP/y/s"
  echo 1 >"$TMP/x/s/f"
  run "$BIN/diff" "$TMP/x" "$TMP/y"
  assert_success
  assert_output "Common subdirectories: $TMP/x/s and $TMP/y/s"
  run "$BIN/diff" -r "$TMP/x" "$TMP/y"
  assert_failure 1
  assert_output "Only in $TMP/x/s: f"
}

@test "diff — takes the file of the same name in a directory" {
  mkdir "$TMP/x"
  echo 1 >"$TMP/f"
  echo 1 >"$TMP/x/f"
  run "$BIN/diff" "$TMP/f" "$TMP/x"
  assert_success
}

# two short files with all three kinds of changes
two_files() {
  printf '1\n2\n3\n4\n5\n6\n7\n8\n9\n' > "$TMP/a"
  printf '1\n2\n.\nx\n5\n6\n8\n9\nend\n' > "$TMP/b"
}

@test "diff — -c and -C show lines of context" {
  two_files
  run "$BIN/diff" -c --label A --label B "$TMP/a" "$TMP/b"
  [ "$status" -eq 1 ]
  [ "$output" = "*** A
--- B
***************
*** 1,9 ****
  1
  2
! 3
! 4
  5
  6
- 7
  8
  9
--- 1,9 ----
  1
  2
! .
! x
  5
  6
  8
  9
+ end" ]
  run "$BIN/diff" -C 0 -LA -LB "$TMP/a" "$TMP/b"
  [ "${lines[3]}" = "*** 3,4 ****" ]
  [ "${lines[6]}" = "--- 3,4 ----" ]
}

@test "diff — the time of a file is shown" {
  two_files
  touch -d '2024-02-03 04:05:06.5 UTC' "$TMP/a" "$TMP/b"
  TZ=UTC run "$BIN/diff" -c "$TMP/a" "$TMP/b"
  [ "${lines[0]}" = "*** $TMP/a	Sat Feb  3 04:05:06 2024" ]
  TZ=EST5 run "$BIN/diff" -u "$TMP/a" "$TMP/b"
  [ "${lines[1]}" = "+++ $TMP/b	2024-02-02 23:05:06.500000000 -0500" ]
}

@test "diff — -e, -f and -n write commands" {
  two_files
  run "$BIN/diff" -e "$TMP/a" "$TMP/b"
  [ "$output" = "9a
end
.
7d
3,4c
..
.
s/.//
a
x
." ]
  run "$BIN/diff" -f "$TMP/a" "$TMP/b"
  [ "$output" = "c3 4
.
x
.
d7
a9
end
." ]
  run "$BIN/diff" -n "$TMP/a" "$TMP/b"
  [ "$output" = "d3 2
a4 2
.
x
d7 1
a9 1
end" ]
  run "$BIN/diff" -e -c "$TMP/a" "$TMP/b"
  [ "$status" -eq 2 ]
}

@test "diff — -y and -D show both files" {
  two_files
  run "$BIN/diff" -y -W 20 "$TMP/a" "$TMP/b"
  [ "$output" = "1	1
2	2
3     |	.
4     |	x
5	5
6	6
7     <
8	8
9	9
      >	end" ]
  run "$BIN/diff" -D NEW "$TMP/a" "$TMP/b"
  [ "$output" = "1
2
#ifndef NEW
3
4
#else /* NEW */
.
x
#endif /* NEW */
5
6
#ifndef NEW
7
#endif /* ! NEW */
8
9
#ifdef NEW
end
#endif /* NEW */" ]
}

@test "diff — white space, case and empty lines can be ignored" {
  printf 'a  b\nEnd\n' > "$TMP/a"
  printf 'a b \nEnd\n' > "$TMP/b"
  run "$BIN/diff" -b "$TMP/a" "$TMP/b"
  [ "$status" -eq 0 ]
  run "$BIN/diff" -Z "$TMP/a" "$TMP/b"
  [ "$status" -eq 1 ]
  printf 'ab\n\nend\n' > "$TMP/b"
  run "$BIN/diff" -w -i -B "$TMP/a" "$TMP/b"
  [ "$status" -eq 0 ]
  run "$BIN/diff" -w -i "$TMP/a" "$TMP/b"
  [ "$output" = "1a2
> " ]
  run "$BIN/diff" -I '^[aE]' -I '^e' -B "$TMP/a" "$TMP/b"
  [ "$status" -eq 0 ]
}

@test "diff — missing files, and names to leave out" {
  mkdir "$TMP/x" "$TMP/y"
  echo 1 > "$TMP/x/f"; echo 2 > "$TMP/x/g.o"; echo same > "$TMP/x/s"; echo same > "$TMP/y/s"
  cd "$TMP"
  run "$BIN/diff" -N -s -x '*.o' x y
  [ "$status" -eq 1 ]
  [ "$output" = "diff -N -s -x '*.o' x/f y/f
1d0
< 1
Files x/s and y/s are identical" ]
  run "$BIN/diff" -S g x y
  [ "$output" = "Only in x: g.o" ]
}

@test "diff — binary files and functions" {
  printf 'a\0b\n' > "$TMP/a"; printf 'a\0c\n' > "$TMP/b"
  cd "$TMP"
  run "$BIN/diff" a b
  [ "$status" -eq 1 ]
  [ "$output" = "Binary files a and b differ" ]
  printf 'int f(void)\n{\n1\n2\n3\n4\n}\n' > a; sed s/4/5/ a > b
  run "$BIN/diff" -U 1 -p -L A -L B a b
  [ "${lines[2]}" = "@@ -5,3 +5,3 @@ int f(void)" ]
}
