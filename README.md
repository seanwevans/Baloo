# 🐻 Baloo  ![Progress](https://img.shields.io/badge/progress-150%20of%20150%20implemented-blue) ![Build Status](https://github.com/seanwevans/baloo/actions/workflows/Baloo.yml/badge.svg)

Just the bare utilities in x86_64 assembly using direct syscalls only. No libc or dependencies.

I was tired of seeing

<img alt="'strace usr/bin/true' output" src="https://github.com/user-attachments/assets/be6b408b-c922-411f-ae68-2a9de0ea70e0" />

When I should be seeing

<img alt="'strace Baloo/bin/true' output" src="https://github.com/user-attachments/assets/ca5c42ed-33ea-405b-9d39-c97396ee827c" />


So I built

## ⚠️ Good to know
Implemented means a standalone utility exists. Limited marks a documented
restriction listed below the catalog. Both can support fewer options than
GNU tools. Check each source header for syntax before using Baloo in scripts.

- `alias`, `cd`, `getopts`, `hash`, `read`, `umask`, `unalias` and `wait` are shell builtins, since they act on the shell itself. As programs they cannot change the shell that runs them.
- There are no daemons. Jobs of `at`, `batch`, `crontab` and `lp` wait in a process in the background. After a restart of the system, they go on when that program is called again (for `at` and `batch`, either of them).
- Programs treat text as bytes or UTF-8 and do not depend on the locale, except that `iconv`, `gettext` and `ngettext` look there for an encoding or a language.
- Only x86_64 Linux is supported.

## 🛠 Build Instructions
You need `nasm`, `ld` (binutils) and `make`. Then simply run
```
make
```
or
```
nasm -f elf64 <input_file.asm> -o <output_binary_name>.o
ld -o <output_binary_name> <output_binary_name>.o
```
for whichever `.asm` in `src` you want to compile, from the root of the repository, since the sources include files from `include/`.

`make install` copies the programs to `/usr/local/baloo/bin`; set `PREFIX`, `BINDIR` or `DESTDIR` for another place. Use explicit paths to avoid shadowing system commands. For previous installs under `/usr/local/bin`, use `PREFIX=/usr/local` when uninstalling after checking which files belong to Baloo.

Try a utility directly with `printf 'one\ntwo\n' | bin/tail -n 1`.
See the [development guide](docs/development.md) for the shared assembly
helpers, calling conventions, testing and release checklist.

## Catalog

