; include/numformat.inc -- numbers and texts in the way of printf(3).
;
;   signed_field     rax = number, for %d
;   unsigned_field   rax = number, for %o, %u, %x and %X
;   floating_field   rdi = text of a number, for %e, %f, %g and in upper case;
;                    CF set on entry when it is empty, which counts as 0
;   text_field       [text], [text_len]: for %s and %c
;
; Before a call, set [conversion], [width], [prec], or PREC_NONE, and the flags
; f_left, f_plus, f_space, f_alt and f_zero; clear_field sets them to none.
; Numbers are decimal, and are rounded without an error, half to even.
;
; The program has these: put_out puts out al; integer, bad_number, partly and
; too_large are for the argument rdi, which is no plain decimal number in the
; first case, and get a message in the others. They preserve rax.
;
; Clobbers all but rbx, rbp and r12-r15.

    %ifndef BALOO_NUMFORMAT_INC
    %define BALOO_NUMFORMAT_INC

    %define DIGITS 8192
    %define MAXEXP 4932                 ;of a long double
    %define PREC_NONE -1

section .bss
    counting    resb 1                  ;put only counts
    stop        resb 1                  ;nothing more, not even padding
    f_left      resb 1
    f_plus      resb 1
    f_space     resb 1
    f_alt       resb 1
    f_zero      resb 1
    negative    resb 1
    conversion  resb 1
    count       resq 1
    width       resq 1
    prec        resq 1
    text        resq 1                  ;for put_text and put_escapes
    text_len    resq 1
    prefix      resb 4
    numbuf      resb 32
    num_start   resq 1
; a decimal number 0.DDD * 10^point, with ndigits digits
    digits      resb DIGITS + 1
    ndigits     resq 1
    point       resq 1
    sticky      resb 1                  ;more digits followed

section .rodata
    lower       db "0123456789abcdef"
    upper       db "0123456789ABCDEF"
    s_inf       db "infinity", 0
    s_nan       db "nan", 0

section .text

clear_field:
    mov     dword [f_left], 0           ;the four flags
    mov     byte [f_zero], 0
    mov     dword [prefix], 0
    mov     qword [width], 0
    mov     qword [prec], PREC_NONE
    ret

; nf_put: put out al, or only count it
nf_put:
    cmp     byte [counting], 0
    je      put_out
    inc     qword [count]
    ret

signed_field:
    test    rax, rax
    jns     .positive
    neg     rax
    mov     byte [prefix], '-'
    jmp     integer_field.decimal
.positive:
    call    plus_sign
    jmp     integer_field.decimal

unsigned_field:
integer_field:
    mov     cl, [conversion]
    mov     esi, 8
    cmp     cl, 'o'
    je      .octal
    cmp     cl, 'u'
    je      .decimal
    mov     esi, 16
    cmp     byte [f_alt], 0
    je      .base
    test    rax, rax
    jz      .base
    mov     byte [prefix], '0'
    mov     [prefix + 1], cl
.octal:
.base:
    mov     r8, lower
    cmp     cl, 'X'
    jne     .format
    mov     r8, upper
    jmp     .format
.decimal:
    mov     esi, 10
    mov     r8, lower
.format:
    mov     rdi, numbuf + 32
    cmp     qword [prec], PREC_NONE
    je      .next
    mov     byte [f_zero], 0
    test    rax, rax                    ;%.0d prints nothing for 0
    jnz     .next
    cmp     qword [prec], 0
    je      .formatted
.next:
    xor     edx, edx
    div     rsi
    mov     dl, [r8 + rdx]
    dec     rdi
    mov     [rdi], dl
    test    rax, rax
    jnz     .next
.formatted:
    mov     [num_start], rdi
    cmp     byte [conversion], 'o'
    jne     .print
    cmp     byte [f_alt], 0
    je      .print
    mov     rax, numbuf + 32            ;%#o starts with a 0
    sub     rax, rdi
    jz      .zero
    cmp     byte [rdi], '0'
    je      .print
.zero:
    cmp     rax, [prec]
    jl      .print
    inc     rax
    mov     [prec], rax
.print:
    mov     rdi, put_integer
    jmp     field

; plus_sign: the prefix for a number that is not negative
plus_sign:
    cmp     byte [f_space], 0
    je      .plus
    mov     byte [prefix], ' '
.plus:
    cmp     byte [f_plus], 0
    je      .out
    mov     byte [prefix], '+'
.out:
    ret

text_field:
    mov     byte [f_zero], 0
    mov     rdi, put_text

