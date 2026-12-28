; src/pr.asm
;
; pr - paginate text files for printing.
;
; Supported usage
;   pr [-t] [-h TEXT] [-l N] [-w N] [FILE...]
;
;   default     break the input into 66-line pages, each with a five-line
;               header (two blank lines, a header line, two blank lines)
;               and a five-line blank trailer, leaving 56 body lines
;   -t          omit the page headers and trailers (stream the lines)
;   -h TEXT     use TEXT as the centered header instead of the file name
;   -l N        set the page length (default 66 lines)
;   -w N        set the page width (default 72 columns)
;
; The header line is "<date>  <name centered>  Page <n>", where the date is
; the file's modification time (the current time for standard input),
; rendered as YYYY-MM-DD HH:MM in UTC. A name that does not fit makes the line
; longer. With no FILE, or with "-", standard
; input is read.
;
; Multi-column output, line numbering, and the remaining flags are out of
; scope; this implements single-column pagination.

    %include "include/sysdefs.inc"

    %define PROG "pr"

    %include "include/util.inc"
    %include "include/permute.inc"
    %include "include/lines.inc"

    %define SYS_FSTAT 5

section .bss
    reader      resb LR_SIZE
    statbuf     resb 144
    date_buf    resb 16                 ;YYYY-MM-DD HH:MM
    name        resq 1                  ;the operand
    header      resq 1                  ;-h text, or 0
    line_len    resq 1
    page_w      resq 1
    body_lines  resq 1
    opt_t       resb 1
    status      resb 1

section .rodata
    optstring   db "h:l:tw:", 0
    dash        db "-", 0
    page_word   db "Page ", 0

section .text
global _start

_start:
    args_init
    mov     qword [page_w], 72
    mov     qword [body_lines], 56
.options:
    mov     rdi, optstring
    call    getopt_any
    test    al, al
    jz      .parsed
    cmp     al, '?'
    je      .usage
    cmp     al, 't'
    je      .t
    mov     bl, al
    mov     rdi, [opt_arg]
    cmp     al, 'h'
    je      .h
    call    parse_uint
    jc      .badnumber
    test    rax, rax
    jle     .badnumber
    cmp     bl, 'w'
    je      .w
    sub     rax, 10                     ;the header and the trailer
    jg      .length
    mov     byte [opt_t], 1             ;too short for them, act like -t
.length:
    mov     [body_lines], rax
    jmp     .options
.w:
    mov     [page_w], rax
    jmp     .options
.h:
    mov     [header], rdi
    jmp     .options
.t:
    mov     byte [opt_t], 1
    jmp     .options

.parsed:
    call    next_arg
    test    rax, rax
    jnz     .file
    mov     rax, dash
.file:
    mov     [name], rax
    mov     rdi, rax
    call    open_in
    jc      .failed
    mov     r12, reader                 ;start over, but keep its buffer
    mov     [r12 + LR_FD], rax
    mov     rdi, rax
    xor     eax, eax
    mov     [r12 + LR_POS], rax
    mov     [r12 + LR_END], rax
    mov     [r12 + LR_EOF], rax
    mov     [r12 + LR_ERR], rax
    test    rdi, rdi
    jz      .now
    mov     eax, SYS_FSTAT
    mov     rsi, statbuf
    syscall
    mov     rdi, [statbuf + 88]         ;st_mtime
    jmp     .date
.now:
    mov     eax, SYS_TIME
    syscall
    mov     rdi, rax
.date:
    call    format_date
    call    paginate
    mov     rax, [reader + LR_ERR]
    test    rax, rax
    jz      .close
    mov     rdi, [name]
    call    warn_errno
    mov     byte [status], 1
.close:
    mov     rdi, [reader + LR_FD]
    call    close_in
    jmp     .next
.failed:
    mov     byte [status], 1
.next:
    call    next_arg
    test    rax, rax
    jnz     .file
    movzx   edi, byte [status]
    jmp     finish_rdi
