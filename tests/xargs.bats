#!/usr/bin/env bats
load common

@test "xargs — quotes and backslashes" {
  run "$BIN/xargs" -n1 echo <<<$'a "b  c" d\\ e \'x "y\' ""'
  assert_output $'a\nb  c\nd e\nx "y'
  run "$BIN/xargs" <<<'a "b'
  assert_failure 1
}

@test "xargs — -I replaces in every argument, for each line" {
  run "$BIN/xargs" -I{} echo '<{}>' 'x{}y{}' <<<$'  a b \n\nc'
  assert_output $'<a b > xa b ya b \n<c> xcyc'
  run "$BIN/xargs" -i echo '{}!' <<<a
  assert_output 'a!'
}

@test "xargs — -L counts lines" {
  run "$BIN/xargs" -L 2 echo - <<<$'a b\n\nc \nd\ne'
  assert_output $'- a b c d\n- e'
}

@test "xargs — -d and -0 take everything literally" {
  run bash -c "printf 'a\"b:c d:' | '$BIN/xargs' -d: -n1 echo"
  assert_output $'a"b\nc d'
  run bash -c "printf 'a\\0\\0b' | '$BIN/xargs' -0 -n1 echo _"
  assert_output $'_ a\n_ \n_ b'
  run "$BIN/xargs" -d '\n' -n1 <<<$'a b\nc'
  assert_output $'a b\nc'
}

@test "xargs — -x stops when the arguments do not fit" {
  run bash -c "echo aa bb cc | '$BIN/xargs' -x -n 3 -s 12 echo"
  assert_failure 1
  run bash -c "echo aa bb cc | '$BIN/xargs' -n 3 -s 12 echo"
  assert_output $'aa bb\ncc'
}

@test "xargs — exit status" {
  run bash -c "echo 126 3 | '$BIN/xargs' -n1 sh -c 'exit \$0'"
  assert_failure 123
  run bash -c "echo 255 3 | '$BIN/xargs' -n1 sh -c 'echo \$0; exit \$0'"
  assert_failure 124
  refute_line 3
  run -127 bash -c "echo a | '$BIN/xargs' /nonexistent/x"
  run bash -c "echo a | '$BIN/xargs' /etc"
  assert_failure 126
}

@test "xargs — -P runs at the same time, and long options" {
  run bash -c "echo a b c | '$BIN/xargs' --max-procs=3 --process-slot-var=V --max-args 1 sh -c 'echo \$V; sleep 0.3' | sort"
  assert_output $'0\n1\n2'
}