| Emoji | Name | Description | Status | Source |
| :---: | --- | --- | :---: | --- |
| 🏷️ | [`alias`](src/alias.asm) | Defines or displays aliases | Limited | [`src/alias.asm`](src/alias.asm) |
| 🗄️ | [`ar`](src/ar.asm) | Creates and maintains libraries | Implemented | [`src/ar.asm`](src/ar.asm) |
| 🏗️ | [`arch`](src/arch.asm) | Prints machine hardware name | Implemented | [`src/arch.asm`](src/arch.asm) |
| ⏰ | [`at`](src/at.asm) | Runs commands at a later time | Limited | [`src/at.asm`](src/at.asm) |
| 🧪 | [`b2sum`](src/b2sum.asm) | Computes and checks BLAKE2b message digest | Implemented | [`src/b2sum.asm`](src/b2sum.asm) |
| 3️⃣ | [`base32`](src/base32.asm) | Encodes or decodes Base32, and prints result to standard output | Implemented | [`src/base32.asm`](src/base32.asm) |
| 6️⃣ | [`base64`](src/base64.asm) | Encodes or decodes Base64, and prints result to standard output | Implemented | [`src/base64.asm`](src/base64.asm) |
| 🔤 | [`basename`](src/basename.asm) | Removes the path prefix from a given pathname | Implemented | [`src/basename.asm`](src/basename.asm) |
| 🔡 | [`baseenc`](src/baseenc.asm) | Encodes or decodes various encodings and prints result to standard output | Implemented | [`src/baseenc.asm`](src/baseenc.asm) |
| 📚 | [`batch`](src/batch.asm) | Runs commands when the system has less to do | Limited | [`src/batch.asm`](src/batch.asm) |
| 🧮 | [`bc`](src/bc.asm) | Arbitrary-precision arithmetic language | Implemented | [`src/bc.asm`](src/bc.asm) |
| 🐱 | [`cat`](src/cat.asm) | Concatenates and prints files | Implemented | [`src/cat.asm`](src/cat.asm) |
| 🚶 | [`cd`](src/cd.asm) | Checks that a directory can be changed to | Limited | [`src/cd.asm`](src/cd.asm) |
| 🛡️ | [`chcon`](src/chcon.asm) | Changes file security context | Implemented | [`src/chcon.asm`](src/chcon.asm) |
| 👥 | [`chgrp`](src/chgrp.asm) | Changes file group ownership | Implemented | [`src/chgrp.asm`](src/chgrp.asm) |
| 🔒 | [`chmod`](src/chmod.asm) | Changes the permissions of a file or directory | Implemented | [`src/chmod.asm`](src/chmod.asm) |
| 🔐 | [`chown`](src/chown.asm) | Changes file ownership | Implemented | [`src/chown.asm`](src/chown.asm) |
| 🌱 | [`chroot`](src/chroot.asm) | Changes the root directory | Implemented | [`src/chroot.asm`](src/chroot.asm) |
| 🧾 | [`cksum`](src/cksum.asm) | Checksums (IEEE Ethernet CRC-32) and count the bytes in a file | Implemented | [`src/cksum.asm`](src/cksum.asm) |
| 🔬 | [`cmp`](src/cmp.asm) | Compares two files; see also diff | Implemented | [`src/cmp.asm`](src/cmp.asm) |
| ☯️ | [`comm`](src/comm.asm) | Compares two sorted files line by line | Implemented | [`src/comm.asm`](src/comm.asm) |
| ⚡ | [`command`](src/command.asm) | Executes a simple command | Implemented | [`src/command.asm`](src/command.asm) |
| 📑 | [`cp`](src/cp.asm) | Copy files/directories | Implemented | [`src/cp.asm`](src/cp.asm) |
| 🗓️ | [`crontab`](src/crontab.asm) | Keeps a table of commands and runs them periodically | Limited | [`src/crontab.asm`](src/crontab.asm) |
| 📂 | [`csplit`](src/csplit.asm) | Splits a file into sections determined by context lines | Implemented | [`src/csplit.asm`](src/csplit.asm) |
| ✂️ | [`cut`](src/cut.asm) | Removes sections from each line of files | Implemented | [`src/cut.asm`](src/cut.asm) |
| 📅 | [`date`](src/date.asm) | Sets or displays the date and time | Implemented | [`src/date.asm`](src/date.asm) |
| 💾 | [`dd`](src/dd.asm) | Copies and converts a file | Implemented | [`src/dd.asm`](src/dd.asm) |
| 💽 | [`df`](src/df.asm) | Shows disk free space on file systems | Implemented | [`src/df.asm`](src/df.asm) |
| 🔍 | [`diff`](src/diff.asm) | Compare two files; see also cmp | Implemented | [`src/diff.asm`](src/diff.asm) |
| 🎨 | [`dircolors`](src/dircolors.asm) | Sets up the colors of ls | Implemented | [`src/dircolors.asm`](src/dircolors.asm) |
| 📁 | [`dirname`](src/dirname.asm) | Strips non-directory suffix from file name | Implemented | [`src/dirname.asm`](src/dirname.asm) |
| 📊 | [`du`](src/du.asm) | Shows disk usage on file systems | Implemented | [`src/du.asm`](src/du.asm) |
| 🗣️ | [`echo`](src/echo.asm) | Displays a specified line of text | Implemented | [`src/echo.asm`](src/echo.asm) |
| 🌐 | [`env`](src/env.asm) | Run a program in a modified environment | Implemented | [`src/env.asm`](src/env.asm) |
| ➡️ | [`expand`](src/expand.asm) | Converts tabs to spaces | Implemented | [`src/expand.asm`](src/expand.asm) |
| 📊 | [`expr`](src/expr.asm) | Evaluates expressions | Implemented | [`src/expr.asm`](src/expr.asm) |
| 🔢 | [`factor`](src/factor.asm) | Factors numbers | Implemented | [`src/factor.asm`](src/factor.asm) |
| ❌ | [`false`](src/false.asm) | Does nothing, but exits unsuccessfully | Implemented | [`src/false.asm`](src/false.asm) |
| 📎 | [`file`](src/file.asm) | Determine file type | Implemented | [`src/file.asm`](src/file.asm) |
| 🔎 | [`find`](src/find.asm) | Find files | Implemented | [`src/find.asm`](src/find.asm) |
| 📐 | [`fmt`](src/fmt.asm) | Simple optimal text formatter | Implemented | [`src/fmt.asm`](src/fmt.asm) |
| 📃 | [`fold`](src/fold.asm) | Wraps each input line to fit in specified width | Implemented | [`src/fold.asm`](src/fold.asm) |
| 😺 | [`gencat`](src/gencat.asm) | Generate a formatted message catalog | Implemented | [`src/gencat.asm`](src/gencat.asm) |
| ⚙️ | [`getconf`](src/getconf.asm) | Get configuration values | Implemented | [`src/getconf.asm`](src/getconf.asm) |
| 🔣 | [`getopts`](src/getopts.asm) | Puts command line options in a standard form | Limited | [`src/getopts.asm`](src/getopts.asm) |
| 💬 | [`gettext`](src/gettext.asm) | Retrieve text string from messages object | Implemented | [`src/gettext.asm`](src/gettext.asm) |
| 🔦 | [`grep`](src/grep.asm) | Search text for a pattern | Implemented | [`src/grep.asm`](src/grep.asm) |
| 👪 | [`groups`](src/groups.asm) | Prints the groups of which the user is a member | Implemented | [`src/groups.asm`](src/groups.asm) |
| 🔐 | [`hash`](src/hash.asm) | Remembers where programs are | Limited | [`src/hash.asm`](src/hash.asm) |
| ⬆️ | [`head`](src/head.asm) | Output the beginning of files | Implemented | [`src/head.asm`](src/head.asm) |
| 🏷️ | [`hostid`](src/hostid.asm) | Prints the numeric identifier for the current host | Implemented | [`src/hostid.asm`](src/hostid.asm) |
| 🔄 | [`iconv`](src/iconv.asm) | Codeset conversion | Implemented | [`src/iconv.asm`](src/iconv.asm) |
| 🆔 | [`id`](src/id.asm) | Prints real or effective UID and GID | Implemented | [`src/id.asm`](src/id.asm) |
| 📥 | [`install`](src/install.asm) | Copies files and set attributes | Implemented | [`src/install.asm`](src/install.asm) |
| 🔗 | [`join`](src/join.asm) | Merges two sorted text files based on the presence of a common field | Implemented | [`src/join.asm`](src/join.asm) |
| 💀 | [`kill`](src/kill.asm) | Terminate or signal processes | Implemented | [`src/kill.asm`](src/kill.asm) |
| 🔗 | [`link`](src/link.asm) | Creates a link to a file | Implemented | [`src/link.asm`](src/link.asm) |
| 🖇️ | [`ln`](src/ln.asm) | Creates a link to a file | Implemented | [`src/ln.asm`](src/ln.asm) |
| 🌍 | [`locale`](src/locale.asm) | Get locale-specific information | Implemented | [`src/locale.asm`](src/locale.asm) |
| 🌐 | [`localedef`](src/localedef.asm) | Compiles locales in the format of glibc | Implemented | [`src/localedef.asm`](src/localedef.asm) |
| 📓 | [`logger`](src/logger.asm) | Log messages | Implemented | [`src/logger.asm`](src/logger.asm) |
| 👤 | [`logname`](src/logname.asm) | Print the user's login name | Implemented | [`src/logname.asm`](src/logname.asm) |
| 🖨️ | [`lp`](src/lp.asm) | Sends files to a printer | Limited | [`src/lp.asm`](src/lp.asm) |
| 📋 | [`ls`](src/ls.asm) | List directory contents with formatting | Implemented | [`src/ls.asm`](src/ls.asm) |
| 🔁 | [`m4`](src/m4.asm) | Macro processor | Implemented | [`src/m4.asm`](src/m4.asm) |
| 📧 | [`mailx`](src/mailx.asm) | Sends and reads mail | Implemented | [`src/mailx.asm`](src/mailx.asm) |
| 📚 | [`man`](src/man.asm) | Display system documentation | Implemented | [`src/man.asm`](src/man.asm) |
| 🔑 | [`md5sum`](src/md5sum.asm) | Computes and checks MD5 message digest | Implemented | [`src/md5sum.asm`](src/md5sum.asm) |
| 📨 | [`mesg`](src/mesg.asm) | Permit or deny messages | Implemented | [`src/mesg.asm`](src/mesg.asm) |
| 📁 | [`mkdir`](src/mkdir.asm) | Creates directories | Implemented | [`src/mkdir.asm`](src/mkdir.asm) |
| 📯 | [`mkfifo`](src/mkfifo.asm) | Makes named pipes (FIFOs) | Implemented | [`src/mkfifo.asm`](src/mkfifo.asm) |
| 🧩 | [`mknod`](src/mknod.asm) | Makes block or character special files | Implemented | [`src/mknod.asm`](src/mknod.asm) |
| 📜 | [`mktemp`](src/mktemp.asm) | Creates a temporary file or directory | Implemented | [`src/mktemp.asm`](src/mktemp.asm) |
| 📬 | [`msgfmt`](src/msgfmt.asm) | Compiles .po files to message catalogs | Implemented | [`src/msgfmt.asm`](src/msgfmt.asm) |
| 🚚 | [`mv`](src/mv.asm) | Moves or renames files | Implemented | [`src/mv.asm`](src/mv.asm) |
| 👨‍👩‍👧 | [`newgrp`](src/newgrp.asm) | Change to a new group | Implemented | [`src/newgrp.asm`](src/newgrp.asm) |
| 🗯️ | [`ngettext`](src/ngettext.asm) | Translates a text that depends on a number | Implemented | [`src/ngettext.asm`](src/ngettext.asm) |
| 👌 | [`nice`](src/nice.asm) | Modifies scheduling priority | Implemented | [`src/nice.asm`](src/nice.asm) |
| 🔢 | [`nl`](src/nl.asm) | Numbers lines of files | Implemented | [`src/nl.asm`](src/nl.asm) |
| 🏃 | [`nohup`](src/nohup.asm) | Allows a command to continue running after logging out | Implemented | [`src/nohup.asm`](src/nohup.asm) |
| 🖥️ | [`nproc`](src/nproc.asm) | Queries the number of (active) processors | Implemented | [`src/nproc.asm`](src/nproc.asm) |
| 🔣 | [`numfmt`](src/numfmt.asm) | Reformat numbers | Implemented | [`src/numfmt.asm`](src/numfmt.asm) |
| 👁️ | [`od`](src/od.asm) | Dumps files in octal and other formats | Implemented | [`src/od.asm`](src/od.asm) |
| 📌 | [`paste`](src/paste.asm) | Merge corresponding or subsequent lines of files | Implemented | [`src/paste.asm`](src/paste.asm) |
| 🩹 | [`patch`](src/patch.asm) | Apply changes to files | Implemented | [`src/patch.asm`](src/patch.asm) |
| ✓ | [`pathchk`](src/pathchk.asm) | Checks whether file names are valid or portable | Implemented | [`src/pathchk.asm`](src/pathchk.asm) |
| 📦 | [`pax`](src/pax.asm) | Portable archive interchange | Implemented | [`src/pax.asm`](src/pax.asm) |
| 👆 | [`pinky`](src/pinky.asm) | A lightweight version of finger | Implemented | [`src/pinky.asm`](src/pinky.asm) |
| 📄 | [`pr`](src/pr.asm) | Paginate or columnate files for printing | Implemented | [`src/pr.asm`](src/pr.asm) |
| 🖼️ | [`printenv`](src/printenv.asm) | Prints environment variables | Implemented | [`src/printenv.asm`](src/printenv.asm) |
| 🖊️ | [`printf`](src/printf.asm) | Formats and prints data | Implemented | [`src/printf.asm`](src/printf.asm) |
| 📈 | [`ps`](src/ps.asm) | Report process status | Implemented | [`src/ps.asm`](src/ps.asm) |
| 📇 | [`ptx`](src/ptx.asm) | Produces a permuted index of file contents | Implemented | [`src/ptx.asm`](src/ptx.asm) |
| 🧭 | [`pwd`](src/pwd.asm) | Prints the current working directory | Implemented | [`src/pwd.asm`](src/pwd.asm) |
| 📖 | [`read`](src/read.asm) | Reads a line from standard input and prints it | Limited | [`src/read.asm`](src/read.asm) |
| 👉 | [`readlink`](src/readlink.asm) | Print destination of a symbolic link | Implemented | [`src/readlink.asm`](src/readlink.asm) |
| 🛣️ | [`realpath`](src/realpath.asm) | Returns the resolved absolute or relative path for a file | Implemented | [`src/realpath.asm`](src/realpath.asm) |
| 👍 | [`renice`](src/renice.asm) | Set nice values of running processes | Implemented | [`src/renice.asm`](src/renice.asm) |
| 🗑️ | [`rm`](src/rm.asm) | Removes files/directories | Implemented | [`src/rm.asm`](src/rm.asm) |
| 🗂️ | [`rmdir`](src/rmdir.asm) | Removes empty directories | Implemented | [`src/rmdir.asm`](src/rmdir.asm) |
| 🔓 | [`runcon`](src/runcon.asm) | Run command with specified security context | Implemented | [`src/runcon.asm`](src/runcon.asm) |
| 🔄 | [`seq`](src/seq.asm) | Prints a sequence of numbers | Implemented | [`src/seq.asm`](src/seq.asm) |
| 🔏 | [`sha1sum`](src/sha1sum.asm) | Computes and checks SHA-1/SHA-2 message digests | Implemented | [`src/sha1sum.asm`](src/sha1sum.asm) |
| 🔐 | [`sha224sum`](src/sha224sum.asm) | Computes and checks SHA-1/SHA-2 message digests | Implemented | [`src/sha224sum.asm`](src/sha224sum.asm) |
| 🔒 | [`sha256sum`](src/sha256sum.asm) | Computes and checks SHA-1/SHA-2 message digests | Implemented | [`src/sha256sum.asm`](src/sha256sum.asm) |
| 🔓 | [`sha384sum`](src/sha384sum.asm) | Computes and checks SHA-1/SHA-2 message digests | Implemented | [`src/sha384sum.asm`](src/sha384sum.asm) |
| 🔑 | [`sha512sum`](src/sha512sum.asm) | Computes and checks SHA-1/SHA-2 message digests | Implemented | [`src/sha512sum.asm`](src/sha512sum.asm) |
| 🔪 | [`shred`](src/shred.asm) | Overwrites a file to hide its contents, and optionally deletes it | Implemented | [`src/shred.asm`](src/shred.asm) |
| 🎲 | [`shuf`](src/shuf.asm) | Generates random permutations | Implemented | [`src/shuf.asm`](src/shuf.asm) |
| 💤 | [`sleep`](src/sleep.asm) | Delays for a specified amount of time | Implemented | [`src/sleep.asm`](src/sleep.asm) |
| 🔠 | [`sort`](src/sort.asm) | Sorts lines of text files | Implemented | [`src/sort.asm`](src/sort.asm) |
| ✂️ | [`split`](src/split.asm) | Splits a file into pieces | Implemented | [`src/split.asm`](src/split.asm) |
| 📊 | [`stat`](src/stat.asm) | Returns data about an inode | Implemented | [`src/stat.asm`](src/stat.asm) |
| 📤 | [`stdbuf`](src/stdbuf.asm) | Controls buffering for commands that use stdio | Implemented | [`src/stdbuf.asm`](src/stdbuf.asm) |
| 🔤 | [`strings`](src/strings.asm) | Find printable strings in files | Implemented | [`src/strings.asm`](src/strings.asm) |
| ⌨️ | [`stty`](src/stty.asm) | Shows or changes the settings of a terminal | Implemented | [`src/stty.asm`](src/stty.asm) |
| ➕ | [`sum`](src/sum.asm) | Checksums and counts the blocks in a file | Implemented | [`src/sum.asm`](src/sum.asm) |
| 🔃 | [`sync`](src/sync.asm) | Flushes file system buffers | Implemented | [`src/sync.asm`](src/sync.asm) |
| 📑 | [`tabs`](src/tabs.asm) | Set terminal tabs | Implemented | [`src/tabs.asm`](src/tabs.asm) |
| 🙃 | [`tac`](src/tac.asm) | Concatenates and prints files in reverse order line by line | Implemented | [`src/tac.asm`](src/tac.asm) |
| ⬇️ | [`tail`](src/tail.asm) | Output the end of files | Implemented | [`src/tail.asm`](src/tail.asm) |
| 🔱 | [`tee`](src/tee.asm) | Sends output to multiple files | Implemented | [`src/tee.asm`](src/tee.asm) |
| 🧪 | [`test`](src/test.asm) | Evaluates an expression | Implemented | [`src/test.asm`](src/test.asm) |
| ⏱️ | [`time`](src/time.asm) | Display elapsed, system and kernel time | Implemented | [`src/time.asm`](src/time.asm) |
| ⌛ | [`timeout`](src/timeout.asm) | Runs a command with a time limit | Implemented | [`src/timeout.asm`](src/timeout.asm) |
| 👆 | [`touch`](src/touch.asm) | Changes file timestamps; creates file | Implemented | [`src/touch.asm`](src/touch.asm) |
| 🎮 | [`tput`](src/tput.asm) | Shows or uses the capabilities of a terminal | Implemented | [`src/tput.asm`](src/tput.asm) |
| 🔡 | [`tr`](src/tr.asm) | Translates or deletes characters | Implemented | [`src/tr.asm`](src/tr.asm) |
| ✅ | [`true`](src/true.asm) | Does nothing, but exits successfully | Implemented | [`src/true.asm`](src/true.asm) |
| 📏 | [`truncate`](src/truncate.asm) | Shrinks or extends a file to the specified size | Implemented | [`src/truncate.asm`](src/truncate.asm) |
| 🧶 | [`tsort`](src/tsort.asm) | Performs a topological sort | Implemented | [`src/tsort.asm`](src/tsort.asm) |
| 📺 | [`tty`](src/tty.asm) | Prints terminal name | Implemented | [`src/tty.asm`](src/tty.asm) |
| 🎭 | [`umask`](src/umask.asm) | Shows the file mode creation mask | Limited | [`src/umask.asm`](src/umask.asm) |
| 🚫 | [`unalias`](src/unalias.asm) | Remove alias definitions | Limited | [`src/unalias.asm`](src/unalias.asm) |
| 💻 | [`uname`](src/uname.asm) | Prints system information | Implemented | [`src/uname.asm`](src/uname.asm) |
| ⬅️ | [`unexpand`](src/unexpand.asm) | Converts spaces to tabs | Implemented | [`src/unexpand.asm`](src/unexpand.asm) |
| 🎯 | [`uniq`](src/uniq.asm) | Removes duplicate lines from a sorted file | Implemented | [`src/uniq.asm`](src/uniq.asm) |
| 🔓 | [`unlink`](src/unlink.asm) | Removes the specified file using the unlink function | Implemented | [`src/unlink.asm`](src/unlink.asm) |
| ⏰ | [`uptime`](src/uptime.asm) | Tells how long the system has been running | Implemented | [`src/uptime.asm`](src/uptime.asm) |
| 👨‍👩‍👧‍👦 | [`users`](src/users.asm) | Prints the user names of users currently logged in | Implemented | [`src/users.asm`](src/users.asm) |
| 📩 | [`uudecode`](src/uudecode.asm) | Decodes a file made by uuencode | Implemented | [`src/uudecode.asm`](src/uudecode.asm) |
| 📫 | [`uuencode`](src/uuencode.asm) | Encodes a binary file as text | Implemented | [`src/uuencode.asm`](src/uuencode.asm) |
| ⏳ | [`wait`](src/wait.asm) | Await process completion | Limited | [`src/wait.asm`](src/wait.asm) |
| 🔡 | [`wc`](src/wc.asm) | Prints the number of bytes, words, and lines in files | Implemented | [`src/wc.asm`](src/wc.asm) |
| 👨‍👨‍👧‍👧 | [`who`](src/who.asm) | Shows who is logged in | Implemented | [`src/who.asm`](src/who.asm) |
| 🙋 | [`whoami`](src/whoami.asm) | Prints the effective userid | Implemented | [`src/whoami.asm`](src/whoami.asm) |
| ✉️ | [`write`](src/write.asm) | Write to another user's terminal | Implemented | [`src/write.asm`](src/write.asm) |
| 🔨 | [`xargs`](src/xargs.asm) | Construct argument lists and invoke utility | Implemented | [`src/xargs.asm`](src/xargs.asm) |
| 🔁 | [`yes`](src/yes.asm) | Prints a string repeatedly | Implemented | [`src/yes.asm`](src/yes.asm) |