.badnumber:
    die     1, "invalid number"
.usage:
    usage   1, "pr [-t] [-h TEXT] [-l LINES] [-w COLUMNS] [FILE...]"

; paginate: print the lines of the reader as pages
paginate:
    mov     r15d, 1                     ;page number
    call    .line
    jc      .out
.page:
    cmp     byte [opt_t], 0
    jne     .stream
    mov     r12, rsi                    ;the line stays until the next is read
    mov     [line_len], rdx
    call    page_header
    mov     rsi, r12
    mov     rdx, [line_len]
    mov     r14, [body_lines]
.body:
    call    .print
    dec     r14
    call    .line
    jc      .fill
    test    r14, r14
    jnz     .body
    mov     r12, rsi
    mov     r13, rdx
    mov     r14d, 5                     ;the trailer
    call    .blank
    mov     rsi, r12
    mov     rdx, r13
    inc     r15
    jmp     .page
.fill:                                  ;pad the body to its full length
    add     r14, 5
.blank:
    mov     al, 10
    call    out_byte
    dec     r14
    jnz     .blank
.out:
    ret
.stream:
    call    .print
    call    .line
    jnc     .stream
    ret
.print:
    call    out_buf
    mov     al, 10
    jmp     out_byte
.line:
    mov     rdi, reader
    jmp     lr_next

; page_header: two blank lines, the date, the name in the middle, the number of
; the page r15, and two blank lines
page_header:
    push    rbx
    push    r12
    push    r13
    push    r14
    mov     r14d, 2
    call    paginate.blank
    mov     rsi, date_buf
    mov     edx, 16
    call    out_buf
    mov     r12, [header]
    test    r12, r12
    jnz     .measure
    mov     r12, [name]
    cmp     word [r12], '-'
    jne     .measure
    inc     r12                         ;standard input has no name
.measure:
    mov     rbx, [page_w]
    sub     rbx, 16 + 5
    xor     ecx, ecx
.length:
    cmp     byte [r12 + rcx], 0
    je      .measured
    inc     rcx
    jmp     .length
.measured:
    sub     rbx, rcx
    mov     rax, r15
    call    fmt_uint
    sub     rbx, rdx                    ;spaces, of which half go to the left
    jns     .room
    xor     ebx, ebx
.room:
    mov     r13, rbx
    shr     r13, 1
    sub     rbx, r13
    call    .spaces
    mov     rsi, r12
    call    out_str
    mov     r13, rbx
    call    .spaces
    mov     rsi, page_word
    call    out_str
    mov     rax, r15
    call    out_uint
    mov     r14d, 3
    call    paginate.blank
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret
.spaces:                                ;one at least
    mov     al, ' '
    call    out_byte
    dec     r13
    jg      .spaces
    ret

