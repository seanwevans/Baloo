; src/pathchk.asm -- pathchk(1): check whether path names are valid.
; Usage: pathchk [-pP] PATH...
;   -p  whether they are on any POSIX system: no longer than 255 bytes, with
;       parts of up to 14, made of letters, digits, ".", "_" and "-"
;   -P  whether they are not empty and no part starts with "-"
; Without -p they have to be shorter than 4096 bytes with parts of up to 255,
; and no part before the last may be something else than a directory.

    %include "include/sysdefs.inc"

    %define PROG "pathchk"

    %include "include/util.inc"

    %define SYS_LSTAT_ID 6

section .bss
    stat_buf    resb 144
    max_path    resq 1
    max_name    resq 1
    opt_p       resb 1
    opt_P       resb 1
    status      resb 1

section .rodata
    optstring   db "pP", 0
    m_program   db PROG, ": ", 0
    m_empty     db "empty path name", 10, 0
    m_long      db ": the path is too long", 10, 0
    m_part      db ": a part of the path is too long", 10, 0
    m_char      db ": a character is not portable", 10, 0
    m_dash      db ": a part starts with -", 10, 0
    nothing     db 0

section .text
global _start

_start:
    args_init
    mov     qword [max_path], 4095
    mov     qword [max_name], 255
.options:
    mov     rdi, optstring
    call    getopt
    test    al, al
    jz      .parsed
    cmp     al, 'P'
    je      .leading
    cmp     al, 'p'
    jne     .usage
    mov     byte [opt_p], 1
    mov     qword [max_path], 255
    mov     qword [max_name], 14
    jmp     .options
.leading:
    mov     byte [opt_P], 1
    jmp     .options
.parsed:
    call    next_arg
    test    rax, rax
    jz      .usage
.path:
    mov     rbx, rax
    call    check
    call    next_arg
    test    rax, rax
    jnz     .path
    movzx   edi, byte [status]
    jmp     finish_rdi
.usage:
    usage   1, "pathchk [-pP] PATH..."

; check: check the path rbx
check:
    mov     rdi, m_empty
    cmp     byte [rbx], 0
    je      .empty
    xor     ecx, ecx                    ;position
    xor     edx, edx                    ;length of the part
.char:
    mov     al, [rbx + rcx]
    test    al, al
    jz      .end
    inc     rcx
    cmp     al, '/'
    je      .slash
    inc     rdx
    mov     rdi, m_part
    cmp     rdx, [max_name]
    ja      .bad
    cmp     al, '-'
    je      .dash
    cmp     byte [opt_p], 0
    je      .char
    cmp     al, '.'
    je      .char
    cmp     al, '_'
    je      .char
    mov     ah, al
    sub     ah, '0'
    cmp     ah, 9
    jbe     .char
    or      al, 32
    sub     al, 'a'
    cmp     al, 25
    jbe     .char
    mov     rdi, m_char
    jmp     .bad
.dash:
    cmp     rdx, 1
    jne     .char
    mov     rdi, m_dash
    cmp     byte [opt_P], 0
    je      .char
    jmp     .bad
.slash:
    xor     edx, edx
    jmp     .char
.end:
    mov     rdi, m_long
    cmp     rcx, [max_path]
    ja      .bad
    cmp     byte [opt_p], 0
    jne     .out
    mov     eax, SYS_LSTAT_ID
    mov     rdi, rbx
    mov     rsi, stat_buf
    syscall
    test    rax, rax
    jns     .out
    cmp     rax, -ENOENT                ;that is fine
    je      .out
    mov     rdi, rbx
    call    warn_errno
    jmp     .failed
.empty:
    mov     rbx, nothing
.bad:
    push    rdi
    mov     rsi, m_program
    call    err_str
    mov     rsi, rbx
    call    err_str
    pop     rsi
    call    err_str
.failed:
    mov     byte [status], 1
.out:
    ret
