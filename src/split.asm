; src/split.asm -- split(1): break a file into pieces.
; Usage: split [-d] [-l N] [-b SIZE] [-n N] [-a LEN] [FILE [PREFIX]]
;                                                    ("-" = stdin)
;   -a  length of the suffixes, 2 by default
;   -b  pieces of SIZE bytes, with a suffix as for dd(1): k, m, g, ...
;   -d  use digits rather than letters for the suffixes
;   -l  pieces of N lines, 1000 by default
;   -n  N pieces of the same size, of which the last one takes the remainder
;
; The pieces are PREFIXaa, PREFIXab, and so on, where PREFIX is x by default.
; Running out of suffixes is an error; the pieces made so far stay.

    %include "include/sysdefs.inc"

    %define PROG "split"

    %include "include/util.inc"
    %include "include/permute.inc"
    %include "include/size.inc"

    %define SYS_FSTAT 5
    %define S_IFMT 0xF000
    %define S_IFREG 0x8000
    %define IN_CAP 131072

section .bss
    in_name     resq 1
    prefix      resq 1
    suffix_len  resq 1
    count       resq 1                  ;lines, bytes or pieces
    out_name    resq 1
    suffix_end  resq 1
    out_fd      resq 1                  ;0 when there is none
    in_fd       resq 1
    buffered    resq 1                  ;fallback for unknown input lengths
    mode        resb 1
    first_char  resb 1                  ;of the suffixes...
    last_char   resb 1
    started     resb 1
    st_in       resb 144
    st_out      resb 144
    in_mem      resb IN_CAP

section .rodata
    optstring   db "a:b:dl:n:", 0
    dash        db "-", 0
    m_default   db "x", 0

section .text
global _start

_start:
    args_init
    mov     qword [suffix_len], 2
    mov     qword [count], 1000
    mov     byte [mode], 'l'
    mov     byte [first_char], 'a'
    mov     byte [last_char], 'z'
.options:
    mov     rdi, optstring
    call    getopt_any
    test    al, al
    jz      .parsed
    cmp     al, '?'
    je      .usage
    cmp     al, 'd'
    je      .digits
    mov     rdi, [opt_arg]
    mov     bl, al
    cmp     al, 'b'
    je      .size
    call    parse_uint
    jmp     .parsed_number
.size:
    call    parse_size
.parsed_number:
    jc      .badnumber
    test    rax, rax
    jz      .badnumber
    cmp     bl, 'a'
    je      .length
    mov     [count], rax
    mov     [mode], bl
    jmp     .options
.length:
    cmp     rax, 255                    ;longer than any name can be
    ja      .badnumber
    mov     [suffix_len], rax
    jmp     .options
.digits:
    mov     byte [first_char], '0'
    mov     byte [last_char], '9'
    jmp     .options

.parsed:
    mov     qword [in_name], dash
    mov     qword [prefix], m_default
    call    next_arg
    test    rax, rax
    jz      .open
    mov     [in_name], rax
    call    next_arg
    test    rax, rax
    jz      .open
    mov     [prefix], rax
    call    next_arg
    test    rax, rax
    jnz     .usage
.open:
    mov     rdi, [in_name]
    call    open_in
    jc      .failed
    mov     [in_fd], rax
    mov     rdi, rax
    mov     eax, SYS_FSTAT
    mov     rsi, st_in
    syscall
    call    make_name
    cmp     byte [mode], 'n'
    je      pieces

; the other two: go through the input block by block, and start a piece when
; there is something to put in it. r12 = what is left of the piece.
    xor     r12d, r12d
.block:
    mov     eax, SYS_READ
    mov     rdi, [in_fd]
    mov     rsi, in_mem
    mov     edx, IN_CAP
    syscall
    cmp     rax, -EINTR
    je      .block
    test    rax, rax
    js      .readfail
    jz      .done
    mov     rbx, in_mem
    lea     rbp, [rbx + rax]
.part:
    cmp     rbx, rbp
    jae     .block
    test    r12, r12
    jnz     .measure
    call    next_piece
    mov     r12, [count]
.measure:
    mov     rdx, rbp
    sub     rdx, rbx
    cmp     byte [mode], 'l'
    je      .lines
    cmp     rdx, r12
    jbe     .taken
    mov     rdx, r12
.taken:
    sub     r12, rdx
    jmp     .write
.lines:
    mov     rdi, rbx
    mov     al, 10
.line:
    mov     rcx, rbp
    sub     rcx, rdi
    jz      .write                      ;the rest is not a whole line
    repne   scasb
    jne     .write
    dec     r12
    jnz     .line
    mov     rdx, rdi
    sub     rdx, rbx
.write:
    mov     rsi, rbx
    add     rbx, rdx
    call    put
    jmp     .part
.done:
    call    close_piece
    finish  0
.readfail:
    mov     rdi, [in_name]
    call    warn_errno
.failed:
    finish  1
.badnumber:
    die     1, "invalid number"
