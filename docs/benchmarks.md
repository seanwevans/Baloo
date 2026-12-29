# Compatibility and benchmark protocol

After `make`, run `python3 tests/compare.py` on Linux with GNU tools in
`/usr/bin`. CI requires all cases in the versioned CASES list to match stdout
and exit status. Each data filter gets an empty file, 131 bytes and 1 MiB
of repeated text. Tests use the C locale. This baseline covers specific
invocations only. It does not check diagnostics, streaming latency or POSIX
conformance. Add a case when fixing a difference. Review removals as changes
to the supported behavior. Toybox's wider upstream suite is informational.

Run `bash tests/benchmark.sh` for 11 repetitions or pass `--runs 31`.
Use `--also busybox` or `--also toybox` when installed in /usr/bin. A missing
applet or mismatched result stops the comparison. Each verification run writes
to a temporary file before timing starts. Timed runs use the same seekable
input, rotate execution order and discard stdout. The median includes Python
process launch and waiting overhead. No shell runs inside the timer.

## Example measurements

Baloo f875036 on a shared Linux 6.18.64 x86_64 cloud machine, GNU coreutils
9.7, 11 runs, 1 MiB input. Values are elapsed milliseconds.

| Command | Baloo | GNU |
| --- | ---: | ---: |
| cat | 0.872 | 3.257 |
| base64 | 8.743 | 4.025 |
| uniq | 3.447 | 8.071 |

The relative cost changes by command. These are observations on one host.
Repeat locally before drawing conclusions about speed. Use `strace -c`
separately for syscall counts, `/usr/bin/time -v` for peak RSS, and
`perf stat` where hardware counters are available. Tracing distorts timing.
