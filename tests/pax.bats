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
  run "$BIN/pax" -z
  assert_failure 1
  run bash -c "'$BIN/pax' -w f >/dev/full"
  assert_failure 1
}

@test "pax — reads names from standard input" {
  cd "$TMP"
  touch a b
  assert_equal "$(printf 'a\nb\n' | "$BIN/pax" -w | tar -t)" $'a\nb'
}

@test "pax — extracts what tar writes" {
  cd "$TMP"
  name="$(printf 'n%.0s' {1..150})"
  mkdir -p t/dir t/empty
  head -c 300000 /dev/urandom >t/big
  echo text >"t/dir/$name"
  ln t/big t/dir/hard
  ln -s "../$name" t/dir/link
  chmod 640 t/big
  touch -d '2001-02-03 04:05:06' t/big t/dir
  for f in ustar gnu pax; do
    if [ "$f" = ustar ]; then set -- --exclude='*nnn*' --exclude=link; else set --; fi
    tar "$@" --format=$f -cf a.tar t
    mkdir "$f"
    (cd "$f" && "$BIN/pax" -r -pe <../a.tar)
    [ "$f" = ustar ] || diff -r --no-dereference t "$f/t"
    cmp t/big "$f/t/big"
    assert_equal "$(stat -c '%a %Y %h' "$f/t/big")" "$(stat -c '%a %Y %h' t/big)"
    assert_equal "$(stat -c %Y "$f/t/dir")" "$(stat -c %Y t/dir)"
    [ -d "$f/t/empty" ]
  done
}

@test "pax — copies a tree" {
  cd "$TMP"
  name="$(printf 'n%.0s' {1..200})"
  mkdir -p "t/$name/$name" out links
  echo text >"t/$name/$name/f"
  head -c 300000 /dev/urandom >t/big
  ln t/big t/hard
  ln -s big t/link
  touch -d '2001-02-03 04:05:06.123456789' t/big
  run "$BIN/pax" -rw t out
  assert_success
  assert_output ""
  diff -r --no-dereference t out/t
  assert_equal "$(stat -c '%y %h' out/t/hard)" "$(stat -c '%y %h' t/big)"
  run "$BIN/pax" -rwl t links
  assert_success
  assert_equal "$(stat -c %i links/t/big)" "$(stat -c %i t/big)"
  run "$BIN/pax" -rw . out
  assert_success
  [ ! -e out/out ]
  run "$BIN/pax" -rw t nodir
  assert_failure 1
}

@test "pax — selects members" {
  cd "$TMP"
  mkdir -p d/s
  touch d/a d/b d/s/c e
  tar -cf a.tar d/a d/b d/s e
  assert_equal "$("$BIN/pax" -f a.tar d/s '[!d]')" $'d/s/\nd/s/c\ne'
  assert_equal "$("$BIN/pax" -d -f a.tar d/s)" d/s/
  assert_equal "$("$BIN/pax" -c -f a.tar 'd/[ab]')" $'d/s/\nd/s/c\ne'
  mkdir out
  cd out
  run "$BIN/pax" -rf ../a.tar '*b' nope
  assert_failure 1
  assert_output --partial "nope: not found in the archive"
  assert_equal "$(find . -type f)" ./d/b
}

@test "pax — -k and -u keep files" {
  cd "$TMP"
  echo old >f
  touch -d '2001-02-03' f
  tar -cf a.tar f
  echo new >f
  "$BIN/pax" -rkf a.tar
  assert_equal "$(cat f)" new
  "$BIN/pax" -ruf a.tar
  assert_equal "$(cat f)" new
  "$BIN/pax" -rf a.tar
  assert_equal "$(cat f)" old
}

@test "pax — an archive cannot write outside of the directory" {
  cd "$TMP"
  mkdir t out victim
  ln -s ../victim t/x
  tar -cf a.tar -C t x
  rm t/x
  mkdir t/x
  echo evil >t/x/f
  tar -rf a.tar -C t x/f
  run bash -c "cd out && '$BIN/pax' -r <../a.tar"
  assert_failure 1
  assert_equal "$(ls victim)" ""
  tar -P -cf a.tar -C out ../t/x/f
  rm t/x/f
  run bash -c "cd out && '$BIN/pax' -r <../a.tar"
  assert_failure 1
  assert_output --partial "'..'"
  [ ! -e t/x/f ]
}

# a few files, with a hard link and a symbolic one
few() {
  mkdir -p src/sub
  echo 1 >src/one
  echo 2 >src/two
  ln src/one src/sub/hard
  ln -s one src/sym
}

