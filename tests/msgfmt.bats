#!/usr/bin/env bats
load common

@test "msgfmt — plurals, contexts and fuzzy entries" {
  cat >"$TMP/f.po" <<'EOF'
msgid ""
msgstr ""
"Content-Type: text/plain; charset=UTF-8\n"
"Plural-Forms: nplurals=2; plural=n != 1;\n"

msgid "one file"
msgid_plural "many files"
msgstr[0] "eine Datei"
msgstr[1] "viele "
"Dateien"

#, fuzzy
msgid "guess"
msgstr "falsch"

msgctxt "menu"
msgid "Open"
msgstr "Oeffnen"

msgid "Open"
msgstr "Offen"
EOF
  run "$BIN/msgfmt" -o "$TMP/f.mo" "$TMP/f.po"
  assert_success
  run python3 -c '
import gettext, sys
t = gettext.GNUTranslations(open(sys.argv[1], "rb"))
print(t.ngettext("one file", "many files", 1), t.ngettext("one file", "many files", 5))
print(t.pgettext("menu", "Open"), t.gettext("Open"), t.gettext("guess"))' "$TMP/f.mo"
  assert_output $'eine Datei viele Dateien\nOeffnen Offen guess'
}

@test "msgfmt — large files" {
  for i in {1..40000}; do printf 'msgid "message %d"\nmsgstr "Nachricht %d"\n\n' $i $i; done >"$TMP/f.po"
  run "$BIN/msgfmt" -o "$TMP/f.mo" "$TMP/f.po"
  assert_success
  run python3 -c '
import gettext, sys
t = gettext.GNUTranslations(open(sys.argv[1], "rb"))
print(len(t._catalog), t.gettext("message 40000"))' "$TMP/f.mo"
  assert_output "40000 Nachricht 40000"
}

@test "msgfmt — reports errors" {
  run "$BIN/msgfmt" -o "$TMP/f.mo" "$TMP/nofile"
  assert_failure 1
  assert_output --partial "nofile: No such file or directory"
  printf 'msgid "a"\nmsgstr "b\n' >"$TMP/f.po"
  run "$BIN/msgfmt" -o "$TMP/f.mo" "$TMP/f.po"
  assert_failure 1
  printf 'msgid "a"\nmsgstr "b"\n' >"$TMP/f.po"
  run "$BIN/msgfmt" -o /dev/full "$TMP/f.po"
  assert_failure 1
}
