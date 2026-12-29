; src/fold.asm -- fold(1): wrap lines to a width.
; Usage: fold [-bs] [-w WIDTH] [FILE...]
;   -w  the width in columns, 80 unless given
;   -b  count bytes. Otherwise a tab goes to the next multiple of eight, a
;       backspace one column back and a carriage return to column 0.
;   -s  break after the last blank that fits, if there is one

    %include "include/sysdefs.inc"

    %define PROG "fold"

    %include "include/util.inc"
    %include "include/window.inc"

section .bss
    width       resq 1
    blank       resq 1                  ;just after the last blank, or 0
    opt_b       resb 1
    opt_s       resb 1
    status      resb 1

section .rodata
    optstring   db "bsw:", 0
    dash        db "-", 0

section .text
global _start

_start:
    args_init
    mov     qword [width], 80
.options:
    mov     rdi, optstring
    call    getopt
    test    al, al
    jz      .parsed
    cmp     al, 'b'
    je      .bytes
    cmp     al, 's'
    je      .spaces
    cmp     al, 'w'
    jne     .usage
    mov     rdi, [opt_arg]
    call    parse_uint
    jc      .badwidth
    test    rax, rax
    jz      .badwidth
    mov     [width], rax
    jmp     .options
.bytes:
    mov     byte [opt_b], 1
    jmp     .options
.spaces:
    mov     byte [opt_s], 1
    jmp     .options
.parsed:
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
    call    fold
    push    rax
    mov     rdi, rbx
    call    close_in
    pop     rax
    test    rax, rax
    jns     .next
    mov     rdi, r12
    call    warn_errno
.failed:
    mov     byte [status], 1
.next:
    call    next_arg
    test    rax, rax
    jnz     .file
    movzx   edi, byte [status]
    jmp     finish_rdi
.badwidth:
    die     1, "invalid width"
.usage:
    usage   1, "fold [-bs] [-w WIDTH] [FILE...]"

; fold: wrap input from rbx. r12 = start of the output line,
; r13 = the character being placed, r14 = end, r15 = column before it
fold:
    push    r12
    push    r13
    push    r14
    push    r15
    xor     r12d, r12d
    xor     r14d, r14d
    xor     r15d, r15d
    mov     qword [blank], 0
.refill:
    call    out_flush
    mov     rdi, rbx
    mov     rsi, r12
    mov     rdx, r14
    call    window_read
    cmp     qword [blank], 0
    je      .ready
    sub     [blank], r12
    add     [blank], rsi
.ready:
    mov     r12, rsi
    mov     r13, rcx
    mov     r14, rdx
    test    rax, rax
    jle     .end
.char:
    cmp     r13, r14
    jae     .refill
    cmp     byte [r13], 10
    je      .newline
    mov     al, [r13]
    mov     rcx, r15
    call    column
    cmp     rcx, [width]
    ja      .wide
.place:
    mov     r15, rcx
    mov     al, [r13]
    inc     r13
    cmp     al, ' '
    je      .blank
    cmp     al, 9
    jne     .char
.blank:
    cmp     byte [opt_s], 0
    je      .char
    mov     [blank], r13
    jmp     .char
.wide:
    mov     rdx, [blank]
    test    rdx, rdx
    jnz     .break
    cmp     r12, r13                    ;at least one character on a line
    je      .place
    mov     rdx, r13
.break:
    push    rdx
    mov     rsi, r12
    sub     rdx, rsi
    call    out_buf
    mov     al, 10
    call    out_byte
    pop     r12
    mov     qword [blank], 0
    xor     r15d, r15d                  ;the column the rest gets to
    mov     rsi, r12
.rest:
    cmp     rsi, r13
    jae     .char
    mov     al, [rsi]
    inc     rsi
    mov     rcx, r15
    call    column
    mov     r15, rcx
    jmp     .rest
.newline:
    inc     r13
    mov     rsi, r12
    mov     rdx, r13
    sub     rdx, rsi
    call    out_buf
    mov     r12, r13
    xor     r15d, r15d
    mov     qword [blank], 0
    jmp     .char
.end:
    push    rax
    mov     rsi, r12
    mov     rdx, r14
    sub     rdx, rsi
    call    out_buf
    pop     rax
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    ret

; column: rcx = the column after printing al in column rcx
column:
    cmp     byte [opt_b], 0
    jne     .one
    cmp     al, 9
    je      .tab
    cmp     al, 8
    je      .backspace
    cmp     al, 13
    je      .return
.one:
    inc     rcx
    ret
.tab:
    or      rcx, 7
    inc     rcx
    ret
.backspace:
    sub     rcx, 1
    adc     rcx, 0
    ret
.return:
    xor     ecx, ecx
    ret
