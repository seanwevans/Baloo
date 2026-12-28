; src/comm.asm -- comm(1): compare two sorted files line by line.
; Usage: comm [-123z] FILE1 FILE2        ("-" = stdin)
;   -1, -2, -3  leave out the lines only in FILE1, only in FILE2, in both
;   -z          lines end in NUL instead of newline
;
; Lines are compared bytewise. Input that turns out not to be sorted is
; reported once per file, and the exit status is then 1.

    %include "include/sysdefs.inc"

    %define PROG "comm"

    %include "include/util.inc"

; a file: its contents and the current line
    %define F_NEXT 0                    ;start of the line after
    %define F_END 8
    %define F_LINE 16                   ;0 at end of file
    %define F_LEN 24
    %define F_BAD 32                    ;disorder reported
    %define F_NAME 40
    %define F_PREV 48                   ;the line before
    %define F_PREVLEN 56
    %define F_SIZE 64

section .bss
    file1       resb F_SIZE
    file2       resb F_SIZE
    hide        resb 4                  ;by column, 1 to 3
    unpaired    resb 1                  ;seen a line only one file has
    status      resb 1

section .data
    delim       db 10

section .rodata
    optstring   db "123z", 0
    prefix      db "comm: ", 0
    m_order     db ": not in sorted order", 10, 0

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
    cmp     al, 'z'
    je      .zero
    and     eax, 3                      ;'1' to '3'
    mov     byte [hide + rax], 1
    jmp     .options
.zero:
    mov     byte [delim], 0
    jmp     .options
.parsed:
    call    next_arg
    mov     [file1 + F_NAME], rax
    test    rax, rax
    jz      .usage
    call    next_arg
    mov     [file2 + F_NAME], rax
    test    rax, rax
    jz      .usage
    call    next_arg
    test    rax, rax
    jnz     .usage
    mov     r12, file1
    mov     r13, file2
    mov     rbx, r12
    call    load
    mov     rbx, r13
    call    load
.compare:
    mov     rax, [r12 + F_LINE]
    mov     rdx, [r13 + F_LINE]
    test    rax, rax
    jz      .first_done
    test    rdx, rdx
    jz      .only1
    mov     rsi, rax
    mov     rdi, rdx
    mov     rcx, [r12 + F_LEN]
    mov     rdx, [r13 + F_LEN]
    call    compare
    jb      .only1
    ja      .only2
    mov     eax, 3
    mov     rbx, r12
    call    show
    mov     rbx, r12
    call    advance
    mov     rbx, r13
    call    advance
    jmp     .compare
.first_done:
    test    rdx, rdx
    jz      .done
.only2:
    mov     byte [unpaired], 1
    mov     eax, 2
    mov     rbx, r13
    call    show
    call    advance
    jmp     .compare
.only1:
    mov     byte [unpaired], 1
    mov     eax, 1
    mov     rbx, r12
    call    show
    call    advance
    jmp     .compare
.done:
    movzx   edi, byte [status]
    jmp     finish_rdi
.usage:
    usage   1, "comm [-123z] FILE1 FILE2"

; load: read the file rbx names, up to its first line
load:
    mov     rdi, [rbx + F_NAME]
    call    open_in
    jc      .failed
    push    rax
    mov     rdi, rax
    mov     qword [slurp_ptr], 0
    call    slurp
    mov     [rbx + F_NEXT], rax
    add     rdx, rax
    mov     [rbx + F_END], rdx
    pop     rdi
    call    close_in
    mov     rax, [slurp_err]
    test    rax, rax
    jns     next_line
    mov     rdi, [rbx + F_NAME]
    call    warn_errno
.failed:
    finish  1

; next_line: move file rbx to its next line
next_line:
    mov     rdi, [rbx + F_NEXT]
    mov     rcx, [rbx + F_END]
    sub     rcx, rdi
    jz      .eof
    mov     [rbx + F_LINE], rdi
    mov     al, [delim]
    repne   scasb
    mov     [rbx + F_NEXT], rdi
    jne     .unended
    dec     rdi
.unended:
    sub     rdi, [rbx + F_LINE]
    mov     [rbx + F_LEN], rdi
    ret
.eof:
    mov     qword [rbx + F_LINE], 0
    ret

; advance: next_line, and look whether it sorts before the last one. Files that
; match throughout need no order, so at the end of the file the last two lines
; are looked at again.
advance:
    mov     r14, [rbx + F_LINE]
    mov     r15, [rbx + F_LEN]
    call    next_line
    cmp     qword [rbx + F_LINE], 0
    jne     .moved
    mov     rsi, [rbx + F_PREV]
    mov     rcx, [rbx + F_PREVLEN]
    mov     rdi, r14
    mov     rdx, r15
    jmp     .check
.moved:
    mov     rsi, r14
    mov     rcx, r15
    mov     rdi, [rbx + F_LINE]
    mov     rdx, [rbx + F_LEN]
.check:
    mov     [rbx + F_PREV], r14
    mov     [rbx + F_PREVLEN], r15
    cmp     byte [unpaired], 0
    je      .out
    cmp     byte [rbx + F_BAD], 0
    jne     .out
    test    rsi, rsi
    jz      .out
    call    compare
    jbe     .out
    mov     byte [rbx + F_BAD], 1
    mov     byte [status], 1
    call    out_flush
    mov     rsi, prefix
    call    err_str
    mov     rsi, [rbx + F_NAME]
    call    err_str
    mov     rsi, m_order
    call    err_str
.out:
    ret

; compare: rsi, rcx with rdi, rdx; flags as after an unsigned cmp
compare:
    mov     r8, rcx
    mov     r9, rdx
    cmp     rcx, rdx
    cmova   rcx, rdx
    cmp     eax, eax                    ;equal, for a length of 0
    repe    cmpsb
    jne     .out
    cmp     r8, r9
.out:
    ret

; show: print the line of file rbx in column eax, unless that is left out
show:
    cmp     byte [hide + rax], 0
    jne     .out
    mov     r14d, eax
    mov     r15d, 1
.indent:                                ;a tab for each column shown before
    cmp     r15d, r14d
    jae     .line
    cmp     byte [hide + r15], 0
    jne     .hidden
    mov     al, 9
    call    out_byte
.hidden:
    inc     r15d
    jmp     .indent
.line:
    mov     rsi, [rbx + F_LINE]
    mov     rdx, [rbx + F_LEN]
    call    out_buf
    mov     al, [delim]
    call    out_byte
.out:
    ret
