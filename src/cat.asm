; src/cat.asm -- cat(1): concatenate files ("-" or no operand is standard
; input) to standard output.
; Usage: cat [-u] [FILE...]

    %include "include/sysdefs.inc"

    %define PROG "cat"

    %include "include/util.inc"

    %define SYS_FSTAT 5
    %define SYS_SENDFILE 40
    %define BUFFER_SIZE 131072

section .bss
    src_stat    resb 144
    dst_stat    resb 144
    buffer      resb BUFFER_SIZE

section .rodata
    optstring   db "u", 0               ;output is never buffered, so -u is moot
    same_file   db ": input file is output file", 10, 0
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
    mov     eax, SYS_FSTAT
    mov     rdi, rbx
    mov     rsi, src_stat
    syscall
    test    rax, rax
    js      .copy
    mov     eax, [src_stat + 24]
    and     eax, 0xf000
    cmp     eax, 0x8000                 ;regular file
    jne     .copy
    mov     eax, SYS_FSTAT
    mov     edi, STDOUT_FILENO
    mov     rsi, dst_stat
    syscall
    test    rax, rax
    js      .copy
    mov     rax, [src_stat]
    cmp     rax, [dst_stat]
    jne     .regular
    mov     rax, [src_stat + 8]
    cmp     rax, [dst_stat + 8]
    jne     .regular
    mov     rsi, util_prog
    call    err_str
    mov     rsi, util_colon
    call    err_str
    mov     rsi, r12
    call    err_str
    mov     rsi, same_file
    call    err_str
    mov     r14d, 1
    jmp     .eof
.regular:
    cmp     qword [src_stat + 48], BUFFER_SIZE
    jbe     .copy                       ;includes size-zero pseudo-files
.send:
    mov     eax, SYS_SENDFILE
    mov     edi, STDOUT_FILENO
    mov     rsi, rbx
    xor     edx, edx                    ;advance the input fd even on short copies
    mov     r10d, 0x7ffff000
    syscall
    cmp     rax, -EINTR
    je      .send
    test    rax, rax
    jg      .send
    jz      .eof
    cmp     rax, -EPIPE
    je      out_failed
; Append mode and some filesystems reject sendfile. Continue at the
; current offsets so a partial transfer is never replayed.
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
