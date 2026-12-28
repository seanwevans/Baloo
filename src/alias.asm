; src/alias.asm -- alias(1): define aliases or show them.
; Usage: alias [NAME[=VALUE]...]
;
; Without operands every alias is shown, quoted for the shell; NAME alone shows
; that one. See include/aliases.inc for where they are kept, and why these do
; not take effect in the shell by themselves.

    %include "include/sysdefs.inc"

    %define PROG "alias"

    %include "include/util.inc"
    %include "include/aliases.inc"

section .bss
    changed     resb 1
    status      resb 1

section .rodata
    prefix      db "alias: ", 0
    unknown     db ": not found", 10, 0
    quoted      db "'\''"
    no_options  db 0

section .text
global _start

_start:
    args_init
    mov     rdi, no_options
    call    getopt                      ;there are none, but "--" may be there
    test    al, al
    jnz     .usage
    call    load_aliases
    call    next_arg
    test    rax, rax
    jnz     .operand

    mov     rbx, [al_text]
.list:
    cmp     rbx, [al_end]
    jae     .done
    mov     rax, rbx
    xor     ecx, ecx
.length:
    cmp     byte [rbx + rcx], 10
    je      .listed
    inc     rcx
    jmp     .length
.listed:
    lea     rbx, [rbx + rcx + 1]
    call    show
    jmp     .list

.operand:
    mov     rbx, rax
    xor     edx, edx                    ;length of NAME
.name:
    mov     al, [rbx + rdx]
    test    al, al
    jz      .query
    cmp     al, '='
    je      .define
    cmp     al, 10
    je      .badname
    inc     rdx
    jmp     .name
.query:
    mov     rdi, rbx
    call    find_alias
    jc      .unknown
    call    show
    jmp     .next
.unknown:
    mov     rsi, prefix
    call    err_str
    mov     rsi, rbx
    call    err_str
    mov     rsi, unknown
    call    err_str
    mov     byte [status], 1
    jmp     .next
.define:
    test    rdx, rdx
    jz      .badname
    mov     rcx, rdx                    ;a line cannot hold a newline
.value:
    mov     al, [rbx + rcx]
    cmp     al, 10
    je      .badvalue
    inc     rcx
    test    al, al
    jnz     .value
    mov     r12, rcx                    ;length with the newline to come
    mov     rdi, rbx
    call    find_alias
    jc      .append
    call    drop_alias
.append:
    call    grow
    mov     rdi, [al_end]
    mov     rsi, rbx
    lea     rcx, [r12 - 1]
    rep     movsb
    mov     byte [rdi], 10
    inc     rdi
    mov     [al_end], rdi
    mov     byte [changed], 1
.next:
    call    next_arg
    test    rax, rax
    jnz     .operand
    cmp     byte [changed], 0
    je      .done
    call    save_aliases
.done:
    movzx   edi, byte [status]
    jmp     finish_rdi
.badname:
    die     1, "invalid alias name"
.badvalue:
    die     1, "a value cannot contain a newline"
.usage:
    usage   1, "alias [NAME[=VALUE]...]"

; grow: copy the text to a buffer with room for r12 more bytes
grow:
    mov     rdi, [al_end]
    sub     rdi, [al_text]
    push    rdi
    add     rdi, r12
    call    xalloc
    pop     rcx
    mov     rdi, rax
    mov     rsi, [al_text]
    mov     [al_text], rax
    rep     movsb
    mov     [al_end], rdi
    ret

; show: print the line rax, rcx as NAME='VALUE'
show:
    push    rbx
    push    r12
    mov     rbx, rax
    lea     r12, [rax + rcx]
.name:
    cmp     rbx, r12
    jae     .end
    mov     al, [rbx]
    inc     rbx
    cmp     al, '='
    je      .named
    call    out_byte
    jmp     .name
.named:
    call    out_byte
    mov     al, "'"
    call    out_byte
.value:
    cmp     rbx, r12
    jae     .close
    mov     al, [rbx]
    inc     rbx
    cmp     al, "'"
    je      .quote
    call    out_byte
    jmp     .value
.quote:
    mov     rsi, quoted
    mov     edx, 4
    call    out_buf
    jmp     .value
.close:
    mov     al, "'"
    call    out_byte
.end:
    mov     al, 10
    call    out_byte
    pop     r12
    pop     rbx
    ret
