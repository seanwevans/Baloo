#!/usr/bin/env bats
load common

@test "split — reports write errors" {
  cd "$TMP"
  ln -s /dev/full xaa
  run "$BIN/split" -b 5 <<<"some text"
  assert_failure 1
  assert_output --partial "No space left on device"
}

@test "split — does not write over its input" {
  cd "$TMP"
  seq 10 >xaa
  run "$BIN/split" -l 5 xaa
  assert_failure 1
  assert_equal "$(cat xaa)" "$(seq 10)"
}

@test "split — bad values" {
  cd "$TMP"
  echo text >f
  run "$BIN/split" -n 0 f
  assert_failure 1
  run "$BIN/split" f "$(printf 'a%.0s' {1..60000})"
  assert_failure 1
  run "$BIN/split" -b
  assert_failure 1
}

@test "split — sizes and digits" {
  cd "$TMP"
  head -c 5000 /dev/zero >f
  run "$BIN/split" -d -b 2K f p
  assert_success
  assert_equal "$(wc -c p00 p01 p02 | awk '{print $1}' | paste -sd,)" 2048,2048,904,5000
}

@test "split — -n honors stdin offset, block boundaries and remainder" {
  cd "$TMP"
  head -c 524299 /dev/urandom >f
  run bash -c 'head -c 7 >/dev/null; "$1" -n 3' _ "$BIN/split" <f
  assert_success
  assert_equal "$(wc -c <xaa)" 174764
  cat xaa xab xac >actual
  tail -c +8 f >expected
  cmp actual expected
  run "$BIN/split" -n 7 f y
  assert_success
  assert_equal "$(wc -c <yag)" 74905
  cat ya? >actual
  cmp actual f
}

@test "split — -n creates empty pieces and puts pipe remainder last" {
  cd "$TMP"
  run bash -c 'printf xy | "$1" -n 3' _ "$BIN/split"
  assert_success
  [ -f xaa ] && [ ! -s xaa ]
  [ -f xab ] && [ ! -s xab ]
  assert_equal "$(cat xac)" xy
}
