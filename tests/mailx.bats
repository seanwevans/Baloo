#!/usr/bin/env bats
load common

# mailx, for the user "me", with the mailbox $TMP/box and no startup files
mailx() {
  HOME="$TMP" MAIL="$TMP/box" MAILRC=/dev/null LOGNAME=me TZ=UTC "$BIN/mailx" -n "$@"
}

# three messages: from alice, bob and carl
three() {
  cat >"$TMP/box" <<'EOF'
From alice Mon Dec 28 10:00:00 2026
From: Alice A <alice@x.org>
To: me, bob@y.org
Cc: "Carl, C" <carl@z.org>, /etc/x
Subject: first one
Message-ID: <1@x>

hello
>From there

From bob@y.org Mon Dec 28 11:00:00 2026
To: me
Subject: Re: a long
  subject
Status: O

second

From carl Tue Dec 29 01:02:03 2026
To: me
Status: RO

third

EOF
}

@test "mailx — long messages" {
  seq 400000 >"$TMP/m"
  run mailx -s long "$TMP/file" <"$TMP/m"
  assert_success
  assert_equal "$(grep -c '^[0-9][0-9]*$' "$TMP/file")" 400000
}

@test "mailx — lines that begin a message" {
  printf 'one\nFrom here\n>From x' | mailx -s $'a\nBcc: b' me
  assert_equal "$(grep -c '^From ' "$TMP/box")" 1
  assert_equal "$(grep -c '^>From here' "$TMP/box")" 1
  assert_equal "$(grep -c '^>>From x' "$TMP/box")" 1
  assert_equal "$(grep -c '^Bcc' "$TMP/box")" 0
}

@test "mailx — fields, copies and other systems" {
  printf '#!/bin/sh\necho "$@" >"$0.args"\ncat >"$0.mail"\n' >"$TMP/mta"
  chmod +x "$TMP/mta"
  printf 'set sendmail=%s\nalias all bob@y.org, me, "Eve E <eve@y.org>"\nalias two all me' "$TMP/mta" >"$TMP/rc"
  run bash -c 'echo Zoë | HOME="$1" MAILRC="$1/rc" MAIL="$1/box" LOGNAME=me "$2/mailx" -n \
    -s "a subject" -c me -b hidden@z.org -b "$1/file" -a "X-Test: 1" -r "Me <me@w.org>" two' - "$TMP" "$BIN"
  assert_success
  assert_output ""
  assert_equal "$(cat "$TMP/mta.args")" "-i -f me@w.org -- bob@y.org eve@y.org hidden@z.org"
  run grep -v -e ^Date -e ^Message-ID "$TMP/mta.mail"
  assert_output 'From: Me <me@w.org>
To: bob@y.org, Eve E <eve@y.org>
Cc: me
Subject: a subject
MIME-Version: 1.0
Content-Type: text/plain; charset=utf-8
Content-Transfer-Encoding: 8bit
X-Test: 1

Zoë'
  grep -q '^Zoë' "$TMP/box"
  grep -q '^Zoë' "$TMP/file"
}

@test "mailx — a letter that cannot be sent" {
  printf 'set sendmail=/no/such/program\n' >"$TMP/rc"
  run bash -c 'echo text | HOME="$1" MAILRC="$1/rc" LOGNAME=me "$2/mailx" -n no-such-user@x' - "$TMP" "$BIN"
  assert_failure 1
  assert_output --partial "no-such-user@x: there is no such user"
  assert_equal "$(cat "$TMP/dead.letter")" text
}

@test "mailx — looks for mail" {
  run mailx -e
  assert_failure 1
  run mailx
  assert_failure 1
  assert_output "No mail for me"
  three
  mailx -e
  run mailx -H
  assert_output ">N  1 alice@x.org        Mon Dec 28 10:00   10/174   first one
 U  2 bob@y.org          Mon Dec 28 11:00    8/96    Re: a long subject
    3 carl               Tue Dec 29 01:02    6/61    "
}

@test "mailx — reads, deletes and keeps messages" {
  three
  run mailx <<<$'ignore cc message-id from\np\nd 2\nq'
  assert_success
  assert_line --index 0 "\"$TMP/box\": 3 messages 1 new 2 unread"
  assert_output --partial "Message 1:
From alice Mon Dec 28 10:00:00 2026
To: me, bob@y.org
Subject: first one
Status: R

hello
>From there

Saved 1 message in $TMP/mbox
Held 1 message in $TMP/box"
  assert_equal "$(grep -c '^From ' "$TMP/box")" 1
  grep -q third "$TMP/box"
  grep -q '^Status: RO' "$TMP/mbox"
  # exit changes nothing
  cp "$TMP/box" "$TMP/old"
  mailx <<<$'d *\nx'
  cmp "$TMP/box" "$TMP/old"
}

