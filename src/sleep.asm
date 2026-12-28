; src/sleep.asm -- sleep(1): pause for the sum of the given times.
; Usage: sleep NUMBER[smhd]...
; NUMBER may have a fraction; the suffix is seconds, minutes, hours or days.

    %include "include/sysdefs.inc"

    %define PROG "sleep"

    %include "include/util.inc"

    %define SYS_NANOSLEEP 35
    %define NSEC 1000000000

section .bss
    timespec    resq 2

section .rodata
    badtime     db "invalid time interval: ", 0

section .text
global _start

_start:
    args_init
    call    next_arg
    test    rax, rax
    jz      .usage
.operand:
    mov     r12, rax
    call    parse_time
    jc      .bad
    add     [timespec], rax
    js      .forever
    add     rdx, [timespec + 8]
    cmp     rdx, NSEC
    jb      .nocarry
    sub     rdx, NSEC
    inc     qword [timespec]
.nocarry:
    mov     [timespec + 8], rdx
.next:
    call    next_arg
    test    rax, rax
    jnz     .operand
.sleep:
    mov     eax, SYS_NANOSLEEP
    mov     rdi, timespec
    mov     rsi, timespec               ;resume where a signal cut it short
    syscall
    cmp     rax, -EINTR
    je      .sleep
    finish  0
.forever:
    mov     rax, 0x7fffffffffffffff
    mov     [timespec], rax
    jmp     .next
.bad:
    mov     rsi, util_prog
    call    err_str
    mov     rsi, util_colon
    call    err_str
    mov     rsi, badtime
    call    err_str
    mov     rsi, r12
    call    err_str
    mov     rsi, util_nl
    call    err_str
    finish  1
.usage:
    usage   1, "sleep NUMBER[smhd]..."

; parse_time: rax = string -> rax = seconds, rdx = nanoseconds; CF when bad
parse_time:
    mov     rsi, rax
    xor     eax, eax                    ;whole part
    xor     r8d, r8d                    ;fraction in nanoseconds
    xor     r9d, r9d                    ;digits seen
    mov     r10d, 10
.whole:
    movzx   ecx, byte [rsi]
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .point
    inc     rsi
    inc     r9d
    mul     r10
    jc      .huge
    add     rax, rcx
    jns     .whole
.huge:
    mov     rax, 0x7fffffffffffffff
    jmp     .whole
.point:
    cmp     byte [rsi], '.'
    jne     .suffix
    inc     rsi
    mov     r11d, NSEC / 10             ;weight of the next digit
.fraction:
    movzx   ecx, byte [rsi]
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .suffix
    inc     rsi
    inc     r9d
    imul    rcx, r11
    add     r8, rcx
    push    rax
    mov     eax, r11d
    xor     edx, edx
    div     r10d
    mov     r11d, eax
    pop     rax
    jmp     .fraction
.suffix:
    test    r9d, r9d
    jz      .bad
    mov     r10d, 1
    mov     cl, [rsi]
    test    cl, cl
    jz      .scale
    cmp     byte [rsi + 1], 0
    jne     .bad
    cmp     cl, 's'
    je      .scale
    mov     r10d, 60
    cmp     cl, 'm'
    je      .scale
    mov     r10d, 3600
    cmp     cl, 'h'
    je      .scale
    mov     r10d, 86400
    cmp     cl, 'd'
    jne     .bad
.scale:
    mul     r10
    jo      .most
    test    rax, rax
    jns     .scaled
.most:
    mov     rax, 0x7fffffffffffffff
.scaled:
    mov     rcx, rax
    mov     rax, r8
    mul     r10
    mov     r8d, NSEC
    div     r8
    add     rax, rcx                    ;rdx = nanoseconds left over
    jns     .ok
    mov     rax, 0x7fffffffffffffff
.ok:
    clc
    ret
.bad:
    stc
    ret
