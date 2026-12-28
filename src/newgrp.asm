; src/newgrp.asm -- newgrp(1): start a shell, or a command, in another group.
; Usage: newgrp GROUP [COMMAND [ARG...]]
; GROUP is a group name or number. This is not a setuid program, so the group
; has to be one the kernel already lets the caller switch to.

    %include "include/sysdefs.inc"

    %define PROG "newgrp"

    %include "include/util.inc"
    %include "include/accounts.inc"
    %include "include/shellcmd.inc"

section .rodata
    no_group    db ": no such group", 10, 0

section .text
global _start

_start:
    args_init
    call    next_arg
    test    rax, rax
    jz      .usage
    mov     rbx, rax
    mov     rdi, rax
    call    group_id
    jc      .unknown
    mov     rdi, rax
    mov     eax, SYS_SETGID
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
.unknown:
    mov     rsi, util_prog
    call    err_str
    mov     rsi, util_colon
    call    err_str
    mov     rsi, rbx
    call    err_str
    mov     rsi, no_group
    call    err_str
    finish  1
.fail:
    mov     rdi, rbx
    call    warn_errno
    finish  1
.usage:
    usage   1, "newgrp GROUP [COMMAND [ARG...]]"