@test "mailx — lists of messages" {
  three
  run mailx -N <<'EOF'
size /long :u
size alice carl
size 2-$
size :n :r
size 9
d 2
size *
size 2
u 2
size +
=
size bob@
foo
x
EOF
  assert_output '2: 8/96
1: 10/174
3: 6/61
2: 8/96
3: 6/61
1: 10/174
3: 6/61
Invalid message number: 9
1: 10/174
3: 6/61
The message is deleted: 2
3: 6/61
3
2: 8/96
Unknown command: foo'
}

@test "mailx — saves, copies and pipes messages" {
  three
  cd "$TMP"
  run mailx -N <<<$'s 1 out\ncopy 3 out\nw 2 text\npipe 3 "tail -n 2 | tr a-z A-Z"\nCopy 1\nset keepsave\nq'
  assert_line --index 0 '"out" [New file]'
  assert_line --index 1 '"out" [Appended]'
  assert_line --index 3 'THIRD'
  assert_equal "$(grep -c '^From ' out)" 2
  assert_equal "$(cat text)" second
  grep -q '^From: Alice' alice
}

@test "mailx — replies" {
  three
  mailx -N <<<$'alternates bob@y.org\nset sendmail=/bin/false DEAD='"$TMP"$'/dead\nalias alice@x.org me\nreply 1' >"$TMP/o" 2>&1 || true
  grep -q '/etc/x: this address in the message is not used' "$TMP/o"
  printf '#!/bin/sh\necho "$@" >"$0.args"\ncat >"$0.mail"\n' >"$TMP/mta"
  chmod +x "$TMP/mta"
  three
  mailx -N <<<$'set sendmail='"$TMP"$'/mta\nR 1\nthe answer' >"$TMP/o"
  assert_equal "$(cat "$TMP/mta.args")" "-i -- alice@x.org"
  grep -q '^To: Alice A <alice@x.org>$' "$TMP/mta.mail"
  grep -q '^Subject: Re: first one$' "$TMP/mta.mail"
  grep -q '^In-Reply-To: <1@x>$' "$TMP/mta.mail"
  mailx -N -f "$TMP/mbox" <<<$'set sendmail='"$TMP"$'/mta\nr 1\nthe answer' >"$TMP/o" 2>&1 || true
  assert_equal "$(tail -n 1 "$TMP/mta.mail")" "the answer"
}

@test "mailx — escapes" {
  three
  run mailx -I -N <<EOF
set noasksub indentprefix="| " sign="me\\\\nhere"
mail $TMP/file
~s The subject
~c nobody@x $TMP/file2
~h
$TMP/file3



~m 2
~a
~~tilde
~!echo shell
~r!echo output
~|sed s/tilde/TILDE/
~w $TMP/written
.
~.
x
EOF
  assert_success
  assert_output --partial "shell
!"
  run sed '1,/^$/d' "$TMP/file3"
  assert_output "| From bob@y.org Mon Dec 28 11:00:00 2026
| To: me
| Subject: Re: a long
|   subject
| Status: O
| 
| second
| 
me
here
~TILDE
output
."
  grep -q '^Subject: The subject' "$TMP/file2"
  [ ! -e "$TMP/file" ]
}

@test "mailx — an editor, folders and conditions" {
  three
  mkdir "$TMP/mail"
  cp "$TMP/box" "$TMP/mail/work"
  printf '#!/bin/sh\nsed s/second/edited/ "$1" >"$1.n" && mv "$1.n" "$1"\n' >"$TMP/ed"
  chmod +x "$TMP/ed"
  cat >"$TMP/cmds" <<EOF
if s
echo no
else
echo reading
endif
set EDITOR=$TMP/ed folder=mail
d 1
file +work
e 2
w 2 $TMP/text
file #
EOF
  run mailx -N <"$TMP/cmds"
  assert_line --index 0 "reading"
  assert_output --partial "\"$TMP/mail/work\": 3 messages 1 new 2 unread"
  assert_equal "$(cat "$TMP/text")" edited
  grep -q edited "$TMP/mail/work"
  assert_equal "$(grep -c '^From ' "$TMP/box")" 2
}

@test "mailx — mail that comes while it runs is kept" {
  three
  mailx -N <<<$'d *\n!echo new | '"$BIN/mailx -n $TMP/box"$'\nq'
  assert_equal "$(grep -c '^From ' "$TMP/box")" 1
  grep -q '^new' "$TMP/box"
}
