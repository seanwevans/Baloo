; src/yes.asm -- yes(1): print a line until killed or the output goes away.
; Usage: yes [STRING...]      (default "y")

    %include "include/sysdefs.inc"

    %define PROG "yes"

    %include "include/util.inc"

section .rodata
    y_word      db "y", 0

section .text
global _start

_start:
    args_init
    mov     rbx, [opt_argv]
    mov     r12, [opt_argc]
    cmp     r12, 1
    jg      .have
    mov     qword [rbx], y_word         ;argv[0] stands in for the operand
    sub     rbx, 8
    inc     r12
.have:
    add     rbx, 8                      ;first word
    dec     r12                         ;how many

; Lines are assembled in the output buffer, which goes out whenever it fills;
; a write that fails (the reader left, the disk is full) ends the program.
.line:
    xor     r13d, r13d
.word:
    mov     rsi, [rbx + r13*8]
    call    out_str
    inc     r13
    mov     al, 10
    cmp     r13, r12
    je      .end
    mov     al, ' '
    call    out_byte
    jmp     .word
.end:
    call    out_byte
    jmp     .line
