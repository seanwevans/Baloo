; src/printf.asm -- printf(1): print arguments as a format says.
; Usage: printf FORMAT [ARGUMENT...]
;   FORMAT is printed again until all arguments are used. In it:
;   \\ \" \a \b \e \f \n \r \t \v \NNN (octal) \xHH, and \c, which ends the
;       output
;   %[-+ #0][WIDTH][.PRECISION]X, where WIDTH and PRECISION can be * to take
;       an argument, and X is one of
;       d i u o x X   integers; also 0x10, 010 and 'A for the code of A
;       f F e E g G   floating point numbers
;       s c b         strings, single characters, and strings with escapes
;   %%  a percent sign
;
; Floating point numbers are rounded in decimal, so that their digits are
; those which were typed. An exact half is rounded to the even digit.

    %include "include/sysdefs.inc"

    %define PROG "printf"

    %include "include/util.inc"

    %define DIGITS 8192
    %define MAXEXP 4932                 ;of a long double
    %define PREC_NONE -1

section .bss
    counting    resb 1                  ;put only counts
    in_b        resb 1                  ;escape is for %b
    stop        resb 1
    status      resb 1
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
    escapes     db "abefnrtv", 92, 34, 0
    codes       db 7, 8, 27, 12, 10, 13, 9, 11, 92, 34
    lower       db "0123456789abcdef"
    upper       db "0123456789ABCDEF"
    s_inf       db "infinity", 0
    s_nan       db "nan", 0
    s_empty     db 0

section .text
global _start

; rbx = position in the format, r12 = next argument, r13 = first argument of
; this pass
_start:
    args_init
    mov     r12, [opt_argv]
    add     r12, 8
    cmp     qword [opt_argc], 2
    jb      .usage
    mov     rax, [r12]
    cmp     word [rax], "--"
    jne     .format
    cmp     byte [rax + 2], 0
    jne     .format
    add     r12, 8
    cmp     qword [r12], 0
    je      .usage
.format:
    mov     r14, [r12]
    add     r12, 8
.pass:
    mov     r13, r12
    mov     rbx, r14
.char:
    mov     al, [rbx]
    inc     rbx
    test    al, al
    jz      .end
    cmp     al, 92
    je      .escape
    cmp     al, '%'
    je      .conversion
.plain:
    call    out_byte
    jmp     .char
.escape:
    call    escape
    cmp     byte [stop], 0
    je      .char
    jmp     done
.conversion:
    mov     al, [rbx]
    cmp     al, '%'
    jne     .convert
    inc     rbx
    jmp     .plain
.convert:
    call    convert
    cmp     byte [stop], 0
    je      .char
    jmp     done
.end:
    cmp     r12, r13                    ;without a conversion, once is enough
    je      done
    cmp     qword [r12], 0
    jne     .pass
    jmp     done
.usage:
    usage   1, "printf FORMAT [ARGUMENT...]"

done:
    movzx   edi, byte [status]
    jmp     finish_rdi

; argument: rdi = the next argument, or "" when there is none. CF set when it is
; empty, which counts as 0 for a number.
argument:
    mov     rdi, [r12]
    test    rdi, rdi
    jz      .none
    add     r12, 8
    cmp     byte [rdi], 1               ;CF set for 0
    ret
.none:
    mov     rdi, s_empty
    stc
    ret

; put: output al, or only count it
put:
    cmp     byte [counting], 0
    je      out_byte
    inc     qword [count]
    ret

; escape: output what the escape sequence at rbx stands for, and move rbx past
; it. Sets [stop] for \c.
escape:
    movzx   eax, byte [rbx]
    test    eax, eax
    jz      .backslash
    inc     rbx
    xor     ecx, ecx
.search:
    mov     dl, [escapes + rcx]
    test    dl, dl
    jz      .other
    cmp     dl, al
    je      .found
    inc     ecx
    jmp     .search
.found:
    mov     al, [codes + rcx]
    jmp     put
.other:
    cmp     al, 'c'
    je      .stop
    cmp     al, 'x'
    je      .hex
    mov     cl, al
    sub     cl, '0'
    cmp     cl, 7
    jbe     .octal
    push    rax
    mov     al, 92
    call    put
    pop     rax
    jmp     put
.backslash:
    mov     al, 92
    jmp     put
.stop:
    mov     byte [stop], 1
    ret
.octal:
    test    cl, cl                      ;%b has \0NNN
    jnz     .digits
    cmp     byte [in_b], 0
    jne     .leading
.digits:
    dec     rbx
.leading:
    xor     eax, eax
    mov     ecx, 3
.digit:
    movzx   edx, byte [rbx]
    sub     edx, '0'
    cmp     edx, 7
    ja      put
    lea     eax, [rdx + rax*8]
    inc     rbx
    dec     ecx
    jnz     .digit
    jmp     put
.hex:
    xor     eax, eax
    mov     ecx, 2
.hexdigit:
    movzx   edx, byte [rbx]
    sub     edx, '0'
    cmp     edx, 9
    jbe     .hexadd
    or      edx, 32
    sub     edx, 'a' - '0'
    cmp     edx, 5
    ja      .hexend
    add     edx, 10
.hexadd:
    shl     eax, 4
    add     eax, edx
    inc     rbx
    dec     ecx
    jnz     .hexdigit
.hexend:
    cmp     ecx, 2
    jne     put
    die     1, "missing hexadecimal number in escape"

; convert: do the conversion at rbx, after its "%"
convert:
    mov     dword [f_left], 0           ;the four flags
    mov     byte [f_zero], 0
    mov     dword [prefix], 0
    mov     qword [width], 0
    mov     qword [prec], PREC_NONE
.flags:
    mov     al, [rbx]
    mov     rcx, f_left
    cmp     al, '-'
    je      .flag
    mov     rcx, f_plus
    cmp     al, '+'
    je      .flag
    mov     rcx, f_space
    cmp     al, ' '
    je      .flag
    mov     rcx, f_alt
    cmp     al, '#'
    je      .flag
    mov     rcx, f_zero
    cmp     al, '0'
    jne     .width
.flag:
    mov     byte [rcx], 1
    inc     rbx
    jmp     .flags
.width:
    call    .number
    jnc     .has_width
    neg     rax                         ;a negative argument
    mov     byte [f_left], 1
.has_width:
    mov     [width], rax
    cmp     byte [rbx], '.'
    jne     .kind
    inc     rbx
    call    .number
    jnc     .has_prec
    mov     rax, PREC_NONE
.has_prec:
    mov     [prec], rax
.kind:
    mov     al, [rbx]
    inc     rbx
    mov     [conversion], al
    cmp     al, 's'
    je      .string
    cmp     al, 'b'
    je      .escapes
    cmp     al, 'c'
    je      .character
    cmp     al, 'd'
    je      .signed
    cmp     al, 'i'
    je      .signed
    cmp     al, 'u'
    je      .unsigned
    cmp     al, 'o'
    je      .unsigned
    or      al, 32
    cmp     al, 'x'
    je      .unsigned
    sub     al, 'e'
    cmp     al, 2
    jbe     floating
    die     1, "invalid conversion"
.number:                                ;digits or "*" at rbx -> rax, with CF
    cmp     byte [rbx], '*'             ;set when it is negative
    je      .star
    xor     eax, eax
.digit:
    movzx   ecx, byte [rbx]
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .numbered
    lea     rax, [rax + rax*4]
    lea     rax, [rcx + rax*2]
    inc     rbx
    cmp     rax, 0x7FFFFFFF
    jbe     .digit
    die     1, "invalid width or precision"
.numbered:
    clc
    ret
.star:
    inc     rbx
    call    argument
    call    integer
    cmp     rax, 0x7FFFFFFF
    jle     .fits
    mov     eax, 0x7FFFFFFF
.fits:
    bt      rax, 63
    ret

.string:
    mov     byte [f_zero], 0
    call    argument
    mov     [text], rdi
    xor     eax, eax
.length:
    cmp     rax, [prec]                 ;PREC_NONE is the largest there is
    jae     .measured
    cmp     byte [rdi + rax], 0
    je      .measured
    inc     rax
    jmp     .length
.measured:
    mov     [text_len], rax
    mov     rdi, put_text
    jmp     field
.character:
    mov     byte [f_zero], 0
    call    argument
    mov     [text], rdi
    mov     qword [text_len], 1
    mov     rdi, put_text
    jmp     field
.escapes:
    mov     byte [f_zero], 0
    call    argument
    mov     [text], rdi
    mov     rdi, put_escapes
    jmp     field

.signed:
    call    argument
    call    integer
    test    rax, rax
    jns     .positive
    neg     rax
    mov     byte [prefix], '-'
    jmp     .decimal
.positive:
    call    plus_sign
    jmp     .decimal
.unsigned:
    call    argument
    call    integer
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
    mov     rsi, prefix
    call    out_str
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
    call    out_byte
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
    call    put
    inc     rbx
    jmp     .next
.out:
    pop     rbx
    ret

put_escapes:
    push    rbx
    push    rbp
    mov     rbx, [text]
    mov     rbp, [prec]
    mov     byte [in_b], 1
.next:
    mov     al, [rbx]
    test    al, al
    jz      .out
    test    rbp, rbp
    jz      .out
    dec     rbp
    inc     rbx
    cmp     al, 92
    je      .escape
    call    put
    jmp     .next
.escape:
    call    escape
    cmp     byte [stop], 0
    je      .next
.out:
    mov     byte [in_b], 0
    pop     rbp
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
    call    put
    dec     rbp
    jmp     .zero
.digit:
    cmp     rbx, numbuf + 32
    jae     .out
    mov     al, [rbx]
    call    put
    inc     rbx
    jmp     .digit
.out:
    pop     rbp
    pop     rbx
    ret

; bad_number, partly, too_large: complain about the argument rdi
bad_number:
    mov     rsi, .text
    jmp     complain
.text:
    db ": expected a numeric value", 10, 0
partly:
    mov     rsi, .text
    jmp     complain
.text:
    db ": value not completely converted", 10, 0
too_large:
    mov     rsi, .text
    jmp     complain
.text:
    db ": number out of range", 10, 0
complain:
    push    rax
    push    rsi
    push    rdi
    call    out_flush
    mov     rsi, .program
    call    err_str
    pop     rsi
    call    err_str
    pop     rsi
    call    err_str
    mov     byte [status], 1
    pop     rax
    ret
.program:
    db PROG, ": ", 0

; integer: the value of the argument rdi -> rax. CF on entry: it is empty.
integer:
    mov     eax, 0
    jc      .out
    mov     r9, rdi
    mov     al, [rdi]
    cmp     al, "'"
    je      .code
    cmp     al, '"'
    je      .code
    call    skip_blanks
    xor     r8d, r8d
    mov     al, [rdi]
    cmp     al, '-'
    sete    r8b
    je      .sign
    cmp     al, '+'
    jne     .base
.sign:
    inc     rdi
.base:
    mov     rsi, rdi                    ;where there have to be digits
    mov     r10d, 10
    cmp     byte [rdi], '0'
    jne     .start
    mov     r10d, 8
    mov     al, [rdi + 1]
    or      al, 32
    cmp     al, 'x'
    jne     .start
    movzx   ecx, byte [rdi + 2]
    call    digit
    cmp     ecx, 16
    jae     .start
    mov     r10d, 16
    add     rdi, 2
.start:
    xor     eax, eax
    xor     r11d, r11d                  ;overflow
.digit:
    movzx   ecx, byte [rdi]
    call    digit
    cmp     ecx, r10d
    jae     .end
    mul     r10
    setc    dl
    or      r11b, dl
    add     rax, rcx
    setc    dl
    or      r11b, dl
    inc     rdi
    jmp     .digit
.end:
    cmp     byte [conversion], 'd'      ;signed ones have less room
    je      .signed
    cmp     byte [conversion], 'i'
    jne     .range
.signed:
    mov     rcx, 1 << 63
    sub     rcx, 1
    add     rcx, r8
    cmp     rax, rcx
    jbe     .range
    mov     r11b, 1
.range:
    test    r11b, r11b
    jz      .negate
    mov     rax, -1
    cmp     byte [conversion], 'd'
    je      .limit
    cmp     byte [conversion], 'i'
    jne     .report
.limit:
    mov     rax, rcx
.negate:
    test    r8d, r8d
    jz      .report
    neg     rax
.report:
    cmp     rdi, rsi
    jne     .some
    mov     rdi, r9
    call    bad_number
    xor     eax, eax
    ret
.some:
    mov     cl, [rdi]
    mov     rdi, r9
    test    r11b, r11b
    jnz     too_large
    test    cl, cl
    jnz     partly
.out:
    ret
.code:
    movzx   eax, byte [rdi + 1]
    test    eax, eax
    jz      bad_number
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

; floating: the rest of convert for floating point numbers
floating:
    call    argument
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
    jnz     .put
    sub     al, 32
.put:
    call    put
    inc     ebx
    cmp     ebx, 3
    jb      .next
    pop     rbx
    ret

; put_digit: digit number rbx, which can be outside of those there are
put_digit:
    mov     al, '0'
    cmp     rbx, [ndigits]              ;unsigned, so also below 0
    jae     put
    mov     al, [digits + rbx]
    jmp     put

put_plain:
    push    rbx
    push    rbp
    xor     ebx, ebx
    cmp     qword [point], 0
    jg      .whole
    mov     al, '0'
    call    put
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
    call    put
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
    call    put
    mov     rbx, [point]
    dec     rbx
    mov     al, '+'
    jns     .sign
    neg     rbx
    mov     al, '-'
.sign:
    call    put
    cmp     rbx, 10
    jae     .exponent
    mov     al, '0'
    call    put
.exponent:
    mov     rax, rbx
    call    fmt_uint
    mov     rbx, rsi
    mov     rbp, rdx
.digit:
    mov     al, [rbx]
    call    put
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
