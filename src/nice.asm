; src/nice.asm -- nice(1): run a command with an altered scheduling priority.
; Usage: nice [-n INCREMENT] [COMMAND [ARG...]]
;
; INCREMENT is added to the current nice value (default 10); it may be negative
; for a privileged caller, and the old "-INCREMENT" spelling is accepted too.
; Without COMMAND the current nice value is printed. When the value cannot be
; changed that is reported and the command runs anyway. Exits 127 when the
; command is not found, 126 when it cannot be run, 125 when nice itself fails.

    %include "include/sysdefs.inc"

    %define PROG "nice"

    %include "include/util.inc"

section .rodata
    optstring   db "n:", 0

section .text
global _start

_start:
    args_init
    mov     r12d, 10                    ;increment
    xor     r13d, r13d                  ;set when one was given
.options:
    mov     rcx, [opt_idx]
    cmp     rcx, [opt_argc]
    jge     .parsed
    mov     rax, [opt_argv]
    mov     rdi, [rax + rcx*8]
    cmp     byte [rdi], '-'             ;"-5", "--5" and "-+5"
    jne     .getopt
    inc     rdi
    movzx   eax, byte [rdi]
    cmp     al, '-'
    je      .signed
    cmp     al, '+'
    jne     .digit
.signed:
    movzx   eax, byte [rdi + 1]
.digit:
    sub     al, '0'
    cmp     al, 9
    ja      .getopt
    inc     qword [opt_idx]
    jmp     .number
.getopt:
    mov     rdi, optstring
    call    getopt
    test    al, al
    jz      .parsed
    cmp     al, 'n'
    jne     .usage
    mov     rdi, [opt_arg]
.number:
    call    parse_int
    jc      .badnum
    mov     ecx, 40                     ;more than the whole range either way
    cmp     rax, rcx
    cmovg   rax, rcx
    neg     rcx
    cmp     rax, rcx
    cmovl   rax, rcx
    mov     r12, rax
    inc     r13d
    jmp     .options

.parsed:
    mov     eax, SYS_GETPRIORITY
    xor     edi, edi                    ;PRIO_PROCESS
    xor     esi, esi
    syscall
    mov     ebx, 20                     ;the kernel returns 20 - nice
    sub     rbx, rax
    mov     rcx, [opt_idx]
    cmp     rcx, [opt_argc]
    jge     .print
    lea     rdx, [rbx + r12]
    mov     eax, SYS_SETPRIORITY
    xor     edi, edi
    xor     esi, esi
    syscall
    test    rax, rax
    jns     .run
    xor     edi, edi
    call    warn_errno
.run:
    mov     rcx, [opt_idx]
    mov     rax, [opt_argv]
    lea     rdi, [rax + rcx*8]
    jmp     exec_or_die

.print:
    test    r13d, r13d                  ;an increment needs a command
    jnz     .usage
    test    rbx, rbx
    jns     .positive
    mov     al, '-'
    call    out_byte
    neg     rbx
.positive:
    mov     rax, rbx
    call    out_uint
    mov     al, 10
    call    out_byte
    finish  0
.badnum:
    die     125, "invalid increment"
.usage:
    usage   125, "nice [-n INCREMENT] [COMMAND [ARG...]]"
