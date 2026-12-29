# Developing Baloo

Each top-level file in src builds one ELF executable. NASM expands includes
at assembly time and ld links one object. Start with src/true.asm for the
entry point and src/cat.asm for I/O. The kernel places argc, argv and envp
on the initial process stack. There is no C startup code.

## Shared helper conventions

Read include/util.inc before adding a helper. Define PROG before including
it. Pass integer arguments in rdi, rsi, rdx, rcx, r8 and r9 unless the
routine documents another contract. Preserve rbx, rbp and r12–r15 for
shared helpers. Document results, flags, clobbers and buffer ownership at
the label. Keep the stack balanced and align rsp to 16 bytes before calls
that require the System V ABI.

For Linux syscalls put the number in rax and argument four in r10.
The syscall instruction overwrites rcx and r11. Check for negative errno
results. Handle short writes with write_all and check its carry flag.
Pointers into the slurp buffer can become invalid after growth. Use offsets
across calls and reload the base. Prefer streaming when the operation can
produce output before EOF.

## Adding a command

1. Add src/NAME.asm with usage, supported flags and important differences.
2. Build with `make bin/NAME`. Invoke the local binary by explicit path.
3. Add tests/NAME.bats using `load common`. Cover stdout, diagnostics, status
   and a failure case. Include an open-pipe test for streaming behavior.
4. Add the catalog entry in Baloo.json. Use pending for a planned command,
   implemented once its source exists, and missing for a specific limitation.
   Run `make update-readme` and review the diff.
5. Run `make lint-format check-readme-links` and `(umask 022 && make test)`.
   Use strace and the distribution locale sources for tests that require them.
   Report skips separately. Add independent comparisons for supported options.

## Release checklist

Prioritize compatibility fixes and regression coverage before adding commands.
For a numbered release, record the exact commit, Linux architecture, tool
versions, test counts, known limitations and installation changes. Build in
a fresh checkout, stage with `make install DESTDIR="$(mktemp -d)"`, and
verify the staged programs. Review differences against the prior release,
including unsupported options. Agree on support scope in SECURITY.md before
tagging or publishing. The current default branch remains the supported line.
