; src/cd.asm -- cd(1): check that a directory can be entered.
; Usage: cd [DIRECTORY]      (default $HOME)
;
; The working directory belongs to a process, so this cannot move the shell
; that ran it; as POSIX has it, the exit status tells whether cd would work.

    %include "include/sysdefs.inc"

    %define PROG "cd"

    %include "include/util.inc"

section .rodata
    home_key    db "HOME=", 0

section .text
global _start

_start:
    args_init
    cmp     qword [opt_argc], 2
    jg      .usage
    call    next_arg
    test    rax, rax
    jnz     .go
    mov     rdi, home_key
    mov     rsi, [opt_envp]
    call    __find_env
    test    rax, rax
    jz      .nohome
.go:
    mov     rbx, rax
    mov     rdi, rax
    mov     eax, SYS_CHDIR
    syscall
    test    rax, rax
    js      .fail
    finish  0
.fail:
    mov     rdi, rbx
    call    warn_errno
    finish  1
.nohome:
    die     1, "HOME not set"
.usage:
    usage   1, "cd [DIRECTORY]"
