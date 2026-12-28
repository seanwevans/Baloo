; src/locale.asm -- locale(1): show which locale settings are in effect.
; Usage: locale
;
; Values in quotes are not set by themselves, but follow from LC_ALL or LANG.
; Baloo's utilities work the same in all locales.

    %include "include/sysdefs.inc"

    %define PROG "locale"

    %include "include/util.inc"

section .rodata
    optstring   db 0
    s_all       db "LC_ALL", 0
    s_lang      db "LANG", 0
    s_language  db "LANGUAGE", 0
    s_posix     db "POSIX", 0
    categories  db "LC_CTYPE", 0, "LC_NUMERIC", 0, "LC_TIME", 0, "LC_COLLATE", 0
    db "LC_MONETARY", 0, "LC_MESSAGES", 0, "LC_PAPER", 0, "LC_NAME", 0
    db "LC_ADDRESS", 0, "LC_TELEPHONE", 0, "LC_MEASUREMENT", 0
    db "LC_IDENTIFICATION", 0, 0

section .text
global _start

; rbx = name, r12 = value of LC_ALL, r13 = value of LANG, 0 when not set
_start:
    args_init
    mov     rdi, optstring
    call    getopt
    test    al, al
    jnz     .usage
    call    next_arg
    test    rax, rax
    jnz     .usage
    mov     rdi, s_all
    call    value_of
    mov     r12, rax
    mov     rdi, s_lang
    call    value_of
    mov     r13, rax
    mov     rbx, s_lang
    call    plain
    mov     rbx, s_language
    mov     rdi, rbx
    call    value_of
    call    plain
    mov     rbx, categories
.category:
    mov     rsi, r12
    test    r12, r12
    jnz     .implied
    mov     rdi, rbx
    call    value_of
    test    rax, rax
    jnz     .own
    mov     rsi, r13
    test    r13, r13
    jnz     .implied
    mov     rsi, s_posix
.implied:
    push    rsi
    call    name
    mov     al, '"'
    call    out_byte
    pop     rsi
    call    out_str
    mov     al, '"'
    call    out_byte
    mov     al, 10
    call    out_byte
    jmp     .next
.own:
    call    plain
.next:
    inc     rbx
    cmp     byte [rbx - 1], 0
    jne     .next
    cmp     byte [rbx], 0
    jne     .category
    mov     rbx, s_all
    mov     rax, r12
    call    plain
    finish  0
.usage:
    usage   1, "locale"

; name: print the name rbx and "="
name:
    mov     rsi, rbx
    call    out_str
    mov     al, '='
    jmp     out_byte

; plain: print a line with the name rbx and the value rax
plain:
    push    rax
    call    name
    pop     rsi
    test    rsi, rsi
    jz      .end
    call    out_str
.end:
    mov     al, 10
    jmp     out_byte

; value_of: the environment variable rdi -> rax, 0 when unset or empty
value_of:
    mov     rdx, [opt_envp]
.next:
    mov     rsi, [rdx]
    add     rdx, 8
    test    rsi, rsi
    jz      .none
    xor     ecx, ecx
.char:
    mov     al, [rdi + rcx]
    test    al, al
    jz      .end
    cmp     al, [rsi + rcx]
    jne     .next
    inc     ecx
    jmp     .char
.end:
    cmp     byte [rsi + rcx], '='
    jne     .next
    lea     rax, [rsi + rcx + 1]
    cmp     byte [rax], 0
    jne     .out
.none:
    xor     eax, eax
.out:
    ret
