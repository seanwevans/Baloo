; src/ngettext.asm -- ngettext(1): choose between singular and plural text.
; Usage: ngettext MSGID MSGID-PLURAL COUNT
; Prints MSGID when COUNT is 1 and MSGID-PLURAL otherwise. Message catalogs are
; not consulted, so this is what a program shows without a translation.

    %include "include/sysdefs.inc"

    %define PROG "ngettext"

    %include "include/util.inc"

section .text
global _start

_start:
    args_init
    call    next_arg
    mov     rbx, rax                    ;singular
    call    next_arg
    mov     r12, rax                    ;plural
    call    next_arg
    test    rax, rax
    jz      .usage
    mov     r13, rax
    call    next_arg
    test    rax, rax
    jnz     .usage
    mov     rdi, r13
    call    parse_uint
    jc      .badcount
    cmp     rax, 1
    cmove   r12, rbx
    mov     rsi, r12
    call    out_str
    mov     al, 10
    call    out_byte
    finish  0
.badcount:
    die     1, "invalid count"
.usage:
    usage   1, "ngettext MSGID MSGID-PLURAL COUNT"
