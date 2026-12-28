; src/getopts.asm -- getopts(1): put command line options in a standard form.
; Usage: getopts OPTSTRING [ARG...]
;
; The shell builtin sets variables in the shell, which a program cannot do.
; This prints the options one by one, each with its argument, then "--" and
; the operands. An option that is not in OPTSTRING, or that lacks its argument,
; is reported and makes the exit status 1. The words are not quoted, so
; arguments that contain blanks cannot be told apart afterwards.

    %include "include/sysdefs.inc"

    %define PROG "getopts"

    %include "include/util.inc"

section .text
global _start

_start:
    args_init
    call    next_arg
    test    rax, rax
    jz      .usage
    mov     rbx, rax                    ;OPTSTRING
.option:
    mov     rdi, rbx
    call    getopt
    test    al, al
    jz      .operands
    cmp     al, '?'
    je      .bad
    mov     r12d, eax
    mov     al, '-'
    call    out_byte
    mov     eax, r12d
    call    out_byte
    mov     al, ' '
    call    out_byte
    mov     rcx, rbx                    ;does it take an argument?
.find:
    mov     al, [rcx]
    inc     rcx
    cmp     al, r12b
    jne     .find
    cmp     byte [rcx], ':'
    jne     .option
    mov     rsi, [opt_arg]
    call    out_str
    mov     al, ' '
    call    out_byte
    jmp     .option
.operands:
    mov     al, '-'
    call    out_byte
    mov     al, '-'
    call    out_byte
.operand:
    call    next_arg
    test    rax, rax
    jz      .end
    mov     rbx, rax
    mov     al, ' '
    call    out_byte
    mov     rsi, rbx
    call    out_str
    jmp     .operand
.end:
    mov     al, 10
    call    out_byte
    finish  0
.bad:
    mov     eax, SYS_EXIT               ;without the options printed so far
    mov     edi, 1
    syscall
.usage:
    usage   1, "getopts OPTSTRING [ARG...]"
