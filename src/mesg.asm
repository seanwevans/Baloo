; src/mesg.asm -- mesg(1): let others write to your terminal, or not.
; Usage: mesg [y|n]
;
; The terminal is the first of standard input, output and error that is one,
; and permission is its group write bit. Exits 0 when messages are allowed, 1
; when they are not, and 2 when there is no terminal to ask about.

    %include "include/sysdefs.inc"

    %define PROG "mesg"

    %include "include/util.inc"

    %define SYS_FSTAT 5
    %define SYS_FCHMOD 91
    %define TCGETS 0x5401

section .bss
    stat_buf    resb 144
    termios     resb 64

section .rodata
    is_y        db "is y", 10, 0
    is_n        db "is n", 10, 0

section .text
global _start

_start:
    args_init
    xor     ebx, ebx
.find:
    mov     eax, SYS_IOCTL
    mov     edi, ebx
    mov     esi, TCGETS
    mov     rdx, termios
    syscall
    test    rax, rax
    jns     .terminal
    inc     ebx
    cmp     ebx, 3
    jb      .find
    die     2, "not a terminal"
.terminal:
    mov     eax, SYS_FSTAT
    mov     edi, ebx
    mov     rsi, stat_buf
    syscall
    test    rax, rax
    js      .fail
    mov     r12d, [stat_buf + 24]       ;st_mode
    and     r12d, 0o7777
    call    next_arg
    test    rax, rax
    jz      .show
    mov     r13, rax
    call    next_arg
    test    rax, rax
    jnz     .usage
    cmp     word [r13], 'y'
    je      .allow
    cmp     word [r13], 'n'
    jne     .usage
    and     r12d, ~(S_IWGRP | S_IWOTH)
    mov     r13d, 1
    jmp     .change
.allow:
    or      r12d, S_IWGRP
    xor     r13d, r13d
.change:
    mov     eax, SYS_FCHMOD
    mov     edi, ebx
    mov     esi, r12d
    syscall
    test    rax, rax
    js      .fail
    finish  r13
.show:
    test    r12d, S_IWGRP
    jz      .no
    mov     rsi, is_y
    call    out_str
    finish  0
.no:
    mov     rsi, is_n
    call    out_str
    finish  1
.fail:
    xor     edi, edi
    call    warn_errno
    finish  2
.usage:
    usage   2, "mesg [y|n]"
