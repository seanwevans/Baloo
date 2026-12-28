#!/usr/bin/env bats
load common

@test "pr — large files" {
  seq 400000 >"$TMP/f"
  assert_equal "$("$BIN/pr" -t "$TMP/f" | cksum)" "$(cksum <"$TMP/f")"
}

@test "pr — goes on after a missing file" {
  echo text >"$TMP/f"
  run "$BIN/pr" -t "$TMP/nofile" "$TMP/f"
  assert_failure 1
  assert_output --partial "nofile: No such file or directory"
  assert_line text
}

@test "pr — reports a write error" {
  echo text >"$TMP/f"
  run bash -c "'$BIN/pr' '$TMP/f' >/dev/full"
  assert_failure 1
}

@test "pr — header, body and trailer" {
  seq 3 >"$TMP/f"
  touch -d '2020-01-02 03:04 UTC' "$TMP/f"
  cd "$TMP"
  TZ=UTC run "$BIN/pr" -l 12 -h title -w 50 f
  assert_success
  assert_equal "$(TZ=UTC "$BIN/pr" -l 12 -h title -w 50 f | tr '\n' '$')" \
    '$$2020-01-02 03:04           title            Page 1$$$1$2$$$$$$$$2020-01-02 03:04           title            Page 2$$$3$$$$$$$'
  assert_equal "$(TZ=XYZ-2 "$BIN/pr" -F -D '%a %e %b %R %Z' f | tr '\n\f' '$F')" \
    '$$Thu  2 Jan 05:04 XYZ                      f                       Page 1$$$1$2$3$F'
}

@test "pr — columns down and across" {
  seq 7 >"$TMP/f"
  run "$BIN/pr" -t -3 -w 30 "$TMP/f"
  assert_output $'1\t  4\t    6\n2\t  5\t    7\n3'
  run "$BIN/pr" -t -a --columns=3 -s: "$TMP/f"
  assert_output $'1:2:3\n4:5:6\n7'
  run "$BIN/pr" -t -3 -n:2 -s, "$TMP/f"
  assert_output $' 1:1, 4:4, 6:6\n 2:2, 5:5, 7:7\n 3:3'
  run "$BIN/pr" -t -2 -s "$TMP/f"
  assert_output $'1\t5\n2\t6\n3\t7\n4'
}

@test "pr — files next to each other" {
  cd "$TMP"
  seq 3 >a
  printf 'one\na longer line\n' >b
  run "$BIN/pr" -m -t -w 21 -S'|' a b
  assert_output $'1\t  |one\n2\t  |a longer l\n3\t  |'
  run "$BIN/pr" -mtJ a nofile b
  assert_failure 1
  assert_line --partial "nofile: No such file or directory"
  assert_line $'2\ta longer line'
}

@test "pr — line numbers, page ranges and form feeds" {
  seq 9 >"$TMP/f"
  run "$BIN/pr" -t -n +2:3 -l 2 "$TMP/f"
  assert_output $'    3\t3\n    4\t4\n    5\t5\n    6\t6'
  run "$BIN/pr" -t -n,1 -N 9 --pages=5 -l 2 "$TMP/f"
  assert_output '9,9'
  printf 'a\fb\n\f\nc\n' >"$TMP/g"
  assert_equal "$("$BIN/pr" -t "$TMP/g" | tr '\n\f' '$F')" 'a$Fb$Fc$'
  assert_equal "$("$BIN/pr" -T "$TMP/g" | tr '\n\f' '$F')" 'a$b$c$'
  run "$BIN/pr" +9 "$TMP/f"
  assert_output --partial "starting page number 9 exceeds page count 1"
}

@test "pr — characters, tabs and margins" {
  printf 'a\tb\001\351\n        c\n' >"$TMP/f"
  run "$BIN/pr" -t -c -e4 -o 2 "$TMP/f"
  assert_output $'  a   b^A\\351\n          c'
  run "$BIN/pr" -t -v -i+4 "$TMP/f"
  assert_output $'a\tb\\001\\351\n++c'
  run "$BIN/pr" -t -d -W 3 "$TMP/f"
  assert_output --partial $'\n\n   '
  run "$BIN/pr" -5 -w 4 "$TMP/f"
  assert_failure 1
  assert_output "pr: page width too narrow"
}
