#!/usr/bin/env bats
load common

# crontab, with its table and its mail in $TMP
crontab() {
  HOME="$TMP" MAIL="$TMP/box" LOGNAME=me TZ=UTC PATH="$BIN:$PATH" "$BIN/crontab" "$@"
}

teardown() {
  crontab -r # this ends its process
  rm -rf "$TMP"
}

@test "crontab — installs, lists and removes a table" {
  printf 'V = "a b"  \n# text\n\n@reboot  x\n1-5/2,7 * * JAN mon-fri echo 50\\%%' >"$TMP/t"
  crontab "$TMP/t"
  crontab -l | cmp - "$TMP/t"
  echo '0 0 1 1 * other' | crontab -
  run crontab -l
  assert_output '0 0 1 1 * other'
  crontab -r
  run crontab -l
  assert_failure 1
  assert_output "crontab: there is no crontab"
}

@test "crontab — refuses a table with mistakes and keeps the old one" {
  echo '0 0 1 1 * old' | crontab -
  printf '5 4 * *\n61 * * * * x\n\n* * * * *\n@never x\n5-2 * * * * x\n*/0 * * * * x\n@daily ok\n' >"$TMP/t"
  run crontab "$TMP/t"
  assert_failure 1
  assert_output "crontab: line 1: this is not a valid time
crontab: line 2: this is not a valid time
crontab: line 4: there is no command
crontab: line 5: this is not a valid time
crontab: line 6: this is not a valid time
crontab: line 7: this is not a valid time"
  run crontab "$TMP/nothing"
  assert_failure 1
  run crontab -l
  assert_output '0 0 1 1 * old'
}

@test "crontab — which commands are due" {
  # 1800000000 is Friday, 15 January 2027, 08:00 UTC
  crontab - <<'EOF'
* * * * * every
0 8 * * * at 8
1 8 * * * no
*/5 6-9 * jan fri names
0 8 15 * mon either day
0 8 * * mon no
0 8 */2 * mon no
0 8 14,16 * 5 weekday
@hourly alias
@daily no
@reboot no
EOF
  run crontab -n 1800000000
  assert_success
  assert_output "every
at 8
names
either day
weekday
alias"
}

@test "crontab — edits the table" {
  printf '#!/bin/sh\necho "$TEXT" >>"$1"\n' >"$TMP/ed"
  chmod +x "$TMP/ed"
  export EDITOR="$TMP/ed" VISUAL=
  TEXT='0 0 1 1 * new' crontab -e
  run crontab -l
  assert_output '0 0 1 1 * new'
  run bash -c 'echo n | HOME="$1" TEXT=bad "$2" -e' - "$TMP" "$BIN/crontab"
  assert_failure 1
  assert_line --index 0 "crontab: line 2: this is not a valid time"
  EDITOR=false run crontab -e
  assert_failure 1
  run crontab -l
  assert_output '0 0 1 1 * new'
}

@test "crontab — runs commands and mails their output" {
  # with a table that was there already, it begins with @reboot
  printf 'V = "a b"\nMAILTO=\n@reboot echo no\nMAILTO=me\n@reboot echo "$V" 50\\%% $LOGNAME; cat%%one%%two' >"$TMP/.baloo_crontab"
  crontab -l
  for _ in {1..100}; do
    grep -q '^two' "$TMP/box" 2>/dev/null && break
    sleep 0.1
  done
  grep -qF 'Subject: Cron: echo "$V" 50% $LOGNAME; cat' "$TMP/box"
  run sed '1,/^$/d' "$TMP/box" # the text
  assert_output 'a b 50% me
one
two'
}

@test "crontab — a home that is missing or too long" {
  run bash -c 'echo "0 0 1 1 * x" | HOME="$1" "$2" -' - "$TMP/no" "$BIN/crontab"
  assert_failure 1
  assert_output --partial "No such file or directory"
  run env HOME="$(printf '%05000d' 0)" "$BIN/crontab" -l
  assert_failure 1
  assert_output --partial "HOME is too long"
}
