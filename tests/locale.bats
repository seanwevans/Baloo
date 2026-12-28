#!/usr/bin/env bats
load common

@test "locale — shows the defaults" {
  run env -i "$BIN/locale"
  assert_success
  assert_line "LANG="
  assert_line 'LC_CTYPE="POSIX"'
  assert_line 'LC_MESSAGES="POSIX"'
  assert_line "LC_ALL="
}

@test "locale — shows what follows from LANG and LC_ALL" {
  run env -i LANG=fr LC_TIME=C "$BIN/locale"
  assert_line "LANG=fr"
  assert_line 'LC_CTYPE="fr"'
  assert_line "LC_TIME=C"
  run env -i LANG=fr LC_TIME=C LC_ALL=de "$BIN/locale"
  assert_line 'LC_TIME="de"'
  assert_line "LC_ALL=de"
}
