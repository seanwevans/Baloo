#!/usr/bin/env bats
load common

@test "ptx — cuts and wraps long contexts" {
  cat >"$TMP/f" <<'EOF'
The quick brown fox jumps over the lazy dog, and then it runs away from here
because nobody told it that dogs are friendly. Another sentence follows!
"Is this one?" (Yes.)  It's the last one
EOF
  # the output of GNU ptx 9.4
  cat >"$TMP/expected" <<'EOF'
     told it that dogs are friendly.   Another sentence follows!    /nobody
                                   "   Is this one?" (Yes.)
                                       It's the last one
   lazy dog, and then it runs/         The quick brown fox jumps over the
                    "Is this one?" (   Yes.)
       /fox jumps over the lazy dog,   and then it runs away from here/
           /nobody told it that dogs   are friendly. Another sentence/
     /the lazy dog, and then it runs   away from here because nobody told/
    /and then it runs away from here   because nobody told it that dogs/
   and then it runs/       The quick   brown fox jumps over the lazy dog,
      /brown fox jumps over the lazy   dog, and then it runs away from/
         because nobody told it that   dogs are friendly. Another/    /here
      are friendly. Another sentence   follows!                  /that dogs
   then it runs/     The quick brown   fox jumps over the lazy dog, and
       /nobody told it that dogs are   friendly. Another sentence follows/
    /lazy dog, and then it runs away   from here because nobody told it/
    /dog, and then it runs away from   here because nobody told it that/
        /over the lazy dog, and then   it runs away from here because/
      /from here because nobody told   it that dogs are friendly. Another/
   it runs/      The quick brown fox   jumps over the lazy dog, and then
                            It's the   last one
     /quick brown fox jumps over the   lazy dog, and then it runs away/
     /it runs away from here because   nobody told it that dogs are/
                            "Is this   one?" (Yes.)
                       It's the last   one
           The quick brown fox jumps   over the lazy dog, and then it/
   lazy dog, and then it/        The   quick brown fox jumps over the
     /over the lazy dog, and then it   runs away from here because nobody/
                                 It'   s the last one
     that dogs are friendly. Another   sentence follows!           /told it
        /here because nobody told it   that dogs are friendly. Another/
      The quick brown fox jumps over   the lazy dog, and then it runs/
                                It's   the last one
        jumps over the lazy dog, and   then it runs away from here/    /fox
                                 "Is   this one?" (Yes.)
      /away from here because nobody   told it that dogs are friendly./
EOF
  "$BIN/ptx" "$TMP/f" >"$TMP/o"
  diff "$TMP/expected" "$TMP/o"
}

@test "ptx — large and several files" {
  for i in {1..60000}; do echo "word some more text about nothing $i, and the end."; done >"$TMP/f"
  # the output of GNU ptx 9.4
  assert_equal "$("$BIN/ptx" "$TMP/f" | head -c 100000000 | cksum)" "1982779574 39674910"
  echo one >"$TMP/f"
  echo two >"$TMP/g"
  run "$BIN/ptx" "$TMP/f" "$TMP/g"
  assert_equal "${#lines[@]}" 2
}

@test "ptx — reports a missing file" {
  run "$BIN/ptx" "$TMP/nofile"
  assert_failure 1
  assert_output --partial "No such file or directory"
}

# a short text, and what GNU ptx 9.4 makes of it
text() {
  cd "$TMP"
  printf 'one two. Three\nfour (five) x_y\n' >f
}

@test "ptx — references" {
  text
  run "$BIN/ptx" -A -w 40 f
  assert_success
  assert_line 'f:2:    Three four (   five) x_y      /.'
  assert_line 'f:1:  four (/          one two. Three'
  run "$BIN/ptx" -r -R -w 30 f
  assert_line '        two.   Three             one'
  assert_line '           (   five) x_y         four'
}

@test "ptx — for roff and TeX" {
  text
  run "$BIN/ptx" -O -M ab -A f
  assert_line '.ab "" "one two. Three four (" "five) x_y" "" "f:2"'
  run "$BIN/ptx" --format=tex f
  assert_line '\xx {}{one two. Three four (five) x\_}{y}{}{}'
  run "$BIN/ptx" -G f out
  assert_output ""
  run cat out
  assert_line '.xx "" "four" "(five) x_y" ""'
}

@test "ptx — words, contexts and marks" {
  text
  printf 'two\nTHREE\n' >words
  run "$BIN/ptx" -f -o words f
  assert_equal "${#lines[@]}" 2
  run "$BIN/ptx" -f -i words f
  assert_equal "${#lines[@]}" 5
  run "$BIN/ptx" -W '[a-z_]+' -S '\n' -F '\x2a' -w 20 f
  assert_line '      *. T   hree'
  assert_line '     five)   x_y     *('
  printf ' \n.' >breaks
  run "$BIN/ptx" -b breaks -g 1 -w 30 f
  assert_line '    /two. Three four (five)/'
}

@test "ptx — mistakes" {
  text
  run "$BIN/ptx" -S 'x*' f
  assert_failure 1
  run "$BIN/ptx" -W 'o[' f
  assert_failure 1
  run "$BIN/ptx" -w 0 f
  assert_failure 1
  run "$BIN/ptx" -i nofile f
  assert_failure 1
  # GNU ptx does not end here
  run "$BIN/ptx" -W '[a-z]*' f
  assert_success
}
