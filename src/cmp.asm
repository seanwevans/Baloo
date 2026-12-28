; src/cmp.asm -- cmp(1): compare two files byte by byte.
; Usage: cmp [-ls] [-n N] FILE1 [FILE2 [SKIP1 [SKIP2]]]
;   -l     list all bytes that differ: position, and both values in octal
;   -s     print nothing, only set the exit status
;   -n     compare N bytes at most
;   SKIPn  leave out that many bytes at the start of the file
;
; "-" is standard input, and also what FILE1 is compared with on its own. The
; exit status is 0 for equal files, 1 for others and 2 after an error.

    %include "include/sysdefs.inc"

    %define PROG "cmp"

    %include "include/util.inc"
    %include "include/permute.inc"

    %define CAP 65536

    struc input
    .name       resq 1
    .fd         resq 1
    .skip       resq 1
    .length     resq 1                  ;of what is in the buffer
    .buffer     resb CAP
.size:
    endstruc

section .bss
    one         resb input.size
    two         resb input.size
    limit       resq 1                  ;bytes left to compare
    opt_l       resb 1
    opt_s       resb 1
    status      resb 1

section .rodata
    optstring   db "ln:s", 0
    dash        db "-", 0
    m_differ    db " differ: char ", 0
    m_line      db ", line ", 0
    m_eof       db "cmp: EOF on ", 0
    m_after     db " after byte ", 0

section .text
global _start

; r12 = bytes compared, r13 = newlines among them, r14 = position in the
; buffers, r15 = bytes to compare in them
_start:
    args_init
    or      qword [limit], -1
.options:
    mov     rdi, optstring
    call    getopt_any
    test    al, al
    jz      .parsed
    mov     rcx, opt_l
    cmp     al, 'l'
    je      .flag
    mov     rcx, opt_s
    cmp     al, 's'
    je      .flag
    cmp     al, 'n'
    jne     .usage
    mov     rdi, [opt_arg]
    call    parse_uint
    jc      .badnumber
    mov     [limit], rax
    jmp     .options
.flag:
    mov     byte [rcx], 1
    jmp     .options
.parsed:
    call    next_arg
    test    rax, rax
    jz      .usage
    mov     [one + input.name], rax
    call    next_arg
    test    rax, rax
    jnz     .second
    mov     rax, dash
.second:
    mov     [two + input.name], rax
    mov     rbx, one
.skip:
    call    next_arg
    test    rax, rax
    jz      .open
    mov     rdi, rax
    call    parse_uint
    jc      .badnumber
    mov     [rbx + input.skip], rax
    cmp     rbx, two
    mov     rbx, two
    jne     .skip
    call    next_arg
    test    rax, rax
    jnz     .usage
.open:
    mov     rbx, one
    call    open_input
    mov     rbx, two
    call    open_input
    xor     r12d, r12d
    xor     r13d, r13d

.block:
    mov     rbx, one
    call    fill
    mov     rbx, two
    call    fill
    mov     r15, [one + input.length]
    cmp     r15, [two + input.length]
    cmova   r15, [two + input.length]
    xor     r14d, r14d
.compare:
    cmp     r14, r15
    jae     .compared
    mov     al, [one + input.buffer + r14]
    cmp     al, [two + input.buffer + r14]
    jne     .differ
.next:
    inc     r14
    cmp     al, 10
    jne     .compare
    inc     r13
    jmp     .compare
.compared:
    add     r12, r15
    sub     [limit], r15
    mov     rax, [one + input.length]
    cmp     rax, [two + input.length]
    jne     .shorter
    test    rax, rax
    jnz     .block
.done:
    movzx   edi, byte [status]
    jmp     finish_rdi

.differ:
    mov     byte [status], 1
    cmp     byte [opt_s], 0
    jne     .done
    lea     rbx, [r12 + r14 + 1]
    cmp     byte [opt_l], 0
    jne     .list
    mov     rsi, [one + input.name]
    call    out_str
    mov     al, ' '
    call    out_byte
    mov     rsi, [two + input.name]
    call    out_str
    mov     rsi, m_differ
    call    out_str
    mov     rax, rbx
    call    out_uint
    mov     rsi, m_line
    call    out_str
    lea     rax, [r13 + 1]
    call    out_uint
    mov     al, 10
    call    out_byte
    jmp     .done
