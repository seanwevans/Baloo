; src/rmdir.asm -- rmdir(1): remove empty directories.
; Usage: rmdir [-pv] DIR...
;   -p  remove the directories that lead to DIR as well
;   -v  say what is removed

    %include "include/sysdefs.inc"

    %define PROG "rmdir"

    %include "include/util.inc"
    %include "include/permute.inc"
    %include "include/paths.inc"

section .bss
    opt_p       resb 1
    opt_v       resb 1
    status      resb 1

section .rodata
    optstring   db "pv", 0
    v_pre       db "rmdir: removing directory, '", 0
    v_post      db "'", 10, 0

section .text
global _start

_start:
    args_init
.options:
    mov     rdi, optstring
    call    getopt_any
    test    al, al
    jz      .parsed
    cmp     al, '?'
    je      .usage
    cmp     al, 'p'
    je      .p
    mov     byte [opt_v], 1
    jmp     .options
.p:
    mov     byte [opt_p], 1
    jmp     .options
.parsed:
    call    next_arg
    test    rax, rax
    jz      .usage
.operand:
    mov     rbx, rax
.remove:
    cmp     byte [opt_v], 0
    je      .quiet
    mov     rsi, v_pre
    call    out_str
    mov     rsi, rbx
    call    out_str
    mov     rsi, v_post
    call    out_str
.quiet:
    mov     eax, SYS_RMDIR
    mov     rdi, rbx
    syscall
    test    rax, rax
    js      .fail
    cmp     byte [opt_p], 0
    je      .next
    mov     rdi, rbx                    ;go on with the directory it was in
    call    base_name
    cmp     rsi, rbx
    je      .next
.slashes:
    dec     rsi
    cmp     rsi, rbx
    je      .next                       ;that is the root
    cmp     byte [rsi - 1], '/'
    je      .slashes
    mov     byte [rsi], 0
    jmp     .remove
.fail:
    mov     rdi, rbx
    call    warn_errno
    mov     byte [status], 1
.next:
    call    next_arg
    test    rax, rax
    jnz     .operand
    movzx   edi, byte [status]
    jmp     finish_rdi
.usage:
    usage   1, "rmdir [-pv] DIR..."
