; src/command.asm -- command(1): run a utility found through PATH.
; Usage: command [--] UTILITY [ARGUMENT...]
; Exits 127 when UTILITY is not found and 126 when it cannot be run.

    %include "include/sysdefs.inc"

    %define PROG "command"

    %include "include/util.inc"

section .rodata
    optstring   db 0

section .text
global _start

_start:
    args_init
    mov     rdi, optstring
    call    getopt
    test    al, al
    jnz     .usage
    mov     rcx, [opt_idx]
    cmp     rcx, [opt_argc]
    jge     .nothing
    mov     rax, [opt_argv]
    lea     rdi, [rax + rcx*8]
    jmp     exec_or_die
.nothing:
    finish  0
.usage:
    usage   2, "command [--] UTILITY [ARGUMENT...]"