### Known limitations

- `alias`: Runs in a separate process and cannot act on the calling shell.
- `at`: After a reboot, queued jobs resume on the next invocation.
- `batch`: After a reboot, queued jobs resume on the next invocation.
- `cd`: Runs in a separate process and cannot act on the calling shell.
- `crontab`: After a reboot, queued jobs resume on the next invocation.
- `getopts`: Runs in a separate process and cannot act on the calling shell.
- `hash`: Runs in a separate process and cannot act on the calling shell.
- `lp`: After a reboot, queued jobs resume on the next invocation.
- `read`: Runs in a separate process and cannot act on the calling shell.
- `umask`: Runs in a separate process and cannot act on the calling shell.
- `unalias`: Runs in a separate process and cannot act on the calling shell.
- `wait`: Runs in a separate process and cannot act on the calling shell.

## 🧪 Testing
Install `bats` (1.5 or later), and get its helpers, unless your system has packages for them:
```
git clone --depth 1 https://github.com/bats-core/bats-support.git tests/test_helper/bats-support
git clone --depth 1 https://github.com/bats-core/bats-assert.git tests/test_helper/bats-assert
```
Then run:
```
make test
```
`scripts/baloo_toybox_tests.sh` runs the tests of Toybox against Baloo and prints a summary. Some of them fail, because they test options that are not implemented.

## 📊 Benchmark
Run `make` to build all binaries, then execute `tests/benchmark.sh` to compare a few Baloo programs against the system implementations using `hyperfine`.


## 📇 Catalog
The table above and the list of what is missing are made from `Baloo.json` by `make update-readme`; change them there.

## 📐 Formatting

Canonical style rules:
- No trailing whitespace in tracked text files.
- NASM labels/directives stay at column 0; instructions use 4-space indentation; inline comments are aligned to column 40.

Commands:
- Apply formatting: `make format`
- Validate formatting only: `make lint-format`
- Single file: `python3 scripts/asmfmt.py src/example.asm`

<hr>

<img src="assets/Baloo.jpg" title=" भालू "></img>
