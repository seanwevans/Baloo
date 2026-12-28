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
