; src/uuencode.asm -- uuencode(1): encode a file so that it survives as text.
; Usage: uuencode [-m] [FILE] NAME               ("-" or no FILE = stdin)
;   -m  use base64 rather than the historical format
;
; NAME is the name that uudecode(1) gives the file. Its mode is that of FILE,
; or 744 for standard input, as in toybox.

    %include "include/sysdefs.inc"

    %define PROG "uuencode"

    %include "include/util.inc"

    %define SYS_FSTAT 5
    %define LINE_BYTES 45
    %define IN_CAP (LINE_BYTES * 2048)

section .bss
    in_name     resq 1
    in_fd       resq 1
    opt_m       resb 1
    st_in       resb 144
    in_mem      resb IN_CAP + 2

section .rodata
    optstring   db "m", 0
    dash        db "-", 0
    begin_old   db "begin ", 0
    begin_64    db "begin-base64 ", 0
    end_old     db "end", 10, 0
    end_64      db "====", 10, 0
old_table:                          ;a space could get lost, so ` is 0
    db "`"
    %assign i 33
    %rep 63
    db i
    %assign i i + 1
    %endrep
    base64_table db BASE64_TABLE

section .text
global _start

_start:
    args_init
.options:
    mov     rdi, optstring
    call    getopt
    test    al, al
    jz      .parsed
    cmp     al, '?'
    je      .usage
    mov     byte [opt_m], 1
    jmp     .options
.parsed:
    call    next_arg
    mov     rbx, rax
    test    rax, rax
    jz      .usage
    mov     qword [in_name], dash
    call    next_arg
    test    rax, rax
    jz      .open
    mov     [in_name], rbx
    mov     rbx, rax
    call    next_arg
    test    rax, rax
    jnz     .usage
.open:
    mov     rdi, [in_name]
    call    open_in
    jc      .failed
    mov     [in_fd], rax
    mov     r12d, 0o777
    mov     rdi, rax
    test    rax, rax
    jz      .standard
    mov     eax, SYS_FSTAT
    mov     rsi, st_in
    syscall
    and     r12d, [st_in + 24]
    jmp     .header
.standard:
    mov     r12d, 0o744

.header:
    mov     rsi, begin_old
    cmp     byte [opt_m], 0
    je      .begin
    mov     rsi, begin_64
.begin:
    call    out_str
    mov     r13d, 6
.digit:
    mov     eax, r12d
    mov     ecx, r13d
    shr     eax, cl
    and     al, 7
    add     al, '0'
    call    out_byte
    sub     r13d, 3
    jns     .digit
    mov     al, ' '
    call    out_byte
    mov     rsi, rbx
    call    out_str
    mov     al, 10
    call    out_byte

.block:                                 ;fill it, so that only the last line
    xor     ebp, ebp                    ;can be short
.read:
    mov     eax, SYS_READ
    mov     rdi, [in_fd]
    lea     rsi, [in_mem + rbp]
    mov     edx, IN_CAP
    sub     rdx, rbp
    jz      .full
    syscall
    cmp     rax, -EINTR
    je      .read
    test    rax, rax
    js      .readfail
    jz      .full
    add     rbp, rax
    jmp     .read
.full:
    mov     word [in_mem + rbp], 0
    xor     r12d, r12d
.line:
    mov     r13, rbp
    sub     r13, r12
    jle     .next
    cmp     r13, LINE_BYTES
    jbe     .length
    mov     r13d, LINE_BYTES
.length:
    cmp     byte [opt_m], 0
    jne     .encode
    mov     al, [old_table + r13]
    call    out_byte
.encode:
    call    encode
    mov     al, 10
    call    out_byte
    jmp     .line
.next:
    cmp     rbp, IN_CAP
    je      .block
    mov     rsi, end_old
    cmp     byte [opt_m], 0
    je      .end
    mov     rsi, end_64
.end:
    call    out_str
    finish  0
.readfail:
    mov     rdi, [in_name]
    call    warn_errno
.failed:
    finish  1
.usage:
    usage   1, "uuencode [-m] [FILE] NAME"

; encode: print the r13 bytes from number r12 of in_mem on; r12 advances
encode:
    push    rbx
    push    r14
    mov     r14, old_table
    cmp     byte [opt_m], 0
    je      .group
    mov     r14, base64_table
.group:
    mov     ebx, [in_mem + r12]
    bswap   ebx
    cmp     r13, 3
    jae     .digits
    mov     ecx, 0xFF000000             ;what comes after them is not theirs
    cmp     r13, 1
    je      .mask
    mov     ecx, 0xFFFF0000
.mask:
    and     ebx, ecx
.digits:
    mov     eax, ebx
    shr     eax, 26
    mov     al, [r14 + rax]
    call    out_byte
    mov     eax, ebx
    shr     eax, 20
    and     eax, 63
    mov     al, [r14 + rax]
    call    out_byte
    mov     eax, ebx
    shr     eax, 14
    and     eax, 63
    mov     al, [r14 + rax]
    cmp     r13, 2
    jae     .third
    call    .padding
.third:
    call    out_byte
    mov     eax, ebx
    shr     eax, 8
    and     eax, 63
    mov     al, [r14 + rax]
    cmp     r13, 3
    jae     .fourth
    call    .padding
.fourth:
    call    out_byte
    add     r12, 3
    sub     r13, 3
    ja      .group
    pop     r14
    pop     rbx
    ret
.padding:
    cmp     byte [opt_m], 0
    je      .none
    mov     al, '='
.none:
    ret
