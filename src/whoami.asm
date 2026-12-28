; src/whoami.asm -- whoami(1): print the effective user's name.

    %include "include/sysdefs.inc"

    %define PROG "whoami"

    %include "include/util.inc"
    %include "include/accounts.inc"

section .text
global _start

_start:
    args_init
    call    next_arg
    test    rax, rax
    jnz     .usage
    mov     eax, SYS_GETEUID
    syscall
    mov     edi, eax
    call    uid_name
    jc      .unknown
    call    out_buf
    mov     al, 10
    call    out_byte
    finish  0
.unknown:
    die     1, "cannot find a name for the effective user ID"
.usage:
    usage   1, "whoami"
