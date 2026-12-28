; src/umask.asm -- umask(1): print the file mode creation mask.
; Usage: umask [MODE]
;
; MODE is octal. A mask belongs to a process, so setting one here only checks
; that MODE is valid; a shell has to use its own builtin to change its mask.

    %include "include/sysdefs.inc"

    %define PROG "umask"

    %include "include/util.inc"

section .text
global _start

_start:
    args_init
    call    next_arg
    test    rax, rax
    jnz     .set
    mov     eax, SYS_UMASK              ;reading it means replacing it
    xor     edi, edi
    syscall
    mov     ebx, eax
    mov     r12d, 9
.digit:
    mov     ecx, r12d
    mov     eax, ebx
    shr     eax, cl
    and     eax, 7
    add     al, '0'
    call    out_byte
    sub     r12d, 3
    jns     .digit
    mov     al, 10
    call    out_byte
    finish  0
.set:
    mov     rsi, rax
    call    next_arg
    test    rax, rax
    jnz     .usage
    xor     edi, edi
    cmp     byte [rsi], 0
    je      .bad
.parse:
    movzx   ecx, byte [rsi]
    test    ecx, ecx
    jz      .apply
    sub     ecx, '0'
    cmp     ecx, 7
    ja      .bad
    lea     edi, [rcx + rdi*8]
    cmp     edi, 0o777
    ja      .bad
    inc     rsi
    jmp     .parse
.apply:
    mov     eax, SYS_UMASK
    syscall
    finish  0
.bad:
    die     1, "invalid mode"
.usage:
    usage   1, "umask [MODE]"
