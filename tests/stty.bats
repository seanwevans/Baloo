load common

# stty_on ARG... : each argument is the arguments of one stty, all on the same
# new terminal of 24 rows and 80 columns. Shows what they print, and the status.
stty_on() {
  command -v python3 >/dev/null 2>&1 || skip "python3 needed to allocate a pty"
  python3 -c '
import sys, os, pty, fcntl, termios, struct, subprocess
m, s = pty.openpty()
fcntl.ioctl(s, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 80, 0, 0))
for a in sys.argv[2:]:
    a = a.replace("DEVICE", os.ttyname(s)).split()
    r = subprocess.run([sys.argv[1]] + a, stdin=s, capture_output=True,
                       env={"COLUMNS": "80"})
    sys.stdout.write(r.stdout.decode() + r.stderr.decode())
    if r.returncode: print("status", r.returncode)
' "$BIN/stty" "$@"
}

@test "stty — shows what differs from sane" {
  run stty_on "sane" "" "-echo kill ^X rows 30 9600" "" "size"
  assert_success
  assert_output "speed 38400 baud; line = 0;
speed 9600 baud; line = 0;
kill = ^X;
-echo
30 80"
}

@test "stty — shows everything with -a" {
  run stty_on "sane -echoctl eol2 0xe1 cs8 -parenb cread -hupcl -clocal" "-a"
  assert_success
  assert_output 'speed 38400 baud; rows 24; columns 80; line = 0;
intr = ^C; quit = ^\; erase = ^?; kill = ^U; eof = ^D; eol = <undef>;
eol2 = M-a; swtch = <undef>; start = ^Q; stop = ^S; susp = ^Z; rprnt = ^R;
werase = ^W; lnext = ^V; discard = ^O; min = 1; time = 0;
-parenb -parodd -cmspar cs8 -hupcl -cstopb cread -clocal -crtscts
-ignbrk brkint -ignpar -parmrk -inpck -istrip -inlcr -igncr icrnl ixon -ixoff
-iuclc -ixany imaxbel -iutf8
opost -olcuc -ocrnl onlcr -onocr -onlret -ofill -ofdel nl0 cr0 tab0 bs0 vt0 ff0
isig icanon iexten echo echoe echok -echonl -noflsh -xcase -tostop -echoprt
-echoctl echoke -flusho -extproc'
}

@test "stty — saves and restores" {
  saved=500:5:bf:8a3b:3:1c:7f:15:4:0:1:0:11:13:1a:0:12:f:17:16:0:0:0:0:0:0:0:0:0:0:0:0:0:0:0:0
  run stty_on "$saved" "-g" "raw -echo" "$saved" "-g" "${saved%:0}"
  assert_success
  assert_output "$saved
$saved
stty: invalid argument '${saved%:0}'
status 1"
}

@test "stty — raw and back, on a device" {
  run stty_on "sane" "-F DEVICE raw" "--file=DEVICE" "-raw" ""
  assert_success
  assert_output "speed 38400 baud; line = 0;
min = 1; time = 0;
-brkint -icrnl -imaxbel
-opost
-isig -icanon
speed 38400 baud; line = 0;
-imaxbel"
}

@test "stty — changes nothing when a setting is wrong" {
  run stty_on "sane" "-echo rows 10 bogus" "intr 300" "ispeed 300 ospeed 600" "-cs7" "erase" "-a -g" "" "size"
  assert_success
  assert_output "stty: invalid argument 'bogus'
status 1
stty: invalid number '300'
status 1
stty: the speeds for input and output cannot be different
status 1
stty: invalid argument '-cs7'
status 1
stty: missing argument to 'erase'
status 1
stty: -a and -g cannot be used together
status 1
speed 38400 baud; line = 0;
24 80"
}