; field: print [prefix] and what the function rdi puts, padded to [width]
field:
    push    r15
    push    rbp
    mov     r15, rdi
    mov     qword [count], 0
    mov     byte [counting], 1
    call    r15
    mov     byte [counting], 0
    mov     rbp, [width]
    sub     rbp, [count]
    cmp     byte [prefix], 1
    cmc
    sbb     rbp, 0
    cmp     byte [prefix + 1], 1
    cmc
    sbb     rbp, 0
    cmp     byte [stop], 0
    jne     .prefix
    cmp     byte [f_left], 0
    jne     .prefix
    cmp     byte [f_zero], 0
    jne     .prefix
    mov     al, ' '
    call    .pad
.prefix:
    push    rbx
    mov     rbx, prefix
.sign:
    mov     al, [rbx]
    test    al, al
    jz      .signed
    call    put_out
    inc     rbx
    jmp     .sign
.signed:
    pop     rbx
    cmp     byte [f_left], 0
    jne     .body
    cmp     byte [f_zero], 0
    je      .body
    mov     al, '0'
    call    .pad
.body:
    call    r15
    cmp     byte [stop], 0
    jne     .out
    mov     al, ' '
    call    .pad
.out:
    pop     rbp
    pop     r15
    ret
.pad:                                   ;rbp times al, once
    test    rbp, rbp
    jle     .padded
    push    rax
    call    put_out
    pop     rax
    dec     rbp
    jmp     .pad
.padded:
    ret

put_text:
    push    rbx
    xor     ebx, ebx
.next:
    cmp     rbx, [text_len]
    jae     .out
    mov     rax, [text]
    mov     al, [rax + rbx]
    call    nf_put
    inc     rbx
    jmp     .next
.out:
    pop     rbx
    ret

put_integer:
    push    rbx
    push    rbp
    mov     rbx, [num_start]
    lea     rbp, [rbx - 32]
    sub     rbp, numbuf
    add     rbp, [prec]
.zero:
    test    rbp, rbp
    jle     .digit
    mov     al, '0'
    call    nf_put
    dec     rbp
    jmp     .zero
.digit:
    cmp     rbx, numbuf + 32
    jae     .out
    mov     al, [rbx]
    call    nf_put
    inc     rbx
    jmp     .digit
.out:
    pop     rbp
    pop     rbx
    ret

floating_field:
    call    decimal                     ;CF set: rsi = text to print instead
    pushf
    push    rsi
    cmp     byte [negative], 0
    je      .positive
    mov     byte [prefix], '-'
    jmp     .prefixed
.positive:
    call    plus_sign
.prefixed:
    pop     rsi
    popf
    jnc     .number
    mov     byte [f_zero], 0
    mov     [text], rsi
    mov     qword [text_len], 3
    mov     rdi, put_word
    jmp     field
.number:
    cmp     qword [prec], PREC_NONE
    jne     .kind
    mov     qword [prec], 6
.kind:
    mov     al, [conversion]
    or      al, 32
    cmp     al, 'e'
    je      .exponent
    cmp     al, 'g'
    je      .general
    mov     rdi, [point]
    add     rdi, [prec]
    call    round
.plain:
    mov     rdi, put_plain
    jmp     field
.exponent:
    mov     rdi, [prec]
    inc     rdi
    call    round
.scientific:
    mov     rdi, put_scientific
    jmp     field
.general:
    mov     rdi, [prec]
    test    rdi, rdi
    jnz     .significant
    inc     rdi
    mov     [prec], rdi
.significant:
    call    round
    mov     r8, [point]
    dec     r8                          ;the exponent
    mov     rcx, [prec]                 ;digits to show
    cmp     byte [f_alt], 0
    jne     .choose
    mov     rcx, [ndigits]
.trim:
    test    rcx, rcx
    jz      .choose
    cmp     byte [digits + rcx - 1], '0'
    jne     .choose
    dec     rcx
    jmp     .trim
.choose:
    cmp     r8, -4
    jl      .small
    cmp     r8, [prec]
    jge     .small
    sub     rcx, [point]
    xor     eax, eax
    cmp     rcx, 0
    cmovl   rcx, rax
    mov     [prec], rcx
    jmp     .plain
.small:
    dec     rcx
    xor     eax, eax
    cmp     rcx, 0
    cmovl   rcx, rax
    mov     [prec], rcx
    jmp     .scientific

; put_word: the three letters [text], in upper case for upper case conversions
put_word:
    push    rbx
    xor     ebx, ebx
