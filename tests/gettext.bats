#!/usr/bin/env bats
load common

@test "gettext — large catalogs and countries" {
  mkdir -p "$TMP/de/LC_MESSAGES"
  python3 - "$TMP/de/LC_MESSAGES/x.mo" <<'EOF'
import struct, sys
d = sorted((b"message %d" % i, b"Nachricht %d" % i) for i in range(40000))
n = len(d)
p = 28 + 16 * n
rows = []
blob = []
for k in (0, 1):
    for e in d:
        rows.append(struct.pack("<2I", len(e[k]), p))
        blob.append(e[k] + b"\0")
        p += len(e[k]) + 1
h = struct.pack("<7I", 0x950412de, 0, n, 28, 28 + 8 * n, 0, 0)
open(sys.argv[1], "wb").write(h + b"".join(rows) + b"".join(blob))
EOF
  export TEXTDOMAINDIR="$TMP"
  run env LC_ALL=de_DE.UTF-8 "$BIN/gettext" x "message 39999"
  assert_output "Nachricht 39999"
  head -c 400000 "$TMP/de/LC_MESSAGES/x.mo" >"$TMP/de/LC_MESSAGES/y.mo"
  run env LC_ALL=de "$BIN/gettext" y "message 39999"
  assert_success
  assert_output "message 39999"
}

@test "gettext — long domains" {
  run env LC_ALL=de "$BIN/gettext" "$(printf 'a%.0s' {1..60000})" text
  assert_success
  assert_output text
  run "$BIN/gettext" -d
  assert_failure
  [ "$status" -lt 128 ]
}

@test "gettext — options" {
  mkdir -p "$TMP/de/LC_MESSAGES"
  printf 'msgid "a\\tb"\nmsgstr "c"\n\nmsgid "x"\nmsgstr "y"\n\nmsgctxt "k"\nmsgid "x"\nmsgstr "z"\n' |
    "$BIN/msgfmt" -o "$TMP/de/LC_MESSAGES/app.mo"
  export TEXTDOMAINDIR="$TMP" LC_ALL=de_DE.UTF-8
  unset LANGUAGE
  "$BIN/gettext" app x >"$TMP/out"
  printf 'y' | cmp - "$TMP/out"
  "$BIN/gettext" -d app -e -s x 'a\tb' 'q\n' >"$TMP/out"
  printf 'y c q\n\n' | cmp - "$TMP/out"
  "$BIN/gettext" -d app -n -s x >"$TMP/out"
  printf 'y' | cmp - "$TMP/out"
  run "$BIN/gettext" --context=k --domain app x
  assert_output z
}
