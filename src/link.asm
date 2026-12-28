; src/link.asm -- link(1): make a hard link with link(2) and nothing else.
; Usage: link OLDPATH NEWPATH

    %include "include/sysdefs.inc"

    %define PROG "link"

    %include "include/util.inc"

section .text
global _start

_start:
    args_init
    cmp     qword [opt_argc], 3
    jne     .usage
    call    next_arg
    mov     rbx, rax
    call    next_arg
    mov     r12, rax
    mov     eax, SYS_LINK
    mov     rdi, rbx
    mov     rsi, r12
    syscall
    test    rax, rax
    js      .fail
    finish  0
.fail:
    mov     rdi, r12
    call    warn_errno
    finish  1
.usage:
    usage   1, "link OLDPATH NEWPATH"