.next:
    mov     rax, [text]
    mov     al, [rax + rbx]
    test    byte [conversion], 32
    jnz     .nf_put
    sub     al, 32
.nf_put:
    call    nf_put
    inc     ebx
    cmp     ebx, 3
    jb      .next
    pop     rbx
    ret

; put_digit: digit number rbx, which can be outside of those there are
put_digit:
    mov     al, '0'
    cmp     rbx, [ndigits]              ;unsigned, so also below 0
    jae     nf_put
    mov     al, [digits + rbx]
    jmp     nf_put

put_plain:
    push    rbx
    push    rbp
    xor     ebx, ebx
    cmp     qword [point], 0
    jg      .whole
    mov     al, '0'
    call    nf_put
    jmp     .fraction
.whole:
    call    put_digit
    inc     rbx
    cmp     rbx, [point]
    jl      .whole
.fraction:
    mov     rbx, [point]
    call    put_fraction
    pop     rbp
    pop     rbx
    ret

; put_fraction: a point and [prec] digits from number rbx on
put_fraction:
    mov     rbp, [prec]
    test    rbp, rbp
    jnz     .point
    cmp     byte [f_alt], 0
    je      .out
.point:
    mov     al, '.'
    call    nf_put
.digit:
    test    rbp, rbp
    jz      .out
    call    put_digit
    inc     rbx
    dec     rbp
    jmp     .digit
.out:
    ret

put_scientific:
    push    rbx
    push    rbp
    xor     ebx, ebx
    call    put_digit
    inc     ebx
    call    put_fraction
    mov     al, [conversion]            ;e or g -> e
    and     al, 32
    or      al, 'E'
    call    nf_put
    mov     rbx, [point]
    dec     rbx
    mov     al, '+'
    jns     .sign
    neg     rbx
    mov     al, '-'
.sign:
    call    nf_put
    cmp     rbx, 10
    jae     .exponent
    mov     al, '0'
    call    nf_put
.exponent:
    mov     rax, rbx
    call    fmt_uint
    mov     rbx, rsi
    mov     rbp, rdx
.digit:
    mov     al, [rbx]
    call    nf_put
    inc     rbx
    dec     rbp
    jnz     .digit
    pop     rbp
    pop     rbx
    ret

; round: keep rdi digits of the number
round:
    mov     rcx, [ndigits]
    cmp     rdi, rcx
    jge     .out
    test    rdi, rdi
    js      .nothing
    mov     [ndigits], rdi
    mov     al, [digits + rdi]
    cmp     al, '5'
    jb      .out
    ja      .up
    cmp     byte [sticky], 0            ;half or more?
    jne     .up
    lea     rsi, [rdi + 1]
.rest:
    cmp     rsi, rcx
    jae     .half
    cmp     byte [digits + rsi], '0'
    jne     .up
    inc     rsi
    jmp     .rest
.half:
    test    rdi, rdi
    jz      .out                        ;0 is even
    test    byte [digits + rdi - 1], 1
    jz      .out
.up:
    test    rdi, rdi
    jz      .carry
    dec     rdi
    inc     byte [digits + rdi]
    cmp     byte [digits + rdi], '9'
    jbe     .out
    mov     byte [digits + rdi], '0'
    jmp     .up
.carry:                                 ;all nines: 1 and as many zeros
    mov     byte [digits], '1'
    inc     qword [point]
    mov     rcx, [ndigits]
    inc     qword [ndigits]
    test    rcx, rcx
    jz      .out
    mov     byte [digits + rcx], '0'
.out:
    ret
.nothing:
    mov     qword [ndigits], 0
    ret

; decimal: read the argument rdi into [digits] and so on. CF set when it is
; infinite or not a number, and then rsi = "inf" or "nan". CF on entry: the
; argument is empty.
decimal:
    mov     qword [ndigits], 0
    mov     qword [point], 1
    mov     byte [sticky], 0
    mov     byte [negative], 0
    jnc     .given
    clc
    ret
.given:
    mov     r9, rdi
    mov     al, [rdi]
    cmp     al, "'"
    je      .integer
    cmp     al, '"'
    je      .integer
    call    skip_blanks
    mov     al, [rdi]
    cmp     al, '-'
    sete    [negative]
    je      .sign
    cmp     al, '+'
    jne     .start
.sign:
    inc     rdi
