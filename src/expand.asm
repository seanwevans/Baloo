; src/expand.asm -- expand(1): convert tabs to spaces.
; Usage: expand [-i] [-t N | -t N1,N2,...] [FILE...]
;   -i  only the tabs before the first other character of a line
;   -t  a tab every N columns (default 8), or just at those given; a tab past
;       the last of them becomes one space

    %include "include/sysdefs.inc"

    %define PROG "expand"

    %include "include/util.inc"
    %include "include/tabstops.inc"

    %define BUFFER_SIZE 65536

section .bss
    buffer      resb BUFFER_SIZE
    opt_i       resb 1
    status      resb 1

section .rodata
    optstring   db "it:", 0
    dash        db "-", 0

section .text
global _start

; r12 = column, r13 = file name, r14 = bytes left in the buffer, r15 = cursor,
; rbx = fd, ebp = still converting on this line
_start:
    args_init
.options:
    mov     rdi, optstring
    call    getopt
    test    al, al
    jz      .parsed
    cmp     al, 'i'
    je      .initial
    cmp     al, 't'
    jne     .usage
    mov     rdi, [opt_arg]
    call    add_stops
    jc      .badstop
    jmp     .options
.initial:
    mov     byte [opt_i], 1
    jmp     .options
.parsed:
    xor     r12d, r12d
    mov     ebp, 1
    call    next_arg
    test    rax, rax
    jnz     .file
    mov     rax, dash
.file:
    mov     r13, rax
    mov     rdi, rax
    call    open_in
    jc      .failed
    mov     rbx, rax
.read:
    xor     eax, eax
    mov     rdi, rbx
    mov     rsi, buffer
    mov     edx, BUFFER_SIZE
    syscall
    cmp     rax, -EINTR
    je      .read
    test    rax, rax
    jz      .eof
    js      .unreadable
    mov     r14, rax
    mov     r15, buffer
.byte:
    mov     al, [r15]
    inc     r15
    cmp     al, 10
    je      .newline
    test    ebp, ebp
    jz      .put
    cmp     al, 9
    je      .tab
    cmp     al, 8
    je      .backspace
    inc     r12
    cmp     al, ' '
    je      .put
.other:
    cmp     byte [opt_i], 0
    je      .put
    xor     ebp, ebp
.put:
    call    out_byte
.next:
    dec     r14
    jnz     .byte
    jmp     .read
.backspace:
    test    r12, r12
    jz      .other
    dec     r12
    jmp     .other
.newline:
    xor     r12d, r12d
    mov     ebp, 1
    jmp     .put
.tab:
    mov     rax, r12
    call    next_stop
    lea     rcx, [r12 + 1]
    cmovc   rax, rcx
    mov     rcx, r12
    mov     r12, rax
    sub     rax, rcx
    push    rax
.space:
    mov     al, ' '
    call    out_byte
    dec     qword [rsp]
    jnz     .space
    pop     rax
    jmp     .next
.unreadable:
    mov     rdi, r13
    call    warn_errno
    mov     byte [status], 1
.eof:
    mov     rdi, rbx
    call    close_in
    jmp     .following
.failed:
    mov     byte [status], 1
.following:
    call    next_arg
    test    rax, rax
    jnz     .file
    movzx   edi, byte [status]
    jmp     finish_rdi
.badstop:
    die     1, "invalid tab stops"
.usage:
    usage   1, "expand [-i] [-t STOPS] [FILE...]"
