load common

@test "dircolors — the built-in colors" {
  run env -u COLORTERM TERM=xterm "$BIN/dircolors" -b
  assert_success
  assert_line --partial "LS_COLORS='rs=0:di=01;34:ln=01;36:"
  assert_line --partial ":*.tar=01;31:"
  assert_line "export LS_COLORS"
  run env -u COLORTERM TERM=dumb "$BIN/dircolors" -b
  assert_output "LS_COLORS='';
export LS_COLORS"
}

@test "dircolors — the shell decides the form" {
  run env -u COLORTERM TERM=dumb SHELL=/bin/tcsh "$BIN/dircolors"
  assert_output "setenv LS_COLORS ''"
  run env -u COLORTERM TERM=dumb SHELL=/bin/tcsh "$BIN/dircolors" --sh
  assert_line "export LS_COLORS"
}

@test "dircolors — -p prints a database that gives the same" {
  "$BIN/dircolors" -p >"$TMP/db"
  TERM=xterm "$BIN/dircolors" -b "$TMP/db" >"$TMP/one"
  TERM=xterm "$BIN/dircolors" -b >"$TMP/two"
  cmp "$TMP/one" "$TMP/two"
}

@test "dircolors — reads a database" {
  cat >"$TMP/db" <<'EOF'
# for all
FILE 00
TERM other
DIR 01;31
TERM vt[0-9]*
TERM last
link 36   # comment
.a=b 1:2
*it's 33
EOF
  run env -u COLORTERM TERM=vt100 "$BIN/dircolors" -b "$TMP/db"
  assert_success
  assert_output "LS_COLORS='fi=00:ln=36:*.a\\=b=1\\:2:*it'\\''s=33:';
export LS_COLORS"
  run env -u COLORTERM TERM=vtx "$BIN/dircolors" -b - <"$TMP/db"
  assert_line "LS_COLORS='fi=00:';"
  run env -u COLORTERM TERM=other "$BIN/dircolors" --print-ls-colors "$TMP/db"
  assert_output $'\e[00mfi\t00\e[0m\n\e[01;31mdi\t01;31\e[0m'
}

@test "dircolors — reports mistakes with their line" {
  printf 'TERM *\nDIR\nBOGUS 1\n' >"$TMP/db"
  run "$BIN/dircolors" -b "$TMP/db"
  assert_failure 1
  assert_line "dircolors: $TMP/db:2: invalid line;  missing second token"
  assert_line "dircolors: $TMP/db:3: unrecognized keyword BOGUS"
  run "$BIN/dircolors" -p -c
  assert_failure 1
}
