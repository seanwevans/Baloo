#!/usr/bin/env bats
load common

@test "nohup — leaves redirected output alone" {
  cd "$TMP"
  run bash -c "'$BIN/nohup' echo hi >log 2>/dev/null; cat log"
  assert_output "hi"
  [ ! -e nohup.out ]
}

@test "nohup — sends terminal output to nohup.out" {
  cd "$TMP"
  run python3 -c "import pty; pty.spawn(['$BIN/nohup', 'echo', 'nohup_ok'])"
  assert_equal "$(cat nohup.out)" "nohup_ok"
}

@test "nohup — exits 127 for a missing command" {
  run -127 "$BIN/nohup" nosuchcommand
}
