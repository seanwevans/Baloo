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

    %include "include/lines.inc"

; Each file starts with its own reader. Save only the latest ordering
; result for the EOF check, so no pointer outlives a reader refill.
    %define F_LINE LR_SIZE
    %define F_LEN (F_LINE + 8)
    %define F_NAME (F_LEN + 8)
    %define F_BAD (F_NAME + 8)
    %define F_DESCENDING (F_BAD + 1)
    %define F_SIZE (F_BAD + 8)

section .bss
    previous    resq 1
    capacity    resq 1
    file1       resb F_SIZE
    file2       resb F_SIZE
    hide        resb 4                  ;by column, 1 to 3
    unpaired    resb 1                  ;seen a line only one file has
    status      resb 1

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
    mov     byte [lr_delim], 0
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
    jc      next_line.failed
    mov     [rbx + LR_FD], rax
    test    rax, rax
    jnz     next_line
    cmp     rbx, file2
    jne     next_line
    cmp     qword [file1 + LR_FD], 0    ;first "-" owns stdin
    je      next_line.end

next_line:
    mov     rdi, rbx
    call    lr_next
    jc      .eof
    mov     [rbx + F_LINE], rsi
    mov     [rbx + F_LEN], rdx
    ret
.eof:
    mov     rax, [rbx + LR_ERR]
    test    rax, rax
    js      .error
    mov     rdi, [rbx + LR_FD]
    call    close_in
.end:
    mov     qword [rbx + F_LINE], 0
    ret
.error:
    mov     rdi, [rbx + F_NAME]
    call    warn_errno
.failed:
    finish  1

; lr_next can relocate or overwrite the current record. Both inputs
; share a scratch copy because only one reader advances at a time.
advance:
    mov     r15, [rbx + F_LEN]
    cmp     r15, [capacity]
    jbe     .copy
    mov     rdi, [previous]
    mov     rsi, [capacity]
    test    rsi, rsi
    jz      .allocate
    mov     eax, 11                     ;munmap
    syscall
.allocate:
    mov     rdi, [rbx + LR_CAP]
    mov     [capacity], rdi
    call    xalloc
    mov     [previous], rax
.copy:
    mov     rdi, [previous]
    mov     rsi, [rbx + F_LINE]
    mov     rcx, r15
    rep     movsb
    call    next_line
    mov     rdi, [rbx + F_LINE]
    test    rdi, rdi
    jz      .check
    mov     rsi, [previous]
    mov     rcx, r15
    mov     rdx, [rbx + F_LEN]
    call    compare
    seta    byte [rbx + F_DESCENDING]
.check:
    cmp     byte [unpaired], 0
    je      .out
    cmp     byte [rbx + F_BAD], 0
    jne     .out
    cmp     byte [rbx + F_DESCENDING], 0
    je      .out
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
    mov     al, [lr_delim]
    call    out_byte
.out:
    ret
