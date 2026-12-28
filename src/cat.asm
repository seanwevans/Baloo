; src/cat.asm -- cat(1): concatenate files ("-" or no operand is standard
; input) to standard output.
; Usage: cat [-u] [FILE...]

    %include "include/sysdefs.inc"

    %define PROG "cat"

    %include "include/util.inc"

    %define BUFFER_SIZE 131072

section .bss
    buffer      resb BUFFER_SIZE

section .rodata
    optstring   db "u", 0               ;output is never buffered, so -u is moot
    dash        db "-", 0

section .text
global _start

_start:
    args_init
.options:
    mov     rdi, optstring
    call    getopt
    cmp     al, 'u'
    je      .options
    cmp     al, '?'
    je      .usage
    xor     r14d, r14d                  ;exit status
    call    next_arg
    test    rax, rax
    jnz     .file
    mov     rax, dash
.file:
    mov     r12, rax
    mov     rdi, rax
    call    open_in
    jc      .failed
    mov     rbx, rax
.copy:
    xor     eax, eax
    mov     rdi, rbx
    mov     rsi, buffer
    mov     edx, BUFFER_SIZE
    syscall
    cmp     rax, -EINTR
    je      .copy
    test    rax, rax
    jz      .eof
    js      .unreadable
    mov     edi, STDOUT_FILENO
    mov     rsi, buffer
    mov     rdx, rax
    call    write_all
    jc      out_failed
    jmp     .copy
.unreadable:
    mov     rdi, r12
    call    warn_errno
    mov     r14d, 1
.eof:
    mov     rdi, rbx
    call    close_in
    jmp     .next
.failed:
    mov     r14d, 1
.next:
    call    next_arg
    test    rax, rax
    jnz     .file
    finish  r14

.usage:
    usage   1, "cat [-u] [FILE...]"
