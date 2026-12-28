; src/ngettext.asm -- ngettext(1): translate a text that depends on a number.
; Usage: ngettext [-eE] [-c CONTEXT] [-d DOMAIN] [DOMAIN] MSGID PLURAL COUNT
;   -c  the context of the text, when it needs one
;   -d  the message catalog, instead of $TEXTDOMAIN
;   -e  replace \n and the like in MSGID and PLURAL
;   -E  does nothing
;
; Prints the translation of MSGID with the right form for COUNT, or without a
; translation MSGID when COUNT is 1 and PLURAL otherwise. No newline follows.
; include/catalog.inc says which catalogs are used.

    %include "include/sysdefs.inc"

    %define PROG "ngettext"

    %include "include/util.inc"
    %include "include/slurp.inc"
    %include "include/longopts.inc"
    %include "include/catalog.inc"

section .bss
    domain      resq 1
    context     resq 1
    expand      resb 1

section .rodata
    optstring   db "c:d:eEn", 0
    longnames   db "context", 0, "c", "domain", 0, "d", 0
    s_TEXTDOMAIN db "TEXTDOMAIN=", 0

section .text
global _start

; rbx = MSGID, r12 = PLURAL, r13 = COUNT
_start:
    args_init
    mov     rdi, optstring
    mov     rsi, longnames
    mov     edx, 1
    mov     ecx, 1
    call    long_args
.option:
    mov     rdi, optstring
    call    getopt
    test    al, al
    jz      .operands
    cmp     al, 'c'
    je      .context
    cmp     al, 'd'
    je      .domain
    cmp     al, 'e'
    je      .expand
    cmp     al, 'E'
    je      .option
    cmp     al, 'n'
    je      .option
.usage:
    usage   1, "ngettext [-eE] [-c CONTEXT] [-d DOMAIN] [DOMAIN] MSGID PLURAL COUNT"
.context:
    mov     rax, [opt_arg]
    mov     [context], rax
    jmp     .option
.domain:
    mov     rax, [opt_arg]
    mov     [domain], rax
    jmp     .option
.expand:
    mov     byte [expand], 1
    jmp     .option

.operands:
    call    next_arg
    mov     rbx, rax
    call    next_arg
    mov     r12, rax
    call    next_arg
    mov     r13, rax
    test    rax, rax
    jz      .usage
    call    next_arg
    test    rax, rax
    jz      .count
    mov     [domain], rbx               ;there are four
    mov     rbx, r12
    mov     r12, r13
    mov     r13, rax
    call    next_arg
    test    rax, rax
    jnz     .usage
.count:
    mov     rdi, r13
    call    parse_uint
    jc      .bad_count
    mov     r13, rax
    cmp     byte [expand], 0
    je      .find
    mov     rdi, rbx
    xor     esi, esi
    call    expand_escapes
    mov     rdi, r12
    xor     esi, esi
    call    expand_escapes
.find:
    mov     rdi, [domain]
    test    rdi, rdi
    jnz     .open
    mov     rdi, s_TEXTDOMAIN
    call    cat_variable
    jz      .untranslated
    mov     rdi, rax
.open:
    call    catalog_open
    mov     rdi, rbx
    mov     rsi, [context]
    mov     rdx, r13
    mov     ecx, 1
    call    catalog_find
    test    rax, rax
    jz      .untranslated
    mov     rsi, rax
    call    out_buf
    finish  0
.untranslated:
    cmp     r13, 1
    cmove   r12, rbx
    mov     rsi, r12
    call    out_str
    finish  0
.bad_count:
    die     1, "invalid count"
