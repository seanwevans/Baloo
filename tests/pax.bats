#!/usr/bin/env bats
load common

@test "pax — tar extracts what pax writes" {
  cd "$TMP"
  long="$(printf 'd%.0s' {1..90})"
  mkdir -p "t/$long" out
  head -c 3000000 /dev/urandom >t/big
  echo text >"t/$long/file"
  ln -s big t/link
  chmod 640 t/big
  run "$BIN/pax" -wf a.tar t
  assert_success
  tar -xf a.tar -C out
  diff -r t out/t
  assert_equal "$(readlink out/t/link)" big
  assert_equal "$(stat -c %a out/t/big)" 640
  assert_equal "$("$BIN/pax" -f a.tar)" "$(tar -tf a.tar)"
}

@test "pax — lists long names" {
  cd "$TMP"
  touch "$(printf 'n%.0s' {1..150})"
  for f in gnu pax; do
    tar --format=$f -cf "$f.tar" n*
    run "$BIN/pax" -f "$f.tar"
    assert_success
    assert_output "$(ls -d nnn*)"
  done
}

@test "pax — reports errors" {
  cd "$TMP"
  echo text >f
  run bash -c "'$BIN/pax' -w nofile f >a.tar"
  assert_failure 1
  assert_output --partial "nofile: No such file or directory"
  assert_equal "$(tar -tf a.tar)" f
  run "$BIN/pax" -f f
  assert_failure 1
  run "$BIN/pax" -r
  assert_failure 1
  run bash -c "'$BIN/pax' -w f >/dev/full"
  assert_failure 1
}

@test "pax — reads names from standard input" {
  cd "$TMP"
  touch a b
  assert_equal "$(printf 'a\nb\n' | "$BIN/pax" -w | tar -t)" $'a\nb'
}
