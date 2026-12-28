; src/nl.asm -- nl(1): number lines.
; Usage: nl [-p] [-b TYPE] [-d DELIM] [-f TYPE] [-h TYPE] [-i N] [-l N]
;           [-n FORMAT] [-s SEP] [-v N] [-w WIDTH] [FILE...]
;   -b  which lines of the body to number: a for all, t for those that are not
;       empty (the default), n for none, or pBRE for those that match
;   -h, -f  the same for headers and footers; n by default
;   -d  the two characters that lines between these are made of, "\:": three
;       times starts a header, twice a body, and once a footer
;   -p  do not start again with each of them
;   -i  by how much the number increases
;   -l  number only every Nth of adjacent empty lines, with type a
;   -n  ln for left, rn for right, or rz for right with zeros
;   -s  what follows the number, a tab by default
;   -v  the first number
;   -w  how wide the number is, 6 by default
;
; Toybox's -E is accepted, but expressions are always basic ones; see
; include/regex.inc.

    %include "include/sysdefs.inc"

    %define PROG "nl"

    %include "include/util.inc"
    %include "include/permute.inc"
    %include "include/lines.inc"
    %include "include/slurp.inc"
    %include "include/regex.inc"

section .bss
    reader      resb LR_SIZE
    types       resq 3                  ;of body, header and footer: a letter,
    programs    resq 3                  ;and what to match for "p"
    first       resq 1
    increment   resq 1
    group       resq 1
    width       resq 1
    separator   resq 1
    sep_len     resq 1
    delimiter   resq 1
    delim_len   resq 1
    format      resb 1                  ;'l', 'r' or 'z'
    opt_p       resb 1
    status      resb 1

section .rodata
    optstring   db "Eb:d:f:h:i:l:n:ps:v:w:", 0
    dash        db "-", 0
    tab         db 9, 0

section .data
    delim_buf   db 92, ":", 0

section .text
global _start

; rbx = the number, r12 = empty lines before this one, r13 = index of the
; section, r14 = line, r15 = its length, rbp = file name
_start:
    args_init
    mov     qword [types], 't'
    mov     qword [types + 8], 'n'
    mov     qword [types + 16], 'n'
    mov     qword [first], 1
    mov     qword [increment], 1
    mov     qword [group], 1
    mov     qword [width], 6
    mov     qword [separator], tab
    mov     qword [sep_len], 1
    mov     qword [delimiter], delim_buf
    mov     qword [delim_len], 2
    mov     byte [format], 'r'
.options:
    mov     rdi, optstring
    call    getopt_any
    test    al, al
    jz      .parsed
    mov     rdi, [opt_arg]
    xor     ebx, ebx
    cmp     al, 'b'
    je      .type
    inc     ebx
    cmp     al, 'h'
    je      .type
    inc     ebx
    cmp     al, 'f'
    je      .type
    cmp     al, 'd'
    je      .delimiter
    cmp     al, 'n'
    je      .format
    cmp     al, 's'
    je      .separator
    cmp     al, 'p'
    je      .p
    cmp     al, 'E'
    je      .options
    cmp     al, '?'
    je      .usage
    push    rax
    call    parse_int
    pop     rcx
    jc      .badnumber
    mov     rdx, increment
    cmp     cl, 'i'
    je      .number
    mov     rdx, first
    cmp     cl, 'v'
    je      .number
    test    rax, rax                    ;the others have to be positive
    jle     .badnumber
    mov     rdx, group
    cmp     cl, 'l'
    je      .number
    mov     rdx, width
    cmp     rax, 0x7FFFFFFF
    ja      .badnumber
.number:
    mov     [rdx], rax
    jmp     .options
.p:
    mov     byte [opt_p], 1
    jmp     .options
.separator:
    mov     [separator], rdi
    call    length
    mov     [sep_len], rcx
    jmp     .options
.delimiter:
    call    length
    cmp     rcx, 1
    je      .onechar
    mov     [delimiter], rdi
    mov     [delim_len], rcx
    jmp     .options
.onechar:                               ;":" stays the second one
    mov     al, [rdi]
    mov     [delim_buf], al
    mov     qword [delimiter], delim_buf
    mov     qword [delim_len], 2
    jmp     .options
.format:
    cmp     byte [rdi], 0
    je      .badformat
    cmp     byte [rdi + 1], 0
    je      .badformat
    cmp     byte [rdi + 2], 0
    jne     .badformat
    mov     al, 'l'
    cmp     word [rdi], "ln"
    je      .setformat
    mov     al, 'r'
    cmp     word [rdi], "rn"
    je      .setformat
    mov     al, 'z'
    cmp     word [rdi], "rz"
    jne     .badformat
.setformat:
    mov     [format], al
    jmp     .options
.type:
    movzx   eax, byte [rdi]
    mov     [types + rbx*8], rax
    cmp     al, 'p'
    je      .expression
    cmp     al, 'a'
    je      .single
    cmp     al, 't'
    je      .single
    cmp     al, 'n'
    jne     .badtype
.single:
    cmp     byte [rdi + 1], 0
    jne     .badtype
    jmp     .options
.expression:
    inc     rdi
    call    length
    mov     rsi, rdi
    mov     rdx, rcx
    xor     edi, edi
    call    rx_compile
    jc      .badregex
    mov     [programs + rbx*8], rax
    jmp     .options

