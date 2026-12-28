; src/chroot.asm -- chroot(1): run a command with another root directory.
; Usage: chroot DIRECTORY [COMMAND [ARG...]]
;
; Without COMMAND, $SHELL (or /bin/sh) is run. Exits 127 when the command is
; not found, 126 when it cannot be run, and 125 when chroot itself fails.

    %include "include/sysdefs.inc"

    %define PROG "chroot"

    %include "include/util.inc"
    %include "include/shellcmd.inc"

section .rodata
    root_path   db "/", 0

section .text
global _start

_start:
    args_init
    call    next_arg
    test    rax, rax
    jz      .usage
    mov     rbx, rax
    mov     eax, SYS_CHROOT
    mov     rdi, rbx
    syscall
    test    rax, rax
    js      .fail
    mov     rbx, root_path
    mov     eax, SYS_CHDIR
    mov     rdi, rbx
    syscall
    test    rax, rax
    js      .fail
    mov     rcx, [opt_idx]
    cmp     rcx, [opt_argc]
    jge     .shell
    mov     rax, [opt_argv]
    lea     rdi, [rax + rcx*8]
    jmp     exec_or_die
.shell:
    call    find_shell
    mov     [shell_argv], rax
    mov     rdi, shell_argv
    jmp     exec_or_die
.fail:
    mov     rdi, rbx
    call    warn_errno
    finish  125
.usage:
    usage   125, "chroot DIRECTORY [COMMAND [ARG...]]"
