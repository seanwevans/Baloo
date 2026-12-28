; src/unalias.asm -- unalias(1): remove aliases made with alias(1).
; Usage: unalias NAME...
;        unalias -a      (all of them)

    %include "include/sysdefs.inc"

    %define PROG "unalias"

    %include "include/util.inc"
    %include "include/aliases.inc"

section .bss
    opt_a       resb 1
    status      resb 1

section .rodata
    optstring   db "a", 0
    prefix      db "unalias: ", 0
    unknown     db ": not found", 10, 0

section .text
global _start

_start:
    args_init
.options:
    mov     rdi, optstring
    call    getopt
    test    al, al
    jz      .parsed
    cmp     al, 'a'
    jne     .usage
    mov     byte [opt_a], 1
    jmp     .options
.parsed:
    call    next_arg
    mov     rbx, rax
    test    rax, rax
    setnz   al
    cmp     al, [opt_a]                 ;names or -a, not both
    je      .usage
    call    load_aliases
    test    rbx, rbx
    jz      .all
.name:
    xor     edx, edx
.length:
    cmp     byte [rbx + rdx], 0
    je      .find
    inc     rdx
    jmp     .length
.find:
    mov     rdi, rbx
    call    find_alias
    jc      .unknown
    call    drop_alias
    jmp     .next
.unknown:
    mov     rsi, prefix
    call    err_str
    mov     rsi, rbx
    call    err_str
    mov     rsi, unknown
    call    err_str
    mov     byte [status], 1
.next:
    call    next_arg
    mov     rbx, rax
    test    rax, rax
    jnz     .name
    jmp     .save
.all:
    mov     rax, [al_text]
    mov     [al_end], rax
.save:
    call    save_aliases
    movzx   edi, byte [status]
    jmp     finish_rdi
.usage:
    usage   1, "unalias -a | NAME..."
