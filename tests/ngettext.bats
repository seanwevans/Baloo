#!/usr/bin/env bats
load common

@test "ngettext — chooses by count" {
  run "$BIN/ngettext" apple apples 1
  assert_success
  assert_output "apple"
  run "$BIN/ngettext" apple apples 0
  assert_output "apples"
}

@test "ngettext — rejects a count that is not a number" {
  run "$BIN/ngettext" apple apples x
  assert_failure 1
}

# make_catalog DIRECTORY : a catalog called "app" with this rule for Polish
make_catalog() {
  mkdir -p "$1/LC_MESSAGES"
  cat >"$TMP/po" <<'EOF'
msgid ""
msgstr ""
"Content-Type: text/plain; charset=UTF-8\n"
"Plural-Forms: nplurals=3; plural=(n==1 ? 0 : n%10>=2 && n%10<=4 && "
"(n%100<10 || n%100>=20) ? 1 : 2);\n"

msgid "one file"
msgid_plural "%d files"
msgstr[0] "plik"
msgstr[1] "pliki"
msgstr[2] "plikow"

msgctxt "music"
msgid "one file"
msgid_plural "%d files"
msgstr[0] "nagranie"
msgstr[1] "nagrania"
msgstr[2] "nagran"

msgid "a\tb"
msgstr "c\td"
EOF
  "$BIN/msgfmt" -o "$1/LC_MESSAGES/app.mo" "$TMP/po"
}

@test "ngettext — uses the rule of the catalog" {
  make_catalog "$TMP/pl"
  export TEXTDOMAINDIR="$TMP" LC_ALL=pl_PL.UTF-8 TEXTDOMAIN=app
  unset LANGUAGE
  local n out=
  for n in 0 1 2 5 12 22 101 104; do
    out="$out $("$BIN/ngettext" "one file" "%d files" $n)"
  done
  assert_equal "$out" " plikow plik pliki plikow plikow pliki plikow pliki"
  run "$BIN/ngettext" -c music app "one file" "%d files" 2
  assert_output nagrania
  run "$BIN/ngettext" -d other "one file" "%d files" 2
  assert_output "%d files"
}

@test "ngettext — \$LANGUAGE has several languages" {
  make_catalog "$TMP/pl"
  export TEXTDOMAINDIR="$TMP"
  run env LC_ALL=de_DE LANGUAGE=xx:pl_PL "$BIN/ngettext" app "one file" "%d files" 1
  assert_output plik
  run env LC_ALL=C LANGUAGE=pl "$BIN/ngettext" app "one file" "%d files" 1
  assert_output "one file"
}

@test "ngettext — prints no newline of its own" {
  "$BIN/ngettext" -e 'a\tb' c 1 >"$TMP/out"
  printf 'a\tb' | cmp - "$TMP/out"
}
