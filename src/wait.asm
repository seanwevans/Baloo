; src/wait.asm -- wait(1): await process completion.
; Usage: wait [PID...]
;
; Only a child can be waited for. With no operand every child is; with some,
; the exit status is the last one's (128 + N when signal N ended it), or 127
; when that is not a child of this process.

    %include "include/sysdefs.inc"

    %define PROG "wait"

    %include "include/util.inc"

section .bss
    status      resd 1

section .text
global _start

_start:
    args_init
    call    next_arg
    test    rax, rax
    jnz     .operand
.all:
    mov     rdi, -1
    call    wait_pid
    cmp     rax, -EINTR
    je      .all
    test    rax, rax
    jns     .all
    finish  0
.operand:
    mov     r12, rax
    mov     rdi, rax
    call    parse_uint
    jc      .bad
    test    rax, rax
    jz      .bad
    mov     ebx, eax
.again:
    mov     edi, ebx
    call    wait_pid
    cmp     rax, -EINTR
    je      .again
    test    rax, rax
    js      .notchild
    mov     r13d, [status]
    mov     eax, r13d
    shr     r13d, 8
    and     r13d, 0xff
    and     eax, 0x7f
    jz      .next
    lea     r13d, [rax + 128]
    jmp     .next
.notchild:
    mov     rdi, r12
    call    warn_errno
    mov     r13d, 127
.next:
    call    next_arg
    test    rax, rax
    jnz     .operand
    finish  r13
.bad:
    usage   2, "wait [PID...]"

wait_pid:
    mov     eax, SYS_WAIT4
    mov     rsi, status
    xor     edx, edx
    xor     r10d, r10d
    syscall
    ret
