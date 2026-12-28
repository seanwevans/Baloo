; src/groups.asm -- groups(1): print the ids of the groups you are in.
; Usage: groups
;
; The primary group comes first, as with "id -G".

    %include "include/sysdefs.inc"

    %define PROG "groups"

    %include "include/util.inc"
    %include "include/slurp.inc"

section .rodata
    optstring   db 0

section .text
global _start

_start:
    args_init
    mov     rdi, optstring
    call    getopt
    test    al, al
    jnz     .usage
    call    next_arg
    test    rax, rax
    jnz     .usage
    mov     eax, SYS_GETGID
    syscall
    mov     r12d, eax
    call    out_uint
    mov     eax, SYS_GETGROUPS          ;how many?
    xor     edi, edi
    xor     esi, esi
    syscall
    test    rax, rax
    js      .failed
    jz      .done
    mov     r13, rax
    lea     rdi, [rax*4]
    call    xalloc
    mov     rbx, rax
    mov     eax, SYS_GETGROUPS
    mov     rdi, r13
    mov     rsi, rbx
    syscall
    test    rax, rax
    js      .failed
    lea     r13, [rbx + rax*4]
.next:
    cmp     rbx, r13
    je      .done
    mov     r14d, [rbx]
    add     rbx, 4
    cmp     r14d, r12d
    je      .next
    mov     al, ' '
    call    out_byte
    mov     eax, r14d
    call    out_uint
    jmp     .next
.done:
    mov     al, 10
    call    out_byte
    finish  0
.failed:
    xor     edi, edi
    call    warn_errno
    finish  1
.usage:
    usage   1, "groups"
