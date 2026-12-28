#!/usr/bin/env bats
load common

@test "seq — long formats" {
  long="$(printf 'a%.0s' {1..70000})"
  assert_equal "$("$BIN/seq" -f "$long%g" 1 2 | wc -c)" 140004
}
