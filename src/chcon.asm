; src/chcon.asm -- chcon(1): change the SELinux security context of files.
; Usage: chcon CONTEXT FILE...

    %include "include/sysdefs.inc"

    %define PROG "chcon"

    %include "include/util.inc"

section .bss
    status      resb 1

section .rodata
    optstring   db 0
    attribute   db "security.selinux", 0

section .text
global _start

; r12 = context, r13 = its size with the NUL, rbx = file
_start:
    args_init
    mov     rdi, optstring
    call    getopt
    test    al, al
    jnz     .usage
    call    next_arg
    test    rax, rax
    jz      .usage
    mov     r12, rax
    xor     r13d, r13d
.length:
    inc     r13
    cmp     byte [r12 + r13 - 1], 0
    jne     .length
    call    next_arg
    test    rax, rax
    jz      .usage
.file:
    mov     rbx, rax
    mov     eax, SYS_SETXATTR
    mov     rdi, rbx
    mov     rsi, attribute
    mov     rdx, r12
    mov     r10, r13
    xor     r8d, r8d
    syscall
    test    rax, rax
    jns     .next
    mov     rdi, rbx
    call    warn_errno
    mov     byte [status], 1
.next:
    call    next_arg
    test    rax, rax
    jnz     .file
    movzx   edi, byte [status]
    jmp     finish_rdi
.usage:
    usage   1, "chcon CONTEXT FILE..."