.start:
    mov     rsi, s_nan
    mov     ecx, 3
    call    .word
    je      .special
    mov     rsi, s_inf
    mov     ecx, 8
    call    .word
    je      .special
    mov     ecx, 3
    call    .word
    je      .special
    cmp     byte [rdi], '0'
    jne     .decimal
    mov     al, [rdi + 1]
    or      al, 32
    cmp     al, 'x'
    je      .integer
.decimal:
    xor     r8d, r8d                    ;digits read
    xor     r10d, r10d                  ;digits before the point
    xor     r11d, r11d                  ;1 after the point
    xor     ecx, ecx                    ;digits stored
.digit:
    mov     al, [rdi]
    cmp     al, '.'
    je      .point
    sub     al, '0'
    cmp     al, 9
    ja      .digits
    inc     rdi
    inc     r8
    test    ecx, ecx
    jnz     .store
    test    al, al                      ;leading zeros do not count
    jnz     .store
    sub     r10, r11
    jmp     .digit
.store:
    test    r11d, r11d
    jnz     .room
    inc     r10
.room:
    cmp     ecx, DIGITS
    jb      .keep
    or      [sticky], al
    jmp     .digit
.keep:
    add     al, '0'
    mov     [digits + rcx], al
    inc     ecx
    jmp     .digit
.point:
    test    r11d, r11d
    jnz     .digits
    inc     r11d
    inc     rdi
    jmp     .digit
.digits:
    test    r8, r8
    jz      .bad
    mov     al, [rdi]
    or      al, 32
    cmp     al, 'e'
    jne     .value
    lea     rsi, [rdi + 1]
    xor     edx, edx
    mov     al, [rsi]
    cmp     al, '-'
    sete    dl
    je      .expsign
    cmp     al, '+'
    jne     .exponent
.expsign:
    inc     rsi
.exponent:
    movzx   eax, byte [rsi]
    sub     eax, '0'
    cmp     eax, 9
    ja      .value
    xor     r8d, r8d
.expdigit:
    lea     r8, [r8 + r8*4]
    lea     r8, [rax + r8*2]
    cmp     r8, 1000000                 ;beyond anything
    jbe     .expnext
    mov     r8d, 1000000
.expnext:
    inc     rsi
    movzx   eax, byte [rsi]
    sub     eax, '0'
    cmp     eax, 9
    jbe     .expdigit
    mov     rdi, rsi
    test    edx, edx
    jz      .expadd
    neg     r8
.expadd:
    add     r10, r8
.value:
    mov     [ndigits], rcx
    test    ecx, ecx
    jz      .checked                    ;0
    mov     [point], r10
    cmp     r10, MAXEXP + 1
    jle     .checked
    mov     rdi, r9
    call    too_large
    mov     rsi, s_inf
    stc
    ret
.checked:
    cmp     byte [rdi], 0
    je      .ok
    mov     rdi, r9
    call    partly
.ok:
    clc
    ret
.bad:
    mov     rdi, r9
    call    bad_number
    clc
    ret
.special:
    add     rdi, rcx
    cmp     byte [rdi], 0
    je      .known
    push    rsi
    mov     rdi, r9
    call    partly
    pop     rsi
.known:
    stc
    ret
.word:                                  ;ZF set when rdi starts with the ecx
    xor     edx, edx                    ;letters at rsi
.letter:
    mov     al, [rdi + rdx]
    or      al, 32
    cmp     al, [rsi + rdx]
    jne     .compared
    inc     edx
    cmp     edx, ecx
    jb      .letter
.compared:
    ret
.integer:                               ;as an integer
    mov     rdi, r9
    clc
    call    integer
    test    rax, rax
    jns     .unsigned
    cmp     byte [negative], 0
    je      .unsigned
    neg     rax
.unsigned:
    test    rax, rax
    jz      .ok
    call    fmt_uint
    mov     [ndigits], rdx
    mov     [point], rdx
    mov     rdi, digits
    mov     rcx, rdx
    rep     movsb
    clc
    ret

; digit: ecx = character -> its value as a digit, 255 for none
digit:
    sub     ecx, '0'
    cmp     ecx, 9
    jbe     .out
    or      ecx, 32
    sub     ecx, 'a' - '0' - 10
    cmp     ecx, 10
    jb      .none
    cmp     ecx, 35
    jbe     .out
.none:
    mov     ecx, 255
.out:
    ret

skip_blanks:
    mov     al, [rdi]
    cmp     al, ' '
    je      .blank
    sub     al, 9
    cmp     al, 4
    ja      .out
.blank:
    inc     rdi
    jmp     skip_blanks
.out:
    ret

    %endif
