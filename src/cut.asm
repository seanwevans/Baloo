; src/cut.asm -- cut(1): print parts of lines.
; Usage: cut -b LIST [-nz] [FILE...]
;        cut -c LIST [-z] [FILE...]
;        cut -f LIST [-d DELIM] [-sz] [FILE...]
;   -b, -c  the bytes to print (-c does not know multibyte characters, and so
;           -n has no effect)
;   -f      the fields to print, separated by tabs or by DELIM
;   -s      leave out lines without a delimiter instead of printing them whole
;   -z      lines end in NUL instead of newline
;
; LIST is numbers and ranges like N, N-M, N- or -M, separated by commas.
; Whatever order they are in, parts are printed once, as they are in the line.

    %include "include/sysdefs.inc"

    %define PROG "cut"

    %include "include/util.inc"
    %include "include/permute.inc"
    %include "include/lines.inc"

section .bss
    reader      resb LR_SIZE
    list        resq 1
    ranges      resq 1                  ;pairs of first and last, sorted
    range_end   resq 1
    kind        resb 1                  ;'b' or 'f'
    has_delim   resb 1
    opt_s       resb 1
    status      resb 1

section .data
    delim       db 9
    line_end    db 10

section .rodata
    optstring   db "b:c:d:f:nsz", 0
    dash        db "-", 0

section .text
global _start

_start:
    args_init
.options:
    mov     rdi, optstring
    call    getopt_any
    test    al, al
    jz      .parsed
    mov     rdi, [opt_arg]
    cmp     al, 'b'
    je      .bytes
    cmp     al, 'c'
    je      .bytes
    cmp     al, 'f'
    je      .list
    cmp     al, 'd'
    je      .delim
    cmp     al, 'n'
    je      .options
    cmp     al, 's'
    je      .only
    cmp     al, 'z'
    jne     .usage
    mov     byte [lr_delim], 0
    mov     byte [line_end], 0
    jmp     .options
.bytes:
    mov     al, 'b'
.list:
    cmp     byte [kind], 0              ;only one of -b, -c and -f
    jne     .usage
    mov     [kind], al
    mov     [list], rdi
    jmp     .options
.delim:
    mov     al, [rdi]
    mov     [delim], al
    mov     byte [has_delim], 1
    test    al, al
    jz      .options
    cmp     byte [rdi + 1], 0
    je      .options
    die     1, "the delimiter has to be a single byte"
.only:
    mov     byte [opt_s], 1
    jmp     .options

.parsed:
    cmp     byte [kind], 0
    je      .usage
    cmp     byte [kind], 'f'
    je      .ranges
    mov     al, [opt_s]
    or      al, [has_delim]
    jnz     .usage
.ranges:
    call    parse_list
    jc      .badlist
    call    next_arg
    test    rax, rax
    jnz     .file
    mov     rax, dash
.file:
    mov     r12, rax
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
    jc      .eof
    cmp     byte [kind], 'f'
    je      .fields
    call    cut_bytes
    jmp     .line
.fields:
    call    cut_fields
    jmp     .line
.eof:
    mov     rdi, [reader + LR_FD]
    call    close_in
    mov     rax, [reader + LR_ERR]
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
.badlist:
    die     1, "invalid list of positions"
.usage:
    usage   1, "cut {-b LIST | -c LIST | -f LIST [-d DELIM] [-s]} [-nz] [FILE...]"

; parse_list: read [list] into [ranges]. CF set when it is malformed.
parse_list:
    push    rbx
    mov     rbx, [list]
    mov     rdi, rbx                    ;a range takes at least two characters
    or      rcx, -1                     ;with its comma
    xor     eax, eax
    repne   scasb
    not     rcx
    lea     rdi, [rcx*8 + 16]
    call    xalloc
    mov     [ranges], rax
    mov     r9, rax                     ;end
.range:
    mov     r10d, 1                     ;first
    or      r11, -1                     ;last
    shr     r11, 1
    cmp     byte [rbx], '-'
    je      .last
    call    .number
    jc      .bad
    mov     r10, rax
    cmp     byte [rbx], '-'
    je      .last
    mov     r11, rax
    jmp     .add
.last:
    inc     rbx
    movzx   eax, byte [rbx]
    sub     eax, '0'
    cmp     eax, 9
    ja      .open
    call    .number
    jc      .bad
    mov     r11, rax
    cmp     r11, r10
    jb      .bad
    jmp     .add
