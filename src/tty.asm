; src/tty.asm -- tty(1): print the name of the terminal on standard input.
; Usage: tty [-s]
; Exits 0 when it is a terminal and 1 when it is not; -s prints nothing.

    %include "include/sysdefs.inc"

    %define PROG "tty"

    %include "include/util.inc"

    %define TCGETS 0x5401
    %define NAME_CAP 4096

section .bss
    termios     resb 64
    name        resb NAME_CAP

section .rodata
    optstring   db "s", 0
    fd_path     db "/proc/self/fd/0", 0
    not_a_tty   db "not a tty", 10, 0

section .text
global _start

_start:
    args_init
    xor     ebx, ebx                    ;-s
.options:
    mov     rdi, optstring
    call    getopt
    test    al, al
    jz      .check
    cmp     al, 's'
    jne     .usage
    inc     ebx
    jmp     .options
.check:
    mov     eax, SYS_IOCTL
    xor     edi, edi
    mov     esi, TCGETS
    mov     rdx, termios
    syscall
    test    rax, rax
    js      .no
    test    ebx, ebx
    jnz     .yes
    mov     eax, SYS_READLINK
    mov     rdi, fd_path
    mov     rsi, name
    mov     edx, NAME_CAP
    syscall
    test    rax, rax
    js      .no
    mov     rsi, name
    mov     rdx, rax
    call    out_buf
    mov     al, 10
    call    out_byte
.yes:
    finish  0
.no:
    test    ebx, ebx
    jnz     .silent
    mov     rsi, not_a_tty
    call    out_str
.silent:
    finish  1
.usage:
    usage   2, "tty [-s]"
