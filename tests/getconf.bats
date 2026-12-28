#!/usr/bin/env bats
load common

@test "getconf — agrees with the system's" {
  command -v getconf >/dev/null || skip "nothing to compare with"
  local n
  for n in PAGESIZE LONG_BIT OPEN_MAX CHILD_MAX ARG_MAX INT_MIN ULONG_MAX CLK_TCK PATH \
      _NPROCESSORS_ONLN _PHYS_PAGES _POSIX_VERSION; do
    assert_equal "$n $("$BIN/getconf" "$n")" "$n $(getconf "$n")"
  done
  for n in NAME_MAX PATH_MAX PIPE_BUF; do
    assert_equal "$n $("$BIN/getconf" "$n" /)" "$n $(getconf "$n" /)"
  done
}

@test "getconf — prints nothing but the value" {
  run bash -c "'$BIN/getconf' PAGESIZE | od -An -c | tr -d ' '"
  assert_output '4096\n'
}

@test "getconf — unknown names exit 2" {
  run "$BIN/getconf" NO_SUCH_NAME
  assert_failure 2
}
