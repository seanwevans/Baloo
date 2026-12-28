; src/sum.asm -- sum(1): checksum and count the blocks in a file.
; Usage: sum [-r|-s] [FILE...]
;   -r  BSD algorithm, 1 KiB blocks (default)
;   -s  System V algorithm, 512 byte blocks

    %include "include/sysdefs.inc"

    %define PROG "sum"

    %include "include/util.inc"

    %define BUFFER_SIZE 65536

section .bss
    buffer      resb BUFFER_SIZE
    sysv        resb 1
    named       resb 1

section .rodata
    optstring   db "rs", 0
    dash        db "-", 0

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
    cmp     al, 's'
    sete    [sysv]
    jmp     .options
.parsed:
    xor     ebp, ebp                    ;exit status
    call    next_arg
    test    rax, rax
    setnz   [named]
    jnz     .file
    mov     rax, dash
.file:
    mov     r12, rax
    mov     rdi, rax
    call    open_in
    jc      .failed
    mov     rbx, rax
    xor     r13d, r13d                  ;checksum
    xor     r14d, r14d                  ;bytes
.read:
    xor     eax, eax
    mov     rdi, rbx
    mov     rsi, buffer
    mov     edx, BUFFER_SIZE
    syscall
    test    rax, rax
    jz      .eof
    js      .unreadable
    add     r14, rax
    mov     rsi, buffer
    lea     rcx, [rsi + rax]
    cmp     byte [sysv], 0
    jne     .sysv
.bsd:
    ror     r13w, 1
    movzx   eax, byte [rsi]
    add     r13w, ax
    inc     rsi
    cmp     rsi, rcx
    jb      .bsd
    jmp     .read
.sysv:
    movzx   eax, byte [rsi]
    add     r13d, eax
    inc     rsi
    cmp     rsi, rcx
    jb      .sysv
    jmp     .read
.eof:
    mov     rdi, rbx
    call    close_in
    cmp     byte [sysv], 0
    jne     .print_sysv
    movzx   eax, r13w
    mov     r8d, 5
    mov     r9b, '0'
    call    out_uint_pad
    mov     al, ' '
    call    out_byte
    lea     rax, [r14 + 1023]
    shr     rax, 10
    mov     r8d, 5
    mov     r9b, ' '
    call    out_uint_pad
    jmp     .name
.print_sysv:
    movzx   eax, r13w                   ;fold the carries back in, twice
    shr     r13d, 16
    add     eax, r13d
    movzx   ecx, ax
    shr     eax, 16
    add     eax, ecx
    call    out_uint
    mov     al, ' '
    call    out_byte
    lea     rax, [r14 + 511]
    shr     rax, 9
    call    out_uint
.name:
    cmp     byte [named], 0
    je      .end
    mov     al, ' '
    call    out_byte
    mov     rsi, r12
    call    out_str
.end:
    mov     al, 10
    call    out_byte
    jmp     .next
.unreadable:
    mov     rdi, r12
    call    warn_errno
    mov     rdi, rbx
    call    close_in
.failed:
    mov     ebp, 1
.next:
    call    next_arg
    test    rax, rax
    jnz     .file
    finish  rbp
.usage:
    usage   1, "sum [-r|-s] [FILE...]"