.usage:
    usage   1, "split [-d] [-l N] [-b SIZE] [-n N] [-a LEN] [FILE [PREFIX]]"

; -n: these are made even when there is nothing left for them
pieces:
    mov     eax, [st_in + 24]
    and     eax, S_IFMT
    cmp     eax, S_IFREG
    jne     .unknown
    mov     eax, SYS_LSEEK
    mov     rdi, [in_fd]
    xor     esi, esi
    mov     edx, 1                      ;SEEK_CUR
    syscall
    test    rax, rax
    js      .unknown
    mov     rbp, [st_in + 48]
    sub     rbp, rax
    cmp     rbp, IN_CAP                 ;small synthetic files may report a false size
    jg      .size
.unknown:
    mov     rdi, [in_fd]
    call    slurp
    mov     [buffered], rax
    mov     rbp, rdx
    mov     rax, [slurp_err]
    test    rax, rax
    js      _start.readfail
.size:
    mov     rax, rbp
    xor     edx, edx
    div     qword [count]
    mov     r12, rax
    mov     rbx, in_mem                 ;[rbx,r13) holds unread input
    mov     r13, rbx
    cmp     qword [buffered], 0
    je      .piece
    mov     rbx, [buffered]
    lea     r13, [rbx + rbp]
.piece:
    call    next_piece
    mov     r14, r12
    dec     qword [count]
    jnz     .copy
    mov     r14, rbp
.copy:
    test    r14, r14
    jz      .next
    cmp     rbx, r13
    jb      .write
    mov     eax, SYS_READ
    mov     rdi, [in_fd]
    mov     rsi, in_mem
    mov     edx, IN_CAP
    cmp     rbp, rdx
    cmovb   rdx, rbp
    syscall
    cmp     rax, -EINTR
    je      .copy
    test    rax, rax
    js      _start.readfail
    jz      .short
    mov     rbx, in_mem
    lea     r13, [rbx + rax]
.write:
    mov     rsi, rbx
    mov     rdx, r13
    sub     rdx, rbx
    cmp     rdx, r14
    cmova   rdx, r14
    add     rbx, rdx
    sub     rbp, rdx
    sub     r14, rdx
    call    put
    jmp     .copy
.next:
    cmp     qword [count], 0
    jne     .piece
    jmp     _start.done
.short:
    die     1, "input shrank while splitting"

; make_name: set out_name to the first name
make_name:
    push    rbx
    mov     rbx, [prefix]
    xor     ecx, ecx
.length:
    cmp     byte [rbx + rcx], 0
    je      .room
    inc     rcx
    jmp     .length
.room:
    push    rcx
    mov     rdi, rcx
    add     rdi, [suffix_len]
    inc     rdi
    call    xalloc
    pop     rcx
    mov     [out_name], rax
    mov     rdi, rax
    mov     rsi, rbx
    rep     movsb
    mov     rcx, [suffix_len]
    mov     al, [first_char]
    rep     stosb
    mov     [suffix_end], rdi
    pop     rbx
    ret

; next_piece: finish the piece before and open the next one
next_piece:
    push    rbx
    call    close_piece
    cmp     byte [started], 0
    mov     byte [started], 1
    je      .open
    mov     rdi, [suffix_end]
    mov     rcx, [suffix_len]
.carry:
    dec     rdi
    mov     al, [rdi]
    cmp     al, [last_char]
    jne     .increase
    mov     al, [first_char]
    mov     [rdi], al
    dec     rcx
    jnz     .carry
    die     1, "suffixes exhausted"
.increase:
    inc     byte [rdi]
.open:                                  ;do not truncate it yet: it could be
    mov     eax, SYS_OPEN               ;what we read
    mov     rdi, [out_name]
    mov     esi, O_WRONLY | O_CREAT
    mov     edx, 0o666
    syscall
    test    rax, rax
    js      out_failure
    mov     [out_fd], rax
    mov     rdi, rax
    mov     eax, SYS_FSTAT
    mov     rsi, st_out
    syscall
    mov     eax, [st_out + 24]
    and     eax, S_IFMT
    cmp     eax, S_IFREG
    jne     .out
    mov     rax, [st_out]
    cmp     rax, [st_in]
    jne     .truncate
    mov     rax, [st_out + 8]
    cmp     rax, [st_in + 8]
    je      .same
.truncate:
    mov     eax, SYS_FTRUNCATE
    mov     rdi, [out_fd]
    xor     esi, esi
    syscall
    test    rax, rax
    js      out_failure
.out:
    pop     rbx
    ret
.same:
    die     1, "a piece would overwrite the input"

close_piece:
    mov     rdi, [out_fd]
    test    rdi, rdi
    jz      .out
    mov     qword [out_fd], 0
    mov     eax, SYS_CLOSE
    syscall
    test    rax, rax
    js      out_failure
.out:
    ret

put:
    mov     rdi, [out_fd]
    call    write_all
    jc      out_failure
    ret

out_failure:
    mov     rdi, [out_name]
    call    warn_errno
    finish  1