.list:
    mov     rax, rbx
    call    out_uint
    movzx   ebx, byte [one + input.buffer + r14]
    call    out_octal
    movzx   ebx, byte [two + input.buffer + r14]
    call    out_octal
    mov     al, 10
    call    out_byte
    mov     al, [one + input.buffer + r14]
    jmp     .next

.shorter:                               ;one of them has ended
    mov     byte [status], 1
    cmp     byte [opt_s], 0
    jne     .done
    mov     rax, [one + input.length]
    cmp     rax, [two + input.length]
    mov     rbx, [one + input.name]
    cmova   rbx, [two + input.name]
    call    out_flush
    mov     rsi, m_eof
    call    err_str
    mov     rsi, rbx
    call    err_str
    mov     rsi, m_after
    call    err_str
    mov     rax, r12
    call    err_uint
    cmp     byte [opt_l], 0
    jne     .end
    mov     rsi, m_line
    call    err_str
    mov     rax, r13
    call    err_uint
.end:
    mov     rsi, .newline
    call    err_str
    jmp     .done
.newline:
    db 10, 0
.badnumber:
    die     2, "invalid number"
.usage:
    usage   2, "cmp [-ls] [-n N] FILE1 [FILE2 [SKIP1 [SKIP2]]]"

; open_input: open the input rbx and skip what is to be skipped
open_input:
    mov     rdi, [rbx + input.name]
    cmp     word [rdi], '-'             ;and the end of the string
    je      .open
    mov     eax, SYS_OPEN
    xor     esi, esi
    syscall
    test    rax, rax
    js      failed
    mov     [rbx + input.fd], rax
.open:
    cmp     qword [rbx + input.skip], 0
    je      .out
    mov     rdx, CAP
    cmp     rdx, [rbx + input.skip]
    cmova   rdx, [rbx + input.skip]
    lea     rsi, [rbx + input.buffer]
    call    read_some
    sub     [rbx + input.skip], rax
    test    rax, rax
    jnz     .open
.out:
    ret

; fill: read the next block of the input rbx, but not beyond the limit
fill:
    mov     qword [rbx + input.length], 0
.more:
    mov     rdx, CAP
    cmp     rdx, [limit]
    cmova   rdx, [limit]
    mov     rax, [rbx + input.length]
    sub     rdx, rax
    jz      .out
    lea     rsi, [rbx + input.buffer + rax]
    call    read_some
    add     [rbx + input.length], rax
    test    rax, rax
    jnz     .more
.out:
    ret

; read_some: read up to rdx bytes of the input rbx to rsi -> rax, 0 at the end
read_some:
    mov     eax, SYS_READ
    mov     rdi, [rbx + input.fd]
    syscall
    cmp     rax, -EINTR
    je      read_some
    test    rax, rax
    js      failed
    ret

; failed: report the error rax for the input rbx and end the program
failed:
    cmp     byte [opt_s], 0
    jne     .quiet
    mov     rdi, [rbx + input.name]
    call    warn_errno
.quiet:
    finish  2

; out_octal: print a space and ebx in octal
out_octal:
    mov     al, ' '
    call    out_byte
    mov     eax, ebx
    shr     eax, 6
    jz      .two
    add     al, '0'
    call    out_byte
    jmp     .second
.two:
    cmp     ebx, 8
    jb      .one
.second:
    mov     eax, ebx
    shr     eax, 3
    and     eax, 7
    add     al, '0'
    call    out_byte
.one:
    mov     eax, ebx
    and     eax, 7
    add     al, '0'
    jmp     out_byte

; err_uint: write rax to standard error
err_uint:
    call    fmt_uint
    mov     edi, STDERR_FILENO
    jmp     write_all
