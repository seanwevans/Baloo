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