@test "pax — cpio archives" {
  cd "$TMP"
  few
  for f in cpio sv4cpio; do
    run "$BIN/pax" -w -x $f -f a.$f src
    assert_success
    assert_equal "$(($(stat -c %s a.$f) % 5120))" 0
    mkdir x
    (cd x && "$BIN/pax" -r -pe -f ../a.$f)
    diff -r src x/src
    assert_equal "$(stat -c %h x/src/one)" 2
    assert_equal "$(readlink x/src/sym)" one
    rm -r x
  done
  assert_equal "$(head -c 6 a.cpio)" 070707
  assert_equal "$(head -c 6 a.sv4cpio)" 070701
}

@test "pax — adds to archives" {
  cd "$TMP"
  few
  for f in ustar pax cpio; do
    "$BIN/pax" -w -x $f -f a.$f src/one
    "$BIN/pax" -w -a -f a.$f src/two
    assert_equal "$("$BIN/pax" -f a.$f)" $'src/one\nsrc/two'
  done
  touch -d '2 seconds' src/two
  "$BIN/pax" -w -a -u -f a.pax src/one src/two
  assert_equal "$("$BIN/pax" -f a.pax)" $'src/one\nsrc/two\nsrc/two'
  run "$BIN/pax" -w -a -x cpio -f a.ustar src/two
  assert_failure 1
  assert_output --partial "another format"
}

@test "pax — -s changes names and what links refer to" {
  cd "$TMP"
  few
  run bash -c "'$BIN/pax' -w -s ',^src/\(o[a-z]*\),new/<\1>,p' -s '/.*two//' src/one src/two src/sub | tar -tvf - | sed 's/.*:.. //'"
  assert_output $'src/one >> new/<one>\nnew/<one>\nsrc/sub/\nsrc/sub/hard link to new/<one>'
  mkdir x
  "$BIN/pax" -rw -s '/^src/x/' -s '/o/O/g' src x
  assert_equal "$(cd x/x && ls)" $'one\nsub\nsym\ntwo'
  assert_equal "$(stat -c %h x/x/one)" 2
}

@test "pax — sparse files as GNU tar writes them" {
  cd "$TMP"
  truncate -s 1M sp
  printf middle | dd of=sp bs=1 seek=500000 conv=notrunc 2>/dev/null
  for f in gnu "posix --sparse-version=0.0" "posix --sparse-version=0.1" "posix --sparse-version=1.0"; do
    # shellcheck disable=SC2086
    tar -cSf a.tar --format=$f sp
    [ "$(stat -c %s a.tar)" -lt 100000 ]
    mkdir x
    (cd x && "$BIN/pax" -r -f ../a.tar)
    cmp sp x/sp
    rm -r x
  done
}

@test "pax — -o has records for headers and a format for lists" {
  cd "$TMP"
  few
  "$BIN/pax" -w -x pax -o 'comment=c\,d,uname:=somebody' -o 'delete=[am]time' -f a.tar src/one src/sym
  grep -aq 'comment=c,d' a.tar
  ! grep -aq 'mtime=' a.tar
  run "$BIN/pax" -v -o 'gname:=them,listopt=%M|%(uname)s|%-6(gname)s|%3(size)d|%L|%(mode)o' -f a.tar
  assert_line --index 0 "-rw-r--r--|somebody|them  |  2|src/one|644"
  assert_line --index 1 --partial "|src/sym -> one|"
  run "$BIN/pax" -v -o 'listopt=%(mtime=%Y-%m)T' -f a.tar
  assert_line --index 0 "$(date +%Y-%m)"
  run "$BIN/pax" -o nonsense -f a.tar
  assert_failure 1
}

@test "pax — -t, -b and -i" {
  cd "$TMP"
  few
  touch -a -d '2001-01-01 UTC' src/two
  "$BIN/pax" -w -t -b 1k -f a.tar src/two
  assert_equal "$(stat -c %X src/two)" 978307200
  assert_equal "$(stat -c %s a.tar)" 2048
  run "$BIN/pax" -w -b 100 -f b.tar src/two
  assert_failure 1
  command -v python3 >/dev/null || return 0
  python3 - "$BIN/pax" <<'EOF'
import os, pty, sys
pid, fd = pty.fork()
if pid == 0:
    os.execv(sys.argv[1], ["pax", "-w", "-i", "-f", "c.tar", "src/one", "src/two", "src/sym"])
os.write(fd, b"renamed\n\n.\n")
try:
    while os.read(fd, 1000):
        pass
except OSError:
    pass
sys.exit(os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1]))
EOF
  assert_equal "$("$BIN/pax" -f c.tar)" $'renamed\nsrc/sym'
}
