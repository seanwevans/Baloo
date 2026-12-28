#!/usr/bin/env bats
load common

# lp, with a file as the printer
lp() {
  HOME="$TMP" MAIL="$TMP/box" LOGNAME=me PATH="$BIN:$PATH" "$BIN/lp" -d "$TMP/printer" "$@"
}

wait_for() {
  for _ in {1..100}; do
    grep -q -- "$1" "$2" 2>/dev/null && return 0
    sleep 0.1
  done
  return 1
}

@test "lp — prints files and standard input, as often as asked" {
  : >"$TMP/printer"
  echo one >"$TMP/1"
  echo three >"$TMP/2"
  run bash -c 'echo two | HOME="$1" "$2/lp" -d "$1/printer" -n 2 "$1/1" - "$1/2"' - "$TMP" "$BIN"
  assert_success
  assert_output "request id is printer-1 (3 file(s))"
  wait_for "three" "$TMP/printer"
  sleep 0.2
  assert_equal "$(cat "$TMP/printer")" $'one\ntwo\nthree\none\ntwo\nthree'
  run lp -s "$TMP/1"
  assert_success
  assert_output ""
}

@test "lp — requests wait for the printer, and can be removed" {
  : >"$TMP/printer"
  exec 8>>"$TMP/printer"
  flock 8
  echo first | lp
  echo second | lp -m -t 'my title'
  echo third | lp
  [ ! -s "$TMP/printer" ]
  rm "$TMP/.baloo_lp/printer-1"
  flock -u 8
  wait_for third "$TMP/printer"
  wait_for 'printer-2 is printed: my title' "$TMP/box"
  assert_equal "$(sort "$TMP/printer")" $'second\nthird'
  assert_equal "$(ls "$TMP/.baloo_lp")" ""
}

@test "lp — a banner" {
  : >"$TMP/printer"
  echo text | TZ=UTC lp -o banner -t "The title"
  wait_for text "$TMP/printer"
  grep -q 'Title:  The title$' "$TMP/printer"
  grep -q 'User:   me$' "$TMP/printer"
}

@test "lp — mistakes" {
  : >"$TMP/printer"
  run lp "$TMP/printer" "$TMP/nofile"
  assert_failure 1
  assert_output --partial "nofile: No such file or directory"
  assert_equal "$(ls "$TMP/.baloo_lp")" ""
  run lp -n 0 "$TMP/printer"
  assert_failure 1
  run lp -o sides=2 "$TMP/printer"
  assert_failure 1
  run env HOME="$TMP" LPDEST=no-such-printer "$BIN/lp" "$TMP/printer"
  assert_failure 1
  assert_output "lp: /dev/no-such-printer: No such file or directory"
}
