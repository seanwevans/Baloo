; src/who.asm -- who(1): show who is logged in.
; Usage: who [-Hq] [FILE]
;   -H  print a line of headings first
;   -q  print only the names, and how many there are
;
; FILE is used instead of /run/utmp. Times are in UTC, whatever TZ says.

    %include "include/sysdefs.inc"

    %define PROG "who"

    %include "include/util.inc"
    %include "include/slurp.inc"
    %include "include/utmp.inc"

section .bss
    opt_H       resb 1
    opt_q       resb 1

section .rodata
    optstring   db "Hq", 0
    headings    db "NAME     LINE         TIME             COMMENT", 10, 0
    m_users     db "# users=", 0

section .text
global _start

; rbx = record, r12 = records left, r13 = number of users
_start:
    args_init
.options:
    mov     rdi, optstring
    call    getopt
    test    al, al
    jz      .parsed
    mov     rcx, opt_H
    cmp     al, 'H'
    je      .flag
    mov     rcx, opt_q
    cmp     al, 'q'
    jne     .usage
.flag:
    mov     byte [rcx], 1
    jmp     .options
.parsed:
    call    next_arg
    mov     rbx, rax
    call    next_arg
    test    rax, rax
    jnz     .usage
    mov     rdi, rbx
    call    utmp_load
    jc      .failed
    mov     r12, rax
    mov     rbx, [slurp_ptr]
    xor     r13d, r13d
    cmp     byte [opt_q], 0
    jne     .next
    cmp     byte [opt_H], 0
    je      .next
    mov     rsi, headings
    call    out_str
.next:
    dec     r12
    js      .done
    mov     r14, rbx
    add     rbx, UTMP_SIZE
    cmp     word [r14 + UT_TYPE_OFF], USER_PROCESS
    jne     .next
    cmp     byte [r14 + UT_USER_OFF], 0
    je      .next
    inc     r13
    lea     rsi, [r14 + UT_USER_OFF]
    mov     edx, UT_NAMESIZE
    cmp     byte [opt_q], 0
    jne     .quick
    mov     r8d, 8
    call    out_field
    mov     al, ' '
    call    out_byte
    lea     rsi, [r14 + UT_LINE_OFF]
    mov     edx, UT_LINESIZE
    mov     r8d, 12
    call    out_field
    mov     al, ' '
    call    out_byte
    mov     eax, [r14 + UT_TV_OFF]
    call    out_time
    cmp     byte [r14 + UT_HOST_OFF], 0
    je      .end
    mov     rsi, .open
    call    out_str
    lea     rsi, [r14 + UT_HOST_OFF]
    mov     edx, UT_HOSTSIZE
    xor     r8d, r8d
    call    out_field
    mov     al, ')'
    call    out_byte
.end:
    mov     al, 10
    call    out_byte
    jmp     .next
.quick:
    cmp     r13, 1
    je      .name
    push    rsi
    mov     al, ' '
    call    out_byte
    pop     rsi
.name:
    mov     edx, UT_NAMESIZE
    xor     r8d, r8d
    call    out_field
    jmp     .next
.done:
    cmp     byte [opt_q], 0
    je      .finish
    mov     al, 10
    call    out_byte
    mov     rsi, m_users
    call    out_str
    mov     rax, r13
    call    out_uint
    mov     al, 10
    call    out_byte
.finish:
    finish  0
.failed:
    finish  1
.usage:
    usage   1, "who [-Hq] [FILE]"
.open:
    db " (", 0