;------------------------------------------------------------------
; format_date - render the UTC date of unix time rdi into date_buf as
; YYYY-MM-DD HH:MM. Uses the civil-from-days conversion.
;------------------------------------------------------------------
format_date:
    mov     rax, rdi
    xor     rdx, rdx
    mov     rcx, 86400
    div     rcx                         ;rax = days, rdx = second of day
    mov     r8, rax
    mov     rax, rdx
    xor     rdx, rdx
    mov     rcx, 3600
    div     rcx                         ;rax = hour, rdx = remainder
    mov     r9, rax
    mov     rax, rdx
    xor     rdx, rdx
    mov     rcx, 60
    div     rcx                         ;rax = minute
    mov     r10, rax

    mov     rax, r8                     ;z = days + 719468
    add     rax, 719468
    xor     rdx, rdx
    mov     rcx, 146097
    div     rcx                         ;rax = era, rdx = doe
    mov     r11, rax
    mov     rsi, rdx                    ;doe

    mov     rax, rsi                    ;yoe numerator
    xor     rdx, rdx
    mov     rcx, 1460
    div     rcx
    mov     rbx, rax                    ;doe/1460
    mov     rax, rsi
    xor     rdx, rdx
    mov     rcx, 36524
    div     rcx
    mov     r12, rsi
    sub     r12, rbx
    add     r12, rax                    ;doe - doe/1460 + doe/36524
    mov     rax, rsi
    xor     rdx, rdx
    mov     rcx, 146096
    div     rcx
    sub     r12, rax
    mov     rax, r12
    xor     rdx, rdx
    mov     rcx, 365
    div     rcx                         ;rax = yoe
    mov     r13, rax

    mov     rax, r11                    ;y = yoe + era*400
    imul    rax, rax, 400
    add     rax, r13
    mov     r14, rax

    mov     rax, r13                    ;doy = doe - (365*yoe + yoe/4 - yoe/100)
    imul    rax, rax, 365
    mov     rbx, rax
    mov     rax, r13
    xor     rdx, rdx
    mov     rcx, 4
    div     rcx
    add     rbx, rax
    mov     rax, r13
    xor     rdx, rdx
    mov     rcx, 100
    div     rcx
    sub     rbx, rax
    mov     rax, rsi
    sub     rax, rbx
    mov     r15, rax                    ;doy

    mov     rax, r15                    ;mp = (5*doy + 2)/153
    imul    rax, rax, 5
    add     rax, 2
    xor     rdx, rdx
    mov     rcx, 153
    div     rcx
    mov     rbx, rax                    ;mp

    mov     rax, rbx                    ;d = doy - (153*mp + 2)/5 + 1
    imul    rax, rax, 153
    add     rax, 2
    xor     rdx, rdx
    mov     rcx, 5
    div     rcx
    mov     rcx, r15
    sub     rcx, rax
    inc     rcx                         ;rcx = day

    mov     rax, rbx                    ;m = mp < 10 ? mp+3 : mp-9
    cmp     rax, 10
    jb      .m_lt
    sub     rax, 9
    jmp     .m_done
.m_lt:
    add     rax, 3
.m_done:
    cmp     rax, 2                      ;y += (m <= 2)
    ja      .no_year_inc
    inc     r14
.no_year_inc:

; write YYYY-MM-DD HH:MM into date_buf
    mov     rdi, date_buf
    push    rax                         ;month
    push    rcx                         ;day
    mov     rax, r14
    call    put4
    mov     byte [rdi], 45
    inc     rdi
    pop     rcx
    pop     rax
    push    rcx
    call    put2                        ;month (rax)
    mov     byte [rdi], 45
    inc     rdi
    pop     rax
    call    put2                        ;day
    mov     byte [rdi], 32
    inc     rdi
    mov     rax, r9
    call    put2                        ;hour
    mov     byte [rdi], 58
    inc     rdi
    mov     rax, r10
    call    put2                        ;minute
    ret

;------------------------------------------------------------------
; put2 - write rax as two zero-padded decimal digits at rdi (advances rdi)
; put4 - write rax as four zero-padded decimal digits at rdi
;------------------------------------------------------------------
put2:
    xor     rdx, rdx
    mov     rcx, 10
    div     rcx
    add     al, '0'
    mov     [rdi], al
    mov     al, dl
    add     al, '0'
    mov     [rdi + 1], al
    add     rdi, 2
    ret

put4:
    xor     rdx, rdx
    mov     rcx, 1000
    div     rcx
    add     al, '0'
    mov     [rdi], al                   ;thousands
    mov     rax, rdx
    xor     rdx, rdx
    mov     rcx, 100
    div     rcx
    add     al, '0'
    mov     [rdi + 1], al               ;hundreds
    mov     rax, rdx
    xor     rdx, rdx
    mov     rcx, 10
    div     rcx
    add     al, '0'
    mov     [rdi + 2], al               ;tens
    add     dl, '0'
    mov     [rdi + 3], dl               ;ones
    add     rdi, 4
    ret
