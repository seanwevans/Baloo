#!/usr/bin/env bats
load common

@test "m4 — many macros and long texts" {
  {
    for i in {1..2000}; do echo "define(\`name$i', \`value$i')dnl"; done
    echo "define(\`long', \`$(printf 'z%.0s' {1..5000})')dnl"
    for i in {1..2000}; do echo "name$i and some more text for a large file"; done
    echo long
  } >"$TMP/f"
  "$BIN/m4" "$TMP/f" >"$TMP/o"
  assert_equal "$(wc -l <"$TMP/o")" 2001
  assert_equal "$(sed -n 1999p "$TMP/o")" "value1999 and some more text for a large file"
  assert_equal "$(tail -n1 "$TMP/o" | wc -c)" 5001
}

@test "m4 — reports errors" {
  echo text >"$TMP/f"
  run "$BIN/m4" "$TMP/nofile" "$TMP/f"
  assert_failure 1
  assert_output --partial "nofile: No such file or directory"
  assert_line text
  run bash -c "'$BIN/m4' - <'$TMP/f' >/dev/full"
  assert_failure 1
}

@test "m4 — arguments and recursion" {
  cat >"$TMP/f" <<'EOF'
define(`f', ``$0'|$1|$2|$#|$*|$@')dnl
f f(a, `b, c')
define(`fact', `ifelse($1, 0, 1, `eval($1 * fact(decr($1)))')')fact(10)
define(`loop', `ifelse($1, 0, done, `loop(decr($1))')')loop(50000)
define(`greet', `hello $1')define(`who', world)greet(who) greet(`who') `greet(who)'
define(`ten', `$10')ten(1,2,3,4,5,6,7,8,9,x) shift(a, b, c)
EOF
  run "$BIN/m4" "$TMP/f"
  assert_success
  assert_line --index 0 'f|||0|| f|a|b, c|2|a,b, c|a,b, c'
  assert_line 3628800
  assert_line done
  assert_line 'hello world hello world greet(who)'
  assert_line 'x b,c'
}

@test "m4 — builtins" {
  cat >"$TMP/f" <<'EOF'
eval(2 ** 3 ** 2) eval(-7 / 2) eval(1 || 1 / 0) eval(255, 16, 4) eval(1 << 31) eval(0x1F & ~3)
len(abc) index(abcabc, ca) substr(abcdef, 2, 3) translit(hello, a-y, b-z) incr(41) decr(0)
pushdef(`p', 1)pushdef(`p', 2)p popdef(`p')p popdef(`p')p ifdef(`p', yes, no)
define(`l', defn(`len'))l(abcd) changequote([, ])[p `q'] changequote changecom(/*, */)/* len(a) */ # len(a)
divert(2)two
divert(1)one
divert(-1)nothing
divert(0)undivert(2)zero
syscmd(`echo hi; exit 3')sysval esyscmd(`echo out')m4wrap(`last
')dnl
EOF
  run "$BIN/m4" "$TMP/f"
  assert_success
  assert_output "$(printf '%s\n' '512 -3 1 00ff -2147483648 28' '3 2 cde ifmmp 42 -1' '2 1 p no' \
    "4 p \`q'  /* len(a) */ # 1" two zero hi '3 out' last one)"
}

@test "m4 — options and included files" {
  mkdir "$TMP/d"
  echo 'define(`x'"', in __file__)dnl" >"$TMP/d/lib"
  echo 'include(`lib'"')x A B len(abc)" >"$TMP/f"
  run "$BIN/m4" -I "$TMP/d" -DA=1 -D B -U len "$TMP/f"
  assert_success
  assert_output "in $TMP/d/lib 1  len(abc)"
  echo 'include(`nofile'"')x" >"$TMP/f"
  run "$BIN/m4" "$TMP/f"
  assert_failure 1
  assert_output --partial "No such file or directory"
}

@test "m4 — errors and exit status" {
  echo 'len(abc' >"$TMP/f"
  run "$BIN/m4" "$TMP/f"
  assert_failure 1
  assert_output --partial "f:1: ERROR: end of file in argument list"
  echo 'm4exit(3)' >"$TMP/f"
  run "$BIN/m4" "$TMP/f"
  assert_failure 3
  echo 'eval(1 / 0)ok' >"$TMP/f"
  run "$BIN/m4" "$TMP/f"
  assert_success
  assert_output --partial "divide by zero"
  assert_output --partial "ok"
}

@test "m4: format" {
    cat > "$TMP/in" <<'EOF'
format(`[%d|%5d|%-5d|%05d|%x|%#o|%c]', 1, -2, 3, 4, 255, 8, 65)
format(`[%s|%5s|%-5s|%.2s|%%]', abc, abc, abc, abc)
format(`[%.2f|%10.3e|%g|%*d]', 1.5, 12345.678, 0.0001, 4, 7)
EOF
    run "$BIN/m4" "$TMP/in"
    [ "$status" -eq 0 ]
    [ "${lines[0]}" = "[1|   -2|3    |00004|ff|010|A]" ]
    [ "${lines[1]}" = "[abc|  abc|abc  |ab|%]" ]
    [ "${lines[2]}" = "[1.50| 1.235e+04|0.0001|   7]" ]
}

@test "m4: regexp and patsubst" {
    cat > "$TMP/in" <<'EOF'
regexp(`GNUs not Unix', `\<[a-z]\w+') regexp(`abc', `x')
regexp(`GNUs not Unix', `\w\(\w+\)$', `*** \& *** \1 ***')
patsubst(`GNUs not Unix', `\w+', `(\&)')
patsubst(`one
two', `^', `> ')
patsubst(`GNUs not Unix', `[A-Z][a-z]+')
EOF
    run "$BIN/m4" "$TMP/in"
    [ "$status" -eq 0 ]
    [ "${lines[0]}" = "5 -1" ]
    [ "${lines[1]}" = "*** Unix *** nix ***" ]
    [ "${lines[2]}" = "(GNUs) (not) (Unix)" ]
    [ "${lines[3]}" = "> one" ]
    [ "${lines[4]}" = "> two" ]
    [ "${lines[5]}" = "GN not " ]
}

@test "m4: definitions are frozen and loaded again" {
    cat > "$TMP/f" <<'EOF'
define(`a',`one $1')pushdef(`a',`two $1')define(`l',defn(`len'))dnl
changequote([,])divert(3)kept
EOF
    "$BIN/m4" -F "$TMP/state" "$TMP/f"
    grep -q '^V1$' "$TMP/state"
    printf 'divert(0)a(x) popdef([a])a(y) l([abc])\n' > "$TMP/in"
    run "$BIN/m4" -R "$TMP/state" "$TMP/in"
    [ "$status" -eq 0 ]
    [ "$output" = "$(printf 'two x one y 3\nkept')" ]
    echo V9 > "$TMP/state"
    run "$BIN/m4" -R "$TMP/state" "$TMP/in"
    [ "$status" -eq 63 ]
}

@test "m4: traces" {
    cat > "$TMP/in" <<'EOF'
define(`f',`<$1>')f(`a', 2)f
EOF
    cat > "$TMP/want" <<'EOF'
m4trace:in:1: -1- f(`a', `2') -> `<a>'
m4trace:in:1: -1- f -> `<>'
EOF
    cd "$TMP"
    run "$BIN/m4" -daeqfl -t f -o log in
    [ "$status" -eq 0 ]
    [ "$output" = "<a><>" ]
    cmp log want
    cat > in <<'EOF'
debugmode(`c')traceon(`len')len(ab)
EOF
    run "$BIN/m4" in
    [ "${lines[0]}" = "m4trace: -1- len ..." ]
    [ "${lines[1]}" = "m4trace: -1- len -> ???" ]
    [ "${lines[2]}" = "m4trace: -1- len(...)" ]
}

@test "m4: #line lines, limits and errors" {
    printf 'a\ndefine(`x'"'"',`1\n2'"'"')dnl\nx\nb\n' > "$TMP/in"
    cd "$TMP"
    run "$BIN/m4" -s in
    [ "$output" = "$(printf '#line 1 "in"\na\n#line 4\n1\n#line 4\n2\nb')" ]
    echo 'define(`r'"'"',`r(r)'"'"')r' > in
    run "$BIN/m4" -L 20 in
    [ "$status" -eq 1 ]
    [[ "$output" == *"recursion limit of 20 exceeded"* ]]
    echo 'len(a,b)c' > in
    run "$BIN/m4" -E in
    [ "$status" -eq 1 ]
    [ "${lines[1]}" = "1c" ]
    run "$BIN/m4" -EE in
    [ "$status" -eq 1 ]
    [ "${#lines[@]}" -eq 1 ]
    run "$BIN/m4" -Q in
    [ "$status" -eq 0 ]
    [ "$output" = "1c" ]
}

@test "m4: -G takes the GNU extensions away" {
    echo 'define(`f'"'"',`$11'"'"')f(a) format(b) unix.' > "$TMP/in"
    run "$BIN/m4" -G "$TMP/in"
    [ "$status" -eq 0 ]
    [ "$output" = "a1 format(b) ." ]
}

@test "m4: runs Autoconf" {
    command -v autoconf > /dev/null || skip "no autoconf"
    cd "$TMP"
    printf 'AC_INIT([demo],[1.0])\nAC_PROG_CC\nAC_CONFIG_FILES([Makefile])\nAC_OUTPUT\n' > configure.ac
    M4="$BIN/m4" autoconf -o configure
    grep -q "PACKAGE_VERSION='1.0'" configure
    sh -n configure
}
