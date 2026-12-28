#!/usr/bin/env bats
load common

# at, with its jobs and its mail in $TMP
at() {
  HOME="$TMP" MAIL="$TMP/box" TZ="${TZ-UTC}" PATH="$BIN:$PATH" "$BIN/at" "$@"
}

# until the file has the text, or for 10 seconds
wait_for() {
  for _ in {1..100}; do
    grep -q -- "$1" "$2" 2>/dev/null && return 0
    sleep 0.1
  done
  return 1
}

@test "at — runs a script of any length and mails its output" {
  { echo 'echo start'; head -c 90000 /dev/zero | tr '\0' '#'; echo; echo 'echo end $((2 + 3))'; } >"$TMP/cmds"
  run at -f "$TMP/cmds" now
  assert_success
  assert_output --partial "job 1 at "
  wait_for 'end 5' "$TMP/box"
  grep -q '^Subject: Output from your job 1' "$TMP/box"
  grep -q '^start' "$TMP/box"
}

@test "at — keeps the environment, the directory and the umask" {
  mkdir "$TMP/a 'b'"
  cd "$TMP/a 'b'"
  umask 027
  printf 'printf "%%s|" "$V" "$PWD" "$(umask)" >"$HOME/o"; echo . >>"$HOME/o"' | V=$'it\'s\n$x' at -M now
  wait_for '\.$' "$TMP/o"
  assert_equal "$(cat "$TMP/o")" "it's
\$x|$TMP/a 'b'|0027|."
  [ ! -e "$TMP/box" ]
}

@test "at — says when it cannot send mail" {
  echo 'echo text' | HOME="$TMP" MAIL="$TMP/no/box" PATH="$BIN:$PATH" "$BIN/at" now
  wait_for text "$TMP/.baloo_output"
}

@test "at — lists, prints and removes jobs" {
  echo one | at 10:00 2099-01-02
  echo two | at -q c -t 209812312359
  run at -l
  assert_line --partial $'2\tWed Dec 31 23:59:00 2098 c '
  assert_line --index 1 --partial $'1\tFri Jan  2 10:00:00 2099 a '
  run at -l -q c
  assert_equal "${#lines[@]}" 1
  run at -c 1
  assert_line one
  run at -r 1 7
  assert_failure 1
  assert_output "at: there is no job 7"
  run at -l
  assert_equal "${#lines[@]}" 1
  at -r 2
}

@test "at — times" {
  check() { # expected, then the time
    run bash -c 'echo true | HOME="$1" "$2/at" "${@:3}"' - "$TMP" "$BIN" "${@:2}"
    assert_success
    assert_output --partial "$1"
  }
  export TZ=UTC
  check "Jan 24 08:15:00 2099" 0815am Jan 24, 2099
  check "Jan 24 20:15:00 2099" 8 :15pmjan24 2099
  check "Jan  2 00:00:00 2099" 12am 1/2/99
  check "Jan  8 16:00:00 2099" teatime 2099-01-01 + 1 week
  TZ=XYZ-2 check "Jan  1 05:30:00 2099" 3:30 utc 2099-01-01
  for bad in xyz 24:00 13pm '8:15 feb 30' 'now +' 2020-01-01; do
    run bash -c 'echo true | HOME="$1" "$2/at" $3' - "$TMP" "$BIN" "$bad"
    assert_failure 1
  done
  at -r $(at -l | cut -f 1)
}
