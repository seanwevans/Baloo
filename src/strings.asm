; src/strings.asm -- strings(1): print the runs of printable characters.
; Usage: strings [-afo] [-n LEN] [-t FORMAT] [FILE...]   ("-" = stdin)
;   -a  look at all of the file, which is what this does anyway
;   -f  print the name of the file before each run
;   -n  print runs of LEN characters or more, 4 by default
;   -o  the same as -t o
;   -t  print the offset of each run in octal (o), decimal (d) or hex (x)

    %include "include/sysdefs.inc"

    %define PROG "strings"

    %include "include/util.inc"
    %include "include/permute.inc"

    %define IN_CAP 131072

section .bss
    min_len     resq 1
    held        resq 1                  ;a run that is still too short
    held_cap    resq 1
    offset      resq 1                  ;of the block in the file
    name        resq 1
    radix       resd 1
    opt_f       resb 1
    status      resb 1
    digits      resb 32
    in_mem      resb IN_CAP

section .rodata
    optstring   db "afn:ot:", 0
    dash        db "-", 0
    stdin_name  db "{standard input}", 0
    name_end    db ": ", 0

section .text
global _start

_start:
    args_init
    mov     qword [min_len], 4
.options:
    mov     rdi, optstring
    call    getopt_any
    mov     rdi, [opt_arg]
    test    al, al
    jz      .parsed
    cmp     al, 'a'
    je      .options
    cmp     al, 'f'
    je      .f
    cmp     al, 'n'
    je      .n
    cmp     al, 'o'
    je      .octal
    cmp     al, 't'
    jne     .usage
    movzx   eax, word [rdi]
    cmp     eax, 'o'
    je      .octal
    mov     ecx, 10
    cmp     eax, 'd'
    je      .radix
    mov     ecx, 16
    cmp     eax, 'x'
    je      .radix
    die     1, "the format of -t is d, o or x"
.octal:
    mov     ecx, 8
.radix:
    mov     [radix], ecx
    jmp     .options
.f:
    mov     byte [opt_f], 1
    jmp     .options
.n:
    call    parse_uint
    jc      .badlen
    test    rax, rax
    jz      .badlen
    mov     [min_len], rax
    jmp     .options

.parsed:
    call    next_arg
    test    rax, rax
    jnz     .file
    mov     rax, dash
.file:
    mov     rbx, rax
    mov     [name], rax
    mov     rdi, rax
    call    open_in
    jc      .failed
    mov     r12, rax
    test    rax, rax
    jnz     .scan
    mov     qword [name], stdin_name
.scan:
    call    scan
    jnc     .close
    mov     rdi, rbx
    call    warn_errno
    mov     byte [status], 1
.close:
    mov     rdi, r12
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
.badlen:
    die     1, "invalid length"
.usage:
    usage   1, "strings [-afo] [-n LEN] [-t FORMAT] [FILE...]"

; scan: print the runs in the descriptor r12; CF set and rax = -errno when
; reading fails. rbp = length of the run so far, at most min_len.
scan:
    push    rbx
    push    r13
    push    r14
    push    rbp
    xor     ebp, ebp
    mov     qword [offset], 0
.block:
    mov     eax, SYS_READ
    mov     rdi, r12
    mov     rsi, in_mem
    mov     edx, IN_CAP
    syscall
    cmp     rax, -EINTR
    je      .block
    mov     r14, rax
    test    rax, rax
    jle     .eof
    xor     ebx, ebx
.char:
    movzx   r13d, byte [in_mem + rbx]
    lea     eax, [r13 - 32]
    cmp     eax, 126 - 32
    ja      .other
    cmp     rbp, [min_len]
    je      .print
    call    hold
    inc     rbp
    cmp     rbp, [min_len]
    jne     .next
    call    start
    jmp     .next
.print:
    mov     al, r13b
    call    out_byte
.next:
    inc     rbx
    cmp     rbx, r14
    jb      .char
    add     [offset], rbx
    jmp     .block
.other:
    cmp     rbp, [min_len]
    mov     ebp, 0
    jne     .next
    mov     al, 10
    call    out_byte
    jmp     .next
.eof:
    cmp     rbp, [min_len]
    jne     .end
    mov     al, 10
    call    out_byte
.end:
    mov     rax, r14
    add     r14, r14                    ;CF = its sign
    pop     rbp
    pop     r14
    pop     r13
    pop     rbx
    ret

; hold: keep the character r13b as number rbp of a run
hold:
    cmp     rbp, [held_cap]
    jb      .store
    mov     rdi, [held_cap]
    add     rdi, rdi
    jnz     .grow
    mov     edi, 4096
.grow:
    mov     [held_cap], rdi
    call    xalloc
    mov     rdi, rax
    mov     rsi, [held]
    mov     [held], rax
    mov     rcx, rbp
    rep     movsb
.store:
    mov     rax, [held]
    mov     [rax + rbp], r13b
    ret

; start: print the rbp characters held, the last at rbx, and what goes before
start:
    cmp     byte [opt_f], 0
    je      .offset
    mov     rsi, [name]
    call    out_str
    mov     rsi, name_end
    call    out_str
.offset:
    mov     ecx, [radix]
    test    ecx, ecx
    jz      .text
    mov     rax, [offset]
    add     rax, rbx
    sub     rax, rbp
    inc     rax
    mov     rsi, digits + 32
.digit:
    xor     edx, edx
    div     rcx
    add     dl, '0'
    cmp     dl, '9'
    jbe     .put
    add     dl, 'a' - '0' - 10
.put:
    dec     rsi
    mov     [rsi], dl
    test    rax, rax
    jnz     .digit
    mov     rdx, digits + 32
    sub     rdx, rsi
    call    out_buf
    mov     al, ' '
    call    out_byte
.text:
    mov     rsi, [held]
    mov     rdx, rbp
    jmp     out_buf
