# Shared setup for the per-utility test files: `load common` at the top gives a
# test $BIN (the built utilities) and $TMP (its own scratch directory).

if [ -e "${BATS_TEST_DIRNAME}/test_helper/bats-support/load.bash" ]; then
  load 'test_helper/bats-support/load'
else
  bats_load_library bats-support
fi

if [ -e "${BATS_TEST_DIRNAME}/test_helper/bats-assert/load.bash" ]; then
  load 'test_helper/bats-assert/load'
else
  bats_load_library bats-assert
fi

bats_require_minimum_version 1.5.0      # for `run -N`, which checks the status

# bats creates and removes this directory itself. Never `rm -rf "$TMP"` here:
# if setup fails early, $TMP can still be the value inherited from the caller.
setup() {
  TMP="$BATS_TEST_TMPDIR"
  BIN="${BATS_TEST_DIRNAME}/../bin"
}
