; src/lp.asm -- lp(1): send files to a printer.
; Usage: lp [FILE...]
;
; The data goes to the first line printer device that opens. With none, that
; is reported and it goes to standard output instead. "-", or no operand, is
; standard input.

    %include "include/sysdefs.inc"

    %define PROG "lp"

    %include "include/util.inc"

    %define BUFFER_SIZE 65536

section .bss
    buffer      resb BUFFER_SIZE

section .rodata
    optstring   db 0
    dash        db "-", 0
    devices     db "/dev/usb/lp0", 0, "/dev/lp0", 0, 0

section .text
global _start

_start:
    args_init
    mov     rdi, optstring
    call    getopt
    test    al, al
    jnz     .usage
    mov     rbx, devices
.device:
    mov     eax, SYS_OPEN
    mov     rdi, rbx
    mov     esi, O_WRONLY
    xor     edx, edx
    syscall
    mov     r13, rax                    ;printer
    test    rax, rax
    jns     .ready
.skip:
    inc     rbx
    cmp     byte [rbx - 1], 0
    jne     .skip
    cmp     byte [rbx], 0
    jne     .device
    warnx   "cannot open printer"
    mov     r13d, STDOUT_FILENO
.ready:
    xor     r14d, r14d                  ;exit status
    call    next_arg
    test    rax, rax
    jnz     .file
    mov     rax, dash
.file:
    mov     r12, rax
    mov     rdi, rax
    call    open_in
    jc      .failed
    mov     rbx, rax
.copy:
    xor     eax, eax
    mov     rdi, rbx
    mov     rsi, buffer
    mov     edx, BUFFER_SIZE
    syscall
    test    rax, rax
    jz      .eof
    js      .unreadable
    mov     rdi, r13
    mov     rsi, buffer
    mov     rdx, rax
    call    write_all
    jnc     .copy
    jmp     out_failed
.unreadable:
    mov     rdi, r12
    call    warn_errno
    mov     r14d, 1
.eof:
    mov     rdi, rbx
    call    close_in
    jmp     .next
.failed:
    mov     r14d, 1
.next:
    call    next_arg
    test    rax, rax
    jnz     .file
    finish  r14
.usage:
    usage   1, "lp [FILE...]"