.open:
    lea     rax, [rbx - 1]              ;"N-", but not "-" alone
    cmp     rax, [list]
    je      .bad
    movzx   eax, byte [rbx - 2]
    sub     eax, '0'
    cmp     eax, 9
    ja      .bad
.add:
    mov     rdi, r9                     ;insert it by its first position
.shift:
    cmp     rdi, [ranges]
    je      .store
    cmp     [rdi - 16], r10
    jbe     .store
    mov     rax, [rdi - 16]
    mov     [rdi], rax
    mov     rax, [rdi - 8]
    mov     [rdi + 8], rax
    sub     rdi, 16
    jmp     .shift
.store:
    mov     [rdi], r10
    mov     [rdi + 8], r11
    add     r9, 16
    mov     al, [rbx]
    inc     rbx
    cmp     al, ','
    je      .range
    cmp     al, ' '
    je      .range
    cmp     al, 9
    je      .range
    test    al, al
    jnz     .bad

    mov     rsi, [ranges]               ;merge those that meet
    mov     rdi, rsi
.merge:
    add     rsi, 16
    cmp     rsi, r9
    jae     .merged
    mov     rax, [rsi]
    mov     rdx, [rsi + 8]
    dec     rax
    cmp     rax, [rdi + 8]
    ja      .apart
    cmp     rdx, [rdi + 8]
    jbe     .merge
    mov     [rdi + 8], rdx
    jmp     .merge
.apart:
    inc     rax
    add     rdi, 16
    mov     [rdi], rax
    mov     [rdi + 8], rdx
    jmp     .merge
.merged:
    add     rdi, 16
    mov     [range_end], rdi
    pop     rbx
    clc
    ret
.bad:
    pop     rbx
    stc
    ret
.number:                                ;at rbx -> rax, at least 1
    xor     eax, eax
.digit:
    movzx   ecx, byte [rbx]
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .end
    imul    rax, 10
    jo      .invalid
    add     rax, rcx
    js      .invalid
    inc     rbx
    jmp     .digit
.end:
    cmp     rax, 1                      ;CF set for 0 or nothing
    ret
.invalid:
    stc
    ret

; cut_bytes: print the parts of the line rsi, rdx
cut_bytes:
    push    rbx
    push    r12
    push    r13
    mov     r12, rsi
    mov     r13, rdx
    mov     rbx, [ranges]
.range:
    mov     rax, [rbx]
    cmp     rax, r13
    ja      .end
    mov     rdx, [rbx + 8]
    cmp     rdx, r13
    cmova   rdx, r13
    sub     rdx, rax
    inc     rdx
    lea     rsi, [r12 + rax - 1]
    call    out_buf
    add     rbx, 16
    cmp     rbx, [range_end]
    jb      .range
.end:
    mov     al, [line_end]
    call    out_byte
    pop     r13
    pop     r12
    pop     rbx
    ret

; cut_fields: the same for fields. Within, r12 = position, r13 = end,
; r14 = field number, r15 = 1 once something is printed
cut_fields:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    mov     r12, rsi
    lea     r13, [rsi + rdx]
    mov     rdi, rsi
    mov     rcx, rdx
    mov     al, [delim]
    test    rcx, rcx
    jz      .whole
    repne   scasb
    jne     .whole
    mov     rbx, [ranges]
    mov     r14d, 1
    xor     r15d, r15d
.field:
    mov     rdi, r12
    mov     rcx, r13
    sub     rcx, r12
    lea     rdx, [rdi + rcx + 1]        ;as if one more delimiter followed
    jz      .found
    mov     al, [delim]
    repne   scasb
    jne     .found
    mov     rdx, rdi
.found:                                 ;rdx = start of the next field
    cmp     r14, [rbx]
    jb      .next
    push    rdx
    test    r15d, r15d
    jz      .first
    mov     al, [delim]
    call    out_byte
.first:
    mov     r15d, 1
    mov     rdx, [rsp]
    mov     rsi, r12
    sub     rdx, rsi
    dec     rdx
    call    out_buf
    pop     rdx
    cmp     r14, [rbx + 8]
    jb      .next
    add     rbx, 16
    cmp     rbx, [range_end]
    jae     .end
.next:
    inc     r14
    mov     r12, rdx
    cmp     r12, r13
    jbe     .field
.end:
    mov     al, [line_end]
    call    out_byte
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret
.whole:
    cmp     byte [opt_s], 0
    jne     .out
    mov     rsi, r12
    mov     rdx, r13
    sub     rdx, r12
    call    out_buf
    jmp     .end