.parsed:
    mov     rbx, [first]
    xor     r12d, r12d
    xor     r13d, r13d
    call    next_arg
    test    rax, rax
    jnz     .file
    mov     rax, dash
.file:
    mov     rbp, rax
    mov     rdi, rax
    call    open_in
    jc      .failed
    mov     [reader + LR_FD], rax
    mov     qword [reader + LR_POS], 0
    mov     qword [reader + LR_END], 0
    mov     qword [reader + LR_EOF], 0
    mov     qword [reader + LR_ERR], 0
.line:
    mov     rdi, reader
    call    lr_next
    jc      .end
    mov     r14, rsi
    mov     r15, rdx
    call    number_line
    jmp     .line
.end:
    mov     rdi, [reader + LR_FD]
    call    close_in
    mov     rax, [reader + LR_ERR]
    test    rax, rax
    jz      .next
    mov     rdi, rbp
    call    warn_errno
.failed:
    mov     byte [status], 1
.next:
    call    next_arg
    test    rax, rax
    jnz     .file
    movzx   edi, byte [status]
    jmp     finish_rdi
.badregex:
    push    rsi
    mov     rsi, .program
    call    err_str
    pop     rsi
    call    err_str
    mov     rsi, .newline
    call    err_str
    finish  1
.program:
    db PROG, ": ", 0
.newline:
    db 10, 0
.badnumber:
    die     1, "invalid number"
.badformat:
    die     1, "the format has to be ln, rn or rz"
.badtype:
    die     1, "the type has to be a, t, n or pBRE"
.usage:
    usage   1, "nl [-p] [-bfh TYPE] [-d DELIM] [-ilvw N] [-n FORMAT] [-s SEP] [FILE...]"

; length: length of the string rdi -> rcx
length:
    or      rcx, -1
.next:
    inc     rcx
    cmp     byte [rdi + rcx], 0
    jne     .next
    ret

; number_line: print the line r14, r15
number_line:
    call    is_delimiter
    jnc     .ordinary
    mov     r13, rax
    cmp     byte [opt_p], 0
    jne     .newline
    mov     rbx, [first]
.newline:
    mov     al, 10
    jmp     out_byte
.ordinary:
    mov     rax, [types + r13*8]
    cmp     al, 'n'
    je      .plain
    cmp     al, 'p'
    je      .match
    test    r15, r15
    jnz     .full
    cmp     al, 'a'
    jne     .plain
    inc     r12
    cmp     r12, [group]
    jb      .plain
.full:
    xor     r12d, r12d
    jmp     .numbered
.match:
    mov     rdi, [programs + r13*8]
    mov     rsi, r14
    mov     rdx, r15
    xor     ecx, ecx
    call    rx_search
    jc      .plain
.numbered:
    call    print_number
    mov     rsi, [separator]
    call    out_str
    add     rbx, [increment]
    jmp     .text
.plain:
    mov     rcx, [width]
    add     rcx, [sep_len]
    mov     al, ' '
    call    fill
.text:
    mov     rsi, r14
    mov     rdx, r15
    call    out_buf
    jmp     .newline

; is_delimiter: does the line r14, r15 start a section? CF set if so, and
; rax = its index
is_delimiter:
    mov     r8, [delim_len]
    test    r8, r8
    jz      .no
    mov     rax, r15                    ;how many times could it be there?
    xor     edx, edx
    div     r8
    test    rdx, rdx
    jnz     .no
    lea     rcx, [rax - 1]
    cmp     rcx, 3
    jae     .no
    mov     rdi, r14
    mov     r9, rax
.time:
    mov     rsi, [delimiter]
    mov     rcx, r8
    repe    cmpsb
    jne     .no
    dec     r9
    jnz     .time
    sub     eax, 2                      ;2, 3, 1 become 0, 1, 2
    jns     .yes
    mov     eax, 2
.yes:
    stc
    ret
.no:
    clc
    ret

; print_number: print rbx the way it was asked for
print_number:
    push    r12
    push    r14
    mov     rax, rbx
    xor     r14d, r14d                  ;1 for a sign
    test    rax, rax
    jns     .positive
    neg     rax
    inc     r14d
.positive:
    push    rax
    call    fmt_uint
    pop     rax
    mov     r12, [width]
    sub     r12, rdx
    sub     r12, r14
    push    rax
    cmp     byte [format], 'r'
    jne     .sign
    mov     rcx, r12
    mov     al, ' '
    call    fill
.sign:
    test    r14d, r14d
    jz      .zeros
    mov     al, '-'
    call    out_byte
.zeros:
    cmp     byte [format], 'z'
    jne     .digits
    mov     rcx, r12
    mov     al, '0'
    call    fill
.digits:
    pop     rax
    call    out_uint
    cmp     byte [format], 'l'
    jne     .out
    mov     rcx, r12
    mov     al, ' '
    call    fill
.out:
    pop     r14
    pop     r12
    ret

; fill: print the byte al rcx times, if that is positive
fill:
    test    rcx, rcx
    jle     .out
    push    rcx
    push    rax
    call    out_byte
    pop     rax
    pop     rcx
    dec     rcx
    jmp     fill
.out:
    ret
