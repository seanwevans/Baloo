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
    %include "include/numformat.inc"

section .bss
    in_b        resb 1                  ;escape is for %b
    status      resb 1
section .rodata
    escapes     db "abefnrtv", 92, 34, 0
    codes       db 7, 8, 27, 12, 10, 13, 9, 11, 92, 34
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

put_out:
    jmp     out_byte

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
    jmp     nf_put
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
    call    nf_put
    pop     rax
    jmp     nf_put
.backslash:
    mov     al, 92
    jmp     nf_put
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
    ja      nf_put
    lea     eax, [rdx + rax*8]
    inc     rbx
    dec     ecx
    jnz     .digit
    jmp     nf_put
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
    jne     nf_put
    die     1, "missing hexadecimal number in escape"

; convert: do the conversion at rbx, after its "%"
convert:
    call    clear_field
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
    jbe     .floating
    die     1, "invalid conversion"
.floating:
    call    argument
    jmp     floating_field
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
    jmp     signed_field
.unsigned:
    call    argument
    call    integer
    jmp     unsigned_field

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
    call    nf_put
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
