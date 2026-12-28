; src/factor.asm -- factor(1): print the prime factors of numbers.
; Usage: factor [NUMBER...]      (reads numbers from stdin when none are given)
;
; Numbers go up to 2^64-1. Small factors are found by division; what remains
; is split with Pollard's rho method, and Miller-Rabin with the first twelve
; primes as bases, which has no exceptions below 2^64, tells when to stop.

    %include "include/sysdefs.inc"

    %define PROG "factor"

    %include "include/util.inc"
    %include "include/lines.inc"

    %define SMALL_LIMIT 1000

section .bss
    reader      resb LR_SIZE
    factors     resq 64
    factor_count resq 1
    status      resb 1

section .rodata
    prefix      db "factor: '", 0
    m_invalid   db "' is not a valid number", 10, 0
    m_large     db "' is too large", 10, 0
    dash        db "-", 0
    no_options  db 0
    bases       db 2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37
    bases_len   equ $ - bases

section .text
global _start

_start:
    args_init
    mov     rdi, no_options
    call    getopt
    test    al, al
    jnz     .usage
    call    next_arg
    test    rax, rax
    jz      .stdin
.operand:
    mov     rsi, rax
    xor     edx, edx
.length:
    cmp     byte [rsi + rdx], 0
    je      .word
    inc     rdx
    jmp     .length
.word:
    call    factor_word
    call    next_arg
    test    rax, rax
    jnz     .operand
    jmp     .done

.stdin:
    mov     rdi, reader
    call    lr_next
    jc      .eof
    mov     r12, rsi
    lea     r13, [rsi + rdx]
.blank:
    cmp     r12, r13
    jae     .line_done
    movzx   eax, byte [r12]
    call    is_blank
    jne     .start
    inc     r12
    jmp     .blank
.start:
    mov     rsi, r12
.char:
    inc     r12
    cmp     r12, r13
    jae     .end
    movzx   eax, byte [r12]
    call    is_blank
    jne     .char
.end:
    mov     rdx, r12
    sub     rdx, rsi
    call    factor_word
    jmp     .blank
.line_done:
    call    out_flush                   ;someone may be waiting for it
    jmp     .stdin
.eof:
    mov     rax, [reader + LR_ERR]
    test    rax, rax
    jns     .done
    mov     rdi, dash
    call    warn_errno
    mov     byte [status], 1
.done:
    movzx   edi, byte [status]
    jmp     finish_rdi
.usage:
    usage   1, "factor [NUMBER...]"

is_blank:
    cmp     al, ' '
    je      .out
    cmp     al, 9
    je      .out
    cmp     al, 13
.out:
    ret

; factor_word: print the factors of the number in the rdx bytes at rsi
factor_word:
    push    rbx
    push    r12
    push    r13
    mov     r12, rsi
    mov     r13, rdx
    lea     r8, [rsi + rdx]
    cmp     rsi, r8
    jae     .invalid
    cmp     byte [rsi], '+'
    jne     .digits
    inc     rsi
    cmp     rsi, r8
    jae     .invalid
.digits:
    xor     eax, eax
    xor     r9d, r9d                    ;too large
    mov     r10d, 10
.digit:
    movzx   ecx, byte [rsi]
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .invalid
    mul     r10
    adc     r9d, 0
    add     rax, rcx
    adc     r9d, 0
    inc     rsi
    cmp     rsi, r8
    jb      .digit
    test    r9d, r9d
    jnz     .large
    mov     rbx, rax
    call    out_uint
    mov     al, ':'
    call    out_byte
    mov     qword [factor_count], 0
    cmp     rbx, 2
    jb      .newline
    mov     ecx, 2
.divide:
    mov     rax, rbx
    xor     edx, edx
    div     rcx
    test    rdx, rdx
    jnz     .no
    mov     rbx, rax
    mov     rdi, rcx
    call    add_factor
    jmp     .divide
.no:
    cmp     rax, rcx                    ;past the square root: rbx is prime
    jb      .rest
    inc     ecx
    or      ecx, 1
    cmp     ecx, SMALL_LIMIT
    jb      .divide
    mov     rdi, rbx
    call    split
    jmp     .print
