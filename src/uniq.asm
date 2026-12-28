; src/uniq.asm -- uniq(1): report or drop adjacent repeated lines.
; Usage: uniq [-cdiu] [-f FIELDS] [-s CHARS] [-w CHARS] [INPUT [OUTPUT]]
;   -c  prefix lines with the number of occurrences
;   -d  only print lines that are repeated
;   -u  only print lines that are not
;   -i  ignore ASCII case
;   -f, -s, -w  skip fields, then characters, and compare at most so many

    %include "include/sysdefs.inc"

    %define PROG "uniq"

    %include "include/util.inc"
    %include "include/lines.inc"

section .bss
    reader      resb LR_SIZE
    held        resq 1                  ;copy of the first line of the group
    held_cap    resq 1
    held_len    resq 1
    skip_f      resq 1
    skip_s      resq 1
    width       resq 1
    opt_c       resb 1
    opt_d       resb 1
    opt_u       resb 1
    opt_i       resb 1

section .rodata
    optstring   db "cdiuf:s:w:", 0
    dash        db "-", 0

section .text
global _start

_start:
    args_init
    mov     qword [width], -1
.options:
    mov     rdi, optstring
    call    getopt
    test    al, al
    jz      .parsed
    mov     rcx, opt_c
    cmp     al, 'c'
    je      .flag
    mov     rcx, opt_d
    cmp     al, 'd'
    je      .flag
    mov     rcx, opt_u
    cmp     al, 'u'
    je      .flag
    mov     rcx, opt_i
    cmp     al, 'i'
    je      .flag
    mov     rbx, skip_f
    cmp     al, 'f'
    je      .number
    mov     rbx, skip_s
    cmp     al, 's'
    je      .number
    mov     rbx, width
    cmp     al, 'w'
    jne     .usage
.number:
    mov     rdi, [opt_arg]
    call    parse_uint
    jc      .badnum
    mov     [rbx], rax
    jmp     .options
.flag:
    mov     byte [rcx], 1
    jmp     .options

.parsed:
    call    next_arg
    test    rax, rax
    jnz     .input
    mov     rax, dash
.input:
    mov     rbx, rax
    mov     rdi, rax
    call    open_in
    jc      .failed
    mov     [reader + LR_FD], rax
    call    next_arg
    test    rax, rax
    jz      .start
    mov     r12, rax
    call    next_arg
    test    rax, rax
    jnz     .usage
    cmp     word [r12], '-'
    je      .start
    mov     eax, SYS_OPEN
    mov     rdi, r12
    mov     esi, O_WRONLY | O_CREAT | O_TRUNC
    mov     edx, 0o666
    syscall
    test    rax, rax
    js      .badout
    mov     rdi, rax                    ;everything below writes to stdout
    mov     eax, SYS_DUP2
    mov     esi, STDOUT_FILENO
    syscall

.start:
    xor     r14d, r14d                  ;occurrences of the held line
.line:
    mov     rdi, reader
    call    lr_next
    jc      .eof
    mov     r12, rsi
    mov     r13, rdx
    test    r14, r14
    jz      .hold
    call    same
    jne     .differs
    inc     r14
    jmp     .line
.differs:
    call    report
.hold:
    mov     r14d, 1
    call    hold
    jmp     .line
.eof:
    test    r14, r14
    jz      .done
    call    report
.done:
    mov     rax, [reader + LR_ERR]
    test    rax, rax
    jz      .ok
    mov     rdi, rbx
    call    warn_errno
.failed:
    finish  1
.ok:
    finish  0
.badout:
    mov     rdi, r12
    call    warn_errno
    finish  1
.badnum:
    die     1, "invalid number"
.usage:
    usage   1, "uniq [-cdiu] [-f FIELDS] [-s CHARS] [-w CHARS] [INPUT [OUTPUT]]"

; hold: keep a copy of the line r12, r13
hold:
    cmp     r13, [held_cap]
    jbe     .copy
    mov     rdi, [held]
    test    rdi, rdi
    jz      .alloc
    mov     eax, 11                     ;munmap
    mov     rsi, [held_cap]
    syscall
.alloc:
    lea     rdi, [r13*2 + 65536]
    mov     [held_cap], rdi
    call    xalloc
    mov     [held], rax
.copy:
    mov     rdi, [held]
    mov     rsi, r12
    mov     rcx, r13
    mov     [held_len], rcx
    rep     movsb
    ret

; report: print the held line, seen r14 times, if the options want it
report:
    cmp     r14, 1
    je      .single
    cmp     byte [opt_u], 0
    jne     .out
    jmp     .print
.single:
    cmp     byte [opt_d], 0
    jne     .out
.print:
    cmp     byte [opt_c], 0
    je      .text
    mov     rax, r14
    mov     r8d, 7
    mov     r9b, ' '
    call    out_uint_pad
    mov     al, ' '
    call    out_byte
.text:
    mov     rsi, [held]
    mov     rdx, [held_len]
    call    out_buf
    mov     al, 10
    jmp     out_byte
.out:
    ret

; same: compare the part of r12, r13 that counts with the held line's -> ZF
same:
    mov     rsi, r12
    mov     rdx, r13
    call    key
    mov     r8, rsi
    mov     r9, rdx
    mov     rsi, [held]
    mov     rdx, [held_len]
    call    key
    cmp     rdx, r9
    jne     .out
    mov     rcx, rdx
    mov     rdi, r8
    cmp     byte [opt_i], 0
    jne     .fold
    cmp     al, al                      ;equal when there is nothing to compare
    repe    cmpsb
.out:
    ret
.fold:
    test    rcx, rcx
    jz      .out
    mov     al, [rsi]
    call    lower
    mov     ah, al
    mov     al, [rdi]
    call    lower
    cmp     al, ah
    jne     .out
    inc     rsi
    inc     rdi
    dec     rcx
    jmp     .fold

lower:
    cmp     al, 'A'
    jb      .out
    cmp     al, 'Z'
    ja      .out
    add     al, 32
.out:
    ret

; key: narrow rsi, rdx to what -f, -s and -w leave
key:
    mov     rcx, [skip_f]
.field:
    test    rcx, rcx
    jz      .chars
.blanks:
    test    rdx, rdx
    jz      .chars
    mov     al, [rsi]
    cmp     al, ' '
    je      .blank
    cmp     al, 9
    jne     .word
.blank:
    inc     rsi
    dec     rdx
    jmp     .blanks
.word:
    test    rdx, rdx
    jz      .chars
    mov     al, [rsi]
    cmp     al, ' '
    je      .worded
    cmp     al, 9
    je      .worded
    inc     rsi
    dec     rdx
    jmp     .word
.worded:
    dec     rcx
    jmp     .field
.chars:
    mov     rcx, [skip_s]
    cmp     rcx, rdx
    cmova   rcx, rdx
    add     rsi, rcx
    sub     rdx, rcx
    cmp     rdx, [width]
    cmova   rdx, [width]
    ret
