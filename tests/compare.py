"""Run the checked-in GNU compatibility baseline, optionally timing each case."""
import argparse
import hashlib
import os
from pathlib import Path
import platform
import statistics
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
# Command, arguments, expected status. Each case also checks stdout byte for byte.
CASES = [
    ("true", [], 0), ("false", [], 1), ("echo", ["hello"], 0),
    ("cat", [], 0), ("base64", [], 0), ("wc", ["-c"], 0),
    ("head", ["-n", "7"], 0), ("tail", ["-n", "9"], 0),
    ("tail", ["-c", "+13"], 0), ("grep", ["alpha"], 0),
    ("grep", ["absent"], 1), ("cut", ["-d:", "-f2"], 0),
    ("tr", ["a-z", "A-Z"], 0), ("uniq", [], 0),
]


def measure(command, source, sink, status):
    source.seek(0)
    start = time.perf_counter_ns()
    result = subprocess.run(command, stdin=source, stdout=sink, stderr=subprocess.PIPE, timeout=30)
    elapsed = time.perf_counter_ns() - start
    if result.returncode != status:
        raise SystemExit(f"{command}: expected {status}, got {result.returncode}")
    return elapsed


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--runs", type=int, default=0, help="timed repetitions after verification")
    parser.add_argument("--also", action="append", choices=["busybox", "toybox"], default=[])
    args = parser.parse_args()
    if args.runs < 0:
        parser.error("runs must be nonnegative")
    os.environ["LC_ALL"] = "C"
    print(platform.platform(), subprocess.check_output(
        ["/usr/bin/true", "--version"], text=True).splitlines()[0])
    count = 0
    for name, flags, status in CASES:
        commands = [[f"/usr/bin/{name}", *flags], [str(ROOT / "bin" / name), *flags]]
        commands += [[f"/usr/bin/{tool}", name, *flags] for tool in args.also]
        sizes = [0] if name in ("true", "false", "echo") else [0, 131, 1048576]
        for size in sizes:
            expected = 1 if name == "grep" and not size else status
            with tempfile.TemporaryFile() as source:
                row = b"alpha:42\nbeta:1\nbeta:1\n"
                source.write((row * (size // len(row) + 1))[:size])
                outputs = []
                for cmd in commands:
                    with tempfile.TemporaryFile() as output:
                        measure(cmd, source, output, expected)
                        output.seek(0)
                        outputs.append(hashlib.sha256(output.read()).digest())
                    if outputs[-1] != outputs[0]:
                        raise SystemExit(f"{cmd}: output differs at {size} bytes")
                count += 1
                if args.runs:
                    samples = [[] for _ in commands]
                    for i in range(args.runs):
                        for j in range(len(commands)):
                            k = (i + j) % len(commands)
                            samples[k].append(measure(commands[k], source, subprocess.DEVNULL, expected))
                    for cmd, times in zip(commands, samples):
                        print(f"{size:8} B {statistics.median(times)/1e6:9.3f} ms {' '.join(cmd)}")
    print(f"{count} cases matched GNU stdout and exit status")


if __name__ == "__main__":
    main()