.rest:
    cmp     rbx, 1
    je      .print
    mov     rdi, rbx
    call    add_factor
.print:
    xor     ebx, ebx
.factor:
    mov     al, ' '
    call    out_byte
    mov     rax, [factors + rbx*8]
    call    out_uint
    inc     rbx
    cmp     rbx, [factor_count]
    jb      .factor
.newline:
    mov     al, 10
    call    out_byte
    jmp     .out
.invalid:
    mov     rbx, m_invalid
    jmp     .complain
.large:
    mov     rbx, m_large
.complain:
    mov     byte [status], 1
    call    out_flush
    mov     rsi, prefix
    call    err_str
    mov     eax, SYS_WRITE
    mov     edi, STDERR_FILENO
    mov     rsi, r12
    mov     rdx, r13
    syscall
    mov     rsi, rbx
    call    err_str
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret

; add_factor: insert the prime rdi, keeping [factors] in order. Preserves rcx.
add_factor:
    mov     rdx, [factor_count]
    inc     qword [factor_count]
.shift:
    test    rdx, rdx
    jz      .store
    mov     rax, [factors + rdx*8 - 8]
    cmp     rax, rdi
    jbe     .store
    mov     [factors + rdx*8], rax
    dec     rdx
    jmp     .shift
.store:
    mov     [factors + rdx*8], rdi
    ret

; split: add the prime factors of rdi, which is odd and has none below
; SMALL_LIMIT
split:
    cmp     rdi, 1
    je      .out
    push    rbx
    push    r12
    push    r13
    push    r14
    mov     rbx, rdi                    ;modulus
    call    is_prime
    jc      .prime
    xor     r12d, r12d                  ;c in x -> x*x + c
.start:
    inc     r12
    mov     r13d, 2                     ;the slow walk...
    mov     r14d, 2                     ;...and the fast one
.walk:
    mov     rax, r13
    call    .step
    mov     r13, rax
    mov     rax, r14
    call    .step
    call    .step
    mov     r14, rax
    mov     rax, r13
    sub     rax, r14
    je      .start                      ;met without a factor: another c
    jnb     .gcd
    neg     rax
.gcd:
    mov     rcx, rbx
.euclid:
    xor     edx, edx
    div     rcx
    mov     rax, rcx
    mov     rcx, rdx
    test    rdx, rdx
    jnz     .euclid
    cmp     rax, 1
    je      .walk
    mov     r12, rax
    mov     rdi, rax
    call    split
    mov     rax, rbx
    xor     edx, edx
    div     r12
    mov     rdi, rax
    call    split
    jmp     .restore
.prime:
    mov     rdi, rbx
    call    add_factor
.restore:
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
.out:
    ret
.step:
    mul     rax
    div     rbx
    mov     rax, rdx
    add     rax, r12
    jc      .reduce
    cmp     rax, rbx
    jb      .stepped
.reduce:
    sub     rax, rbx
.stepped:
    ret

; is_prime: rdi odd and above the bases -> CF set when it is prime
is_prime:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    mov     rbx, rdi
    lea     r12, [rdi - 1]              ;= r13 * 2^r14
    bsf     rcx, r12
    mov     r14, rcx
    mov     r13, r12
    shr     r13, cl
    xor     r15d, r15d
.base:
    movzx   ecx, byte [bases + r15]
    mov     eax, 1                      ;base^r13 mod rbx
    mov     r8, r13
.power:
    shr     r8, 1
    jnc     .square
    mul     rcx
    div     rbx
    mov     rax, rdx
.square:
    test    r8, r8
    jz      .powered
    push    rax
    mov     rax, rcx
    mul     rcx
    div     rbx
    mov     rcx, rdx
    pop     rax
    jmp     .power
.powered:
    cmp     rax, 1
    je      .next
    mov     r9, r14
.witness:
    cmp     rax, r12
    je      .next
    dec     r9
    jz      .composite
    mul     rax
    div     rbx
    mov     rax, rdx
    jmp     .witness
.next:
    inc     r15
    cmp     r15, bases_len
    jb      .base
    stc
    jmp     .out
.composite:
    clc
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret
