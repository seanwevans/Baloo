; include/floattext.inc -- the shortest text for a floating point number.
;
;   float_text  rdi = the number, ecx = its size: 4, 8, or 16 for the format of
;               the x87 with 80 bits
;               -> rsi, rdx = text, valid until the next call
;
; It is what %g of printf gives with as few digits as possible, but at least
; 6, 15 or 18 (1 below the smallest normal number), so that reading it gives
; the same number again. All arithmetic here is exact: a number is m * 2^e, and
; is compared as a decimal integer with the points halfway to its neighbors.

    %ifndef BALOO_FLOATTEXT_INC
    %define BALOO_FLOATTEXT_INC

    %define FT_LIMBS 700                ;of 18 digits: 11500 are enough
    %define FT_BASE 1000000000000000000
    %define FT_5_27 7450580596923828125
    %define FT_DIGITS (FT_LIMBS * 18 + 1)

section .bss
    alignb 8
    ft_power    resq FT_LIMBS           ;2^k or 5^k, the last limb first
    ft_power_n  resq 1
    ft_power_of resq 1                  ;the exponent it is for
    ft_number   resq FT_LIMBS
    ft_other    resq FT_LIMBS
    ft_n        resq 1                  ;limbs in use
    ft_m        resq 1
    ft_e        resq 1
    ft_first    resq 1                  ;place of the first digit
    ft_length   resq 1                  ;digits in all
    ft_exact    resb FT_DIGITS          ;four times the number, and the points
    ft_low      resb FT_DIGITS          ;below and above it
    ft_high     resb FT_DIGITS
    ft_try      resb 64                 ;digits, with one more before them
    ft_text     resb 64
    ft_sign     resb 1
    ft_close    resb 1                  ;the lower neighbor is half as far away
    ft_known    resb 1                  ;ft_power is valid

section .text

float_text:
    push    rbx
    push    rbp
    push    r12
    push    r13
    push    r14
    push    r15
    mov     byte [ft_close], 0
    cmp     ecx, 8
    je      .double
    ja      .extended

    mov     eax, [rdi]                  ;rdx = exponent, rax = fraction
    mov     edx, eax
    shr     edx, 31
    mov     [ft_sign], dl
    mov     edx, eax
    shr     edx, 23
    and     edx, 0xFF
    and     eax, 0x7FFFFF
    mov     r12d, 6                     ;digits
    mov     r8d, 0xFF
    mov     r9d, 1 << 23
    mov     r10d, 150
    jmp     .split
.double:
    mov     rax, [rdi]
    mov     rdx, rax
    shr     rdx, 63
    mov     [ft_sign], dl
    mov     rdx, rax
    shr     rdx, 52
    and     edx, 0x7FF
    shl     rax, 12
    shr     rax, 12
    mov     r12d, 15
    mov     r8d, 0x7FF
    mov     r9, 1 << 52
    mov     r10d, 1075
.split:
    cmp     edx, r8d
    jne     .finite
    test    rax, rax
    jz      .infinite
    jmp     .nan
.finite:
    test    edx, edx
    jnz     .normal
    inc     edx
    mov     r12d, 1
    jmp     .decoded
.normal:
    or      rax, r9
.top:                                   ;r9 = the smallest for this exponent
    cmp     rax, r9
    jne     .decoded
    cmp     edx, 1
    seta    [ft_close]
.decoded:
    test    rax, rax
    jz      .zero
    mov     [ft_m], rax
    sub     edx, r10d
    movsxd  rdx, edx
    mov     [ft_e], rdx
    call    ft_scale
    jmp     .shortest

.extended:
    mov     rax, [rdi]
    movzx   edx, word [rdi + 8]
    mov     ecx, edx
    shr     ecx, 15
    mov     [ft_sign], cl
    and     edx, 0x7FFF
    mov     r12d, 18
    mov     r9, 1 << 63
    mov     r10d, 16446
    cmp     edx, 0x7FFF
    jne     .extended_finite
    cmp     rax, r9
    je      .infinite
    jmp     .nan
.extended_finite:
    test    rax, rax
    js      .extended_normal
    test    edx, edx
    jnz     .nan                        ;not a number that an x87 can use
    inc     edx
    mov     r12d, 1
    jmp     .decoded
.extended_normal:
    test    edx, edx
    jnz     .top
    inc     edx
    jmp     .top

.infinite:
    mov     eax, "inf"
    jmp     .special
.nan:
    mov     eax, "nan"
    jmp     .special
.zero:
    mov     eax, "0"
.special:
    mov     rdi, ft_text
    call    .put_sign
    mov     [rdi], eax
    mov     edx, 1
    cmp     eax, "0"
    je      .special_length
    mov     edx, 3
.special_length:
    add     rdi, rdx
    jmp     .done
.put_sign:
    cmp     byte [ft_sign], 0
    je      .positive
    mov     byte [rdi], '-'
    inc     rdi
.positive:
    ret

; r12 = digits to try; r13 = place of the first in ft_exact
.shortest:
    mov     r13, [ft_first]
.try:
    call    ft_round
    call    ft_fits
    jc      .good
    inc     r12d
    cmp     r12d, 40                    ;never
    jb      .try
.good:
; ft_try + 1 has the digits, unless there is one more at ft_try
    mov     rbx, ft_try + 1
    mov     r14, [ft_length]            ;the power of ten of the first digit
    sub     r14, r13
    dec     r14
    mov     rax, [ft_e]
    sub     rax, 2
    jns     .integer
    add     r14, rax
.integer:
    cmp     byte [ft_try], 0
    je      .no_carry
    dec     rbx
    inc     r14
.no_carry:
    mov     r15d, r12d                  ;without the zeros at the end
.zeros:
    cmp     r15d, 1
    je      .stripped
    cmp     byte [rbx + r15 - 1], 0
    jne     .stripped
    dec     r15d
    jmp     .zeros
.stripped:
    mov     rdi, ft_text
    call    .put_sign
    xor     ecx, ecx                    ;digit
    cmp     r14, -4
    jl      .exponent
    movsxd  rax, r12d
    cmp     r14, rax
    jge     .exponent
    test    r14, r14
    js      .fraction
.whole:                                 ;r14 + 1 digits before the point
    xor     eax, eax
    cmp     ecx, r15d
    jae     .whole_digit
    mov     al, [rbx + rcx]
.whole_digit:
    add     al, '0'
    stosb
    inc     ecx
    movsxd  rax, ecx
    cmp     rax, r14
    jle     .whole
    cmp     ecx, r15d
    jae     .done
    mov     al, '.'
    stosb
    jmp     .rest
.fraction:
    mov     word [rdi], "0."
    add     rdi, 2
.leading:
    inc     r14
    jz      .rest
    mov     al, '0'
    stosb
    jmp     .leading
.rest:
    cmp     ecx, r15d
    jae     .done
    mov     al, [rbx + rcx]
    add     al, '0'
    stosb
    inc     ecx
    jmp     .rest
.exponent:
    mov     al, [rbx]
    add     al, '0'
    stosb
    inc     ecx
    cmp     r15d, 1
    je      .e
    mov     al, '.'
    stosb
.mantissa:
    mov     al, [rbx + rcx]
    add     al, '0'
    stosb
    inc     ecx
    cmp     ecx, r15d
    jb      .mantissa
.e:
    mov     al, 'e'
    stosb
    mov     al, '+'
    test    r14, r14
    jns     .e_sign
    neg     r14
    mov     al, '-'
.e_sign:
    stosb
    mov     eax, r14d
    mov     ecx, 1000
    xor     r8d, r8d                    ;1 after the first digit
.e_digit:
    xor     edx, edx
    div     ecx
    test    eax, eax
    jnz     .e_put
    test    r8d, r8d
    jnz     .e_put
    cmp     ecx, 10                     ;at least two digits
    ja      .e_next
.e_put:
    mov     r8d, 1
    add     al, '0'
    stosb
.e_next:
    mov     r9d, edx
    mov     eax, ecx
    xor     edx, edx
    mov     ecx, 10
    div     ecx
    mov     ecx, eax
    mov     eax, r9d
    test    ecx, ecx
    jnz     .e_digit
.done:
    mov     rsi, ft_text
    mov     rdx, rdi
    sub     rdx, rsi
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbp
    pop     rbx
    ret

; ft_scale: [ft_exact], [ft_low] and [ft_high] = 4 m - 2 (or 1), 4 m and 4 m + 2
; times 2^(e - 2), or that times a power of ten for a fraction, in decimal
ft_scale:
    push    rbx
    push    r12
    mov     r12, [ft_e]
    sub     r12, 2
    cmp     byte [ft_known], 0
    je      .power
    cmp     r12, [ft_power_of]
    je      .powered
.power:
    mov     byte [ft_known], 1
    mov     [ft_power_of], r12
    mov     qword [ft_power], 1
    mov     qword [ft_n], 1
    mov     rdi, ft_power
    mov     rbx, r12
    test    r12, r12
    js      .fives
.twos:
    cmp     rbx, 62
    jb      .last_two
    mov     rcx, 1 << 62
    call    ft_multiply
    sub     rbx, 62
    jmp     .twos
.last_two:
    mov     eax, 1
    mov     ecx, ebx
    shl     rax, cl
    mov     rcx, rax
    jmp     .last
.fives:
    neg     rbx
.five:
    cmp     rbx, 27
    jb      .last_five
    mov     rcx, FT_5_27
    call    ft_multiply
    sub     rbx, 27
    jmp     .five
.last_five:
    mov     ecx, 1
.one_five:
    test    ebx, ebx
    jz      .last
    lea     rcx, [rcx + rcx*4]
    dec     ebx
    jmp     .one_five
.last:
    call    ft_multiply
    mov     rax, [ft_n]
    mov     [ft_power_n], rax
.powered:
    mov     rcx, [ft_power_n]           ;times 4 m
    mov     [ft_n], rcx
    mov     rsi, ft_power
    mov     rdi, ft_number
    rep     movsq
    mov     rdi, ft_number
    mov     rcx, [ft_m]
    call    ft_multiply
    mov     ecx, 4
    call    ft_multiply
    mov     rax, [ft_n]                 ;room for a carry
    mov     qword [ft_number + rax*8], 0
    inc     qword [ft_n]
    mov     rcx, [ft_power_n]           ;zeros above the power
    lea     rdi, [ft_power + rcx*8]
    neg     rcx
    add     rcx, [ft_n]
    xor     eax, eax
    rep     stosq

    mov     rsi, ft_number
    mov     rdi, ft_exact
    call    ft_decimal
    mov     rdi, ft_exact               ;where it begins
.first:
    cmp     byte [rdi], 0
    jne     .began
    inc     rdi
    jmp     .first
.began:
    sub     rdi, ft_exact
    mov     [ft_first], rdi

    mov     r8, FT_BASE                 ;twice the power more
    xor     ecx, ecx
    xor     r9d, r9d                    ;carry
.add:
    mov     rax, [ft_power + rcx*8]
    lea     rax, [r9 + rax*2]
    add     rax, [ft_number + rcx*8]
    xor     r9d, r9d
.add_carry:
    cmp     rax, r8
    jb      .added
    sub     rax, r8
    inc     r9d
    jmp     .add_carry
.added:
    mov     [ft_other + rcx*8], rax
    inc     rcx
    cmp     rcx, [ft_n]
    jb      .add
    mov     rsi, ft_other
    mov     rdi, ft_high
    call    ft_decimal

    mov     r8, FT_BASE                 ;twice, or once, less
    xor     r10d, r10d
    xor     r9d, r9d                    ;borrow
.subtract:
    mov     rdx, [ft_power + r10*8]
    cmp     byte [ft_close], 0
    jne     .once
    add     rdx, rdx
.once:
    add     rdx, r9
    mov     rax, [ft_number + r10*8]
    xor     r9d, r9d
    sub     rax, rdx
.borrow:
    jns     .subtracted
    inc     r9d
    add     rax, r8
    test    rax, rax
    jmp     .borrow
.subtracted:
    mov     [ft_other + r10*8], rax
    inc     r10
    cmp     r10, [ft_n]
    jb      .subtract
    mov     rsi, ft_other
    mov     rdi, ft_low
    call    ft_decimal
    pop     r12
    pop     rbx
    ret

; ft_multiply: the [ft_n] limbs at rdi times rcx
ft_multiply:
    push    rbx
    mov     r8, FT_BASE
    mov     r9, [ft_n]
    xor     ebx, ebx
    xor     r10d, r10d                  ;carry
.next:
    mov     rax, [rdi + rbx*8]
    mul     rcx
    add     rax, r10
    adc     rdx, 0
    div     r8
    mov     [rdi + rbx*8], rdx
    mov     r10, rax
    inc     rbx
    cmp     rbx, r9
    jb      .next
.carry:                                 ;this can be more than one limb
    test    r10, r10
    jz      .out
    mov     rax, r10
    xor     edx, edx
    div     r8
    mov     [rdi + rbx*8], rdx
    mov     r10, rax
    inc     rbx
    jmp     .carry
.out:
    mov     [ft_n], rbx
    pop     rbx
    ret

; ft_decimal: the digits, as numbers, of the [ft_n] limbs at rsi go to rdi,
; after a zero. [ft_length] = how many
ft_decimal:
    push    rbx
    mov     byte [rdi], 0
    inc     rdi
    mov     rbx, [ft_n]
    lea     rax, [rbx + rbx*8]
    lea     rax, [rax*2 + 1]
    mov     [ft_length], rax
    mov     r8d, 10
.limb:
    mov     rax, [rsi + rbx*8 - 8]
    mov     ecx, 18
    test    rax, rax
    jz      .zeros
.digit:
    xor     edx, edx
    div     r8
    mov     [rdi + rcx - 1], dl
    dec     ecx
    jnz     .digit
    add     rdi, 18
    jmp     .next
.zeros:
    rep     stosb
.next:
    dec     rbx
    jnz     .limb
    pop     rbx
    ret

; ft_round: [ft_try + 1] = the r12 digits from place r13 of ft_exact on, with
; the rest rounded, to even when it is just a half. [ft_try] = 0, or 1 and then
; zeros when that makes it longer.
ft_round:
    xor     ecx, ecx
    mov     byte [ft_try], 0
    lea     rsi, [r13 + ft_exact]
    mov     r8, [ft_length]             ;how many there are
    sub     r8, r13
.copy:
    xor     eax, eax
    cmp     rcx, r8
    jae     .store
    mov     al, [rsi + rcx]
.store:
    mov     [ft_try + 1 + rcx], al
    inc     ecx
    cmp     ecx, r12d
    jb      .copy
    cmp     rcx, r8                     ;the first of the rest
    jae     .out
    mov     al, [rsi + rcx]
    cmp     al, 5
    jb      .out
    ja      .up
.half:
    inc     rcx
    cmp     rcx, r8
    jae     .tie
    cmp     byte [rsi + rcx], 0
    je      .half
    jmp     .up
.tie:
    test    byte [ft_try + r12], 1
    jz      .out
.up:
    mov     ecx, r12d
.carry:
    inc     byte [ft_try + rcx]
    cmp     byte [ft_try + rcx], 10
    jb      .out
    mov     byte [ft_try + rcx], 0
    dec     ecx
    jmp     .carry
.out:
    ret

; ft_fits: CF set when [ft_try] is between the points halfway to the neighbors.
; A point itself is read as the number when that is even.
ft_fits:
    mov     r8, [ft_length]
    mov     rsi, ft_high
    call    .compare
    ja      .no
    jb      .low
    test    byte [ft_m], 1
    jnz     .no
.low:
    mov     rsi, ft_low
    call    .compare
    ja      .yes
    jb      .no
    test    byte [ft_m], 1
    jnz     .no
.yes:
    stc
    ret
.no:
    clc
    ret
.compare:                               ;the flags are for try against rsi
    lea     rsi, [rsi + r13 - 1]        ;the place of ft_try
    lea     r9, [r8 + 1]
    sub     r9, r13                     ;how many digits there are from there on
    xor     ecx, ecx
.digit:
    xor     eax, eax
    cmp     rcx, r9
    jae     .digit_got
    mov     al, [rsi + rcx]
.digit_got:
    cmp     [ft_try + rcx], al
    jne     .compared
    inc     ecx
    cmp     ecx, r12d
    jbe     .digit
.rest:                                  ;zeros against what is left
    cmp     rcx, r9
    jae     .equal
    cmp     byte [rsi + rcx], 0
    jne     .less
    inc     rcx
    jmp     .rest
.less:
    xor     eax, eax
    cmp     al, 1
    ret
.equal:
    cmp     eax, eax
.compared:
    ret

    %endif
