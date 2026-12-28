; src/printenv.asm -- printenv(1): print the environment, or named variables.
; Usage: printenv [NAME...]
; Exits 1 when any NAME is not set.

    %include "include/sysdefs.inc"

    %define PROG "printenv"

    %include "include/util.inc"

section .text
global _start

_start:
    args_init
    xor     r14d, r14d                  ;exit status
    call    next_arg
    test    rax, rax
    jnz     .name
    mov     rbx, [opt_envp]
.all:
    mov     rsi, [rbx]
    test    rsi, rsi
    jz      .done
    call    out_line
    add     rbx, 8
    jmp     .all

.name:
    mov     r12, rax
    mov     rbx, [opt_envp]
    xor     r13d, r13d                  ;set once found
.entry:
    mov     rsi, [rbx]
    test    rsi, rsi
    jz      .searched
    add     rbx, 8
    xor     ecx, ecx
.cmp:
    mov     al, [r12 + rcx]
    test    al, al
    jz      .end
    cmp     al, '='                     ;no name contains one
    je      .entry
    cmp     al, [rsi + rcx]
    jne     .entry
    inc     rcx
    jmp     .cmp
.end:
    cmp     byte [rsi + rcx], '='
    jne     .entry
    lea     rsi, [rsi + rcx + 1]
    call    out_line
    inc     r13d
.searched:
    test    r13d, r13d
    jnz     .next
    mov     r14d, 1
.next:
    call    next_arg
    test    rax, rax
    jnz     .name
.done:
    finish  r14

out_line:
    call    out_str
    mov     al, 10
    jmp     out_byte
