; src/numfmt.asm -- numfmt(1): convert numbers to and from a readable form.
; Usage: numfmt [--from=UNIT] [--to=UNIT] [--round=METHOD] [--padding=N]
;               [NUMBER...]
;   UNIT    none, si (K is 1000), iec (K is 1024), iec-i (Ki is 1024), or for
;           --from only auto: K is 1000 and Ki 1024
;   METHOD  up, down, from-zero (default), towards-zero or nearest
;   -N      with --padding, align to the left instead of the right
;
; Without NUMBER, the first field of every line of stdin is converted, and its
; column kept. Without any option, numbers from 1024 on are shortened as in
; "2048" -> "2K", dropping the remainder.
;
; A value is kept exactly, as the fraction [num] / [den] of 128-bit integers.

    %include "include/sysdefs.inc"

    %define PROG "numfmt"

    %include "include/util.inc"
    %include "include/lines.inc"

    %define U_NONE 0
    %define U_SI 1
    %define U_IEC 2
    %define U_IEC_I 3
    %define U_AUTO 4

    %define R_FROM_ZERO 0
    %define R_UP 1
    %define R_DOWN 2
    %define R_TOWARDS_ZERO 3
    %define R_NEAREST 4

    %define MAX_DIGITS 18
    %define MAX_PADDING 4096

section .bss
    reader      resb LR_SIZE
    num         resq 2                  ;low, high
    den         resq 2
    padding     resq 1                  ;negative to align left
    from_unit   resb 1
    to_unit     resb 1
    round       resb 1
    plain       resb 1                  ;no options: the short form
    negative    resb 1
    scaled      resb 1                  ;the input had a unit
    result      resb 64
    result_len  resq 1

section .rodata
    o_from      db "--from=", 0
    o_to        db "--to=", 0
    o_round     db "--round=", 0
    o_padding   db "--padding=", 0
    unit_names  db U_NONE, "none", 0, U_SI, "si", 0, U_IEC, "iec", 0
    db U_IEC_I, "iec-i", 0, U_AUTO, "auto", 0, -1
    round_names db R_UP, "up", 0, R_DOWN, "down", 0, R_FROM_ZERO, "from-zero", 0
    db R_TOWARDS_ZERO, "towards-zero", 0, R_NEAREST, "nearest", 0, -1
    units       db "KMGTPE", 0
    dash        db "-", 0
    prefix      db "numfmt: '", 0
    m_invalid   db "' is not a valid number", 10, 0
    m_unit      db "' has a unit (see --from)", 10, 0
    m_large     db "' has too many digits", 10, 0

section .text
global _start

; r12 = next argument in argv, r13 = whether there was an option
_start:
    args_init
    xor     r13d, r13d
    mov     r12, [opt_argv]
    add     r12, 8
.option:
    mov     rbx, [r12]
    test    rbx, rbx
    jz      .parsed
    cmp     byte [rbx], '-'
    jne     .parsed
    cmp     byte [rbx + 1], '-'
    jne     .short
    add     r12, 8
    cmp     byte [rbx + 2], 0           ;"--"
    je      .parsed
    inc     r13d
    mov     rsi, o_from
    call    after
    je      .from
    mov     rsi, o_to
    call    after
    je      .to
    mov     rsi, o_round
    call    after
    je      .round
    mov     rsi, o_padding
    call    after
    jne     .usage
    xor     r14d, r14d
    cmp     byte [rdi], '-'
    jne     .width
    inc     rdi
    inc     r14d
.width:
    call    parse_uint
    jc      .badpadding
    test    rax, rax
    jz      .badpadding
    cmp     rax, MAX_PADDING
    ja      .badpadding
    mov     rcx, rax
    neg     rcx
    test    r14d, r14d
    cmovnz  rax, rcx
    mov     [padding], rax
    jmp     .option
.short:                                 ;there are none, but negative numbers
    movzx   eax, byte [rbx + 1]
    cmp     al, '.'
    je      .parsed
    sub     eax, '0'
    cmp     eax, 9
    ja      .usage
    jmp     .parsed
.from:
    mov     rsi, unit_names
    call    lookup
    mov     [from_unit], al
    jmp     .option
.to:
    mov     rsi, unit_names
    call    lookup
    cmp     al, U_AUTO
    je      .badvalue
    mov     [to_unit], al
    jmp     .option
.round:
    mov     rsi, round_names
    call    lookup
    mov     [round], al
    jmp     .option

.parsed:
    test    r13d, r13d
    setz    [plain]
    mov     rbx, [r12]
    test    rbx, rbx
    jz      .stdin
.number:
    mov     rsi, rbx
    xor     edx, edx
.length:
    cmp     byte [rsi + rdx], 0
    je      .convert
    inc     rdx
    jmp     .length
.convert:
    xor     r14d, r14d
    call    convert
    mov     al, 10
    call    out_byte
    add     r12, 8
    mov     rbx, [r12]
    test    rbx, rbx
    jnz     .number
.done:
    finish  0

.stdin:
    mov     rdi, reader
    call    lr_next
    jc      .eof
    mov     rbx, rsi                    ;rest of the line
    lea     r15, [rsi + rdx]
    mov     r14, rbx
.blank:
    cmp     rbx, r15
    jae     .field
    cmp     byte [rbx], ' '
    je      .skip
    cmp     byte [rbx], 9
    jne     .field
.skip:
    inc     rbx
    jmp     .blank
.field:
    mov     rsi, rbx
    xor     edx, edx
.char:
    cmp     rbx, r15
    jae     .ended
    cmp     byte [rbx], ' '
    je      .ended
    cmp     byte [rbx], 9
    je      .ended
    inc     rbx
    inc     rdx
    jmp     .char
.ended:
    mov     rax, r14                    ;after blanks, keep the column
    xor     r14d, r14d
    cmp     rax, rsi
    je      .line
    mov     r14, rbx
    sub     r14, rax
.line:
    call    convert
    mov     rsi, rbx
    mov     rdx, r15
    sub     rdx, rbx
    call    out_buf
    cmp     qword [reader + LR_NL], 0
    je      .stdin
    mov     al, 10
    call    out_byte
    jmp     .stdin
.eof:
    mov     rax, [reader + LR_ERR]
    test    rax, rax
    jns     .done
    mov     rdi, dash
    call    warn_errno
    finish  1
.badpadding:
    die     1, "invalid padding"
.badvalue:
    die     1, "invalid argument to an option"
.usage:
    usage   1, "numfmt [--from=UNIT] [--to=UNIT] [--round=METHOD] [--padding=N] [NUMBER...]"

; after: ZF set when the argument rbx starts with rsi, and then rdi = the rest
after:
    mov     rdi, rbx
.char:
    mov     al, [rsi]
    test    al, al
    jz      .out
    inc     rsi
    inc     rdi
    cmp     al, [rdi - 1]
    je      .char
.out:
    ret

; lookup: al = the value of the name rdi in the table rsi. Exits when it is
; not there.
lookup:
    mov     cl, [rsi]
    inc     rsi
    test    cl, cl
    js      _start.badvalue
    mov     rdx, rdi
.char:
    mov     al, [rsi]
    inc     rsi
    cmp     al, [rdx]
    jne     .next
    inc     rdx
    test    al, al
    jnz     .char
    mov     al, cl
    ret
.next:
    test    al, al
    jz      lookup
    mov     al, [rsi]
    inc     rsi
    jmp     .next

; convert: print the number in the rdx bytes at rsi converted, at least r14
; wide unless --padding says how wide. Exits when it is invalid.
convert:
    push    rbx
    push    r12
    push    r13
    push    r15
    push    rsi
    push    rdx
    mov     rbx, rsi
    lea     r15, [rsi + rdx]            ;end
    mov     byte [negative], 0
    mov     byte [scaled], 0
    cmp     rbx, r15
    jae     .invalid
    cmp     byte [rbx], '-'
    jne     .plus
    mov     byte [negative], 1
    inc     rbx
    jmp     .digits
.plus:
    cmp     byte [rbx], '+'
    jne     .digits
    inc     rbx
.digits:
    xor     eax, eax                    ;all digits as one number
    mov     r12d, 1                     ;10^(digits after the point)
    xor     r13d, r13d                  ;significant digits
    xor     r8d, r8d                    ;digits
    xor     r9d, r9d                    ;seen a point
.digit:
    cmp     rbx, r15
    jae     .read
    movzx   ecx, byte [rbx]
    cmp     cl, '.'
    je      .point
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .unit
    inc     rbx
    inc     r8d
    lea     rax, [rax + rax*4]
    lea     rax, [rcx + rax*2]
    test    rax, rax
    jz      .insignificant
    inc     r13d
    cmp     r13d, MAX_DIGITS
    ja      .large
.insignificant:
    test    r9d, r9d
    jz      .digit
    imul    r12, 10
    inc     r9d
    cmp     r9d, MAX_DIGITS + 1
    ja      .large
    jmp     .digit
.point:
    test    r9d, r9d
    jnz     .invalid
    inc     r9d
    xor     r8d, r8d                    ;it needs digits after it
    inc     rbx
    jmp     .digit
.unit:
    call    .set
    test    r8d, r8d
    jz      .invalid
    mov     al, [rbx]
    inc     rbx
    cmp     al, 'k'
    jne     .find
    mov     al, 'K'
.find:
    mov     rsi, units
.letter:
    cmp     byte [rsi], 0
    je      .invalid
    inc     rsi
    cmp     al, [rsi - 1]
    jne     .letter
    sub     rsi, units
    mov     r8, rsi                     ;power
    mov     al, [from_unit]
    cmp     al, U_NONE
    je      .no_unit
    mov     ecx, 1000
    cmp     al, U_SI
    je      .scale
    cmp     al, U_IEC
    je      .binary
    cmp     rbx, r15
    jae     .no_i
    cmp     byte [rbx], 'i'
    jne     .invalid
    inc     rbx
.binary:
    mov     ecx, 1024
    jmp     .scale
.no_i:
    cmp     al, U_IEC_I
    je      .invalid
.scale:
    cmp     rbx, r15
    jne     .invalid
    mov     byte [scaled], 1
.power:
    mov     rdi, num
    call    multiply
    dec     r8d
    jnz     .power
    jmp     .format
.read:
    test    r8d, r8d
    jz      .invalid
    call    .set
.format:
    cmp     byte [plain], 0
    jne     .short
    cmp     byte [to_unit], U_NONE
    jne     .human
    cmp     byte [scaled], 0
    jne     .integer
    cmp     qword [den], 1              ;a fraction without units is left alone
    jne     .echo
.integer:
    call    divide_round
    jmp     .value
.short:
    mov     byte [round], R_TOWARDS_ZERO
    mov     byte [to_unit], U_IEC
    call    pick_unit
    call    divide_round
    jmp     .value
.human:
    call    pick_unit
    test    r12d, r12d
    jz      .whole                      ;no unit, no decimals
    mov     ecx, 10                     ;below 10, one decimal
    call    times_fits
    jnc     .whole
    push    qword [num]
    push    qword [num + 8]
    mov     ecx, 10
    mov     rdi, num
    call    multiply
    call    divide_round
    pop     qword [num + 8]
    pop     qword [num]
    cmp     rax, 100
    jae     .whole
    mov     cl, 1                       ;rax is in tenths
    jmp     .put
.whole:
    call    divide_round
    mov     ecx, 1000                   ;rounded up to the next unit
    cmp     byte [to_unit], U_SI
    je      .limit
    mov     ecx, 1024
.limit:
    cmp     rax, rcx
    jb      .value
    cmp     r12d, 6
    jae     .value
    inc     r12d
    mov     eax, 10
    mov     cl, 1
    jmp     .put
.value:
    xor     ecx, ecx

.put:                                   ;rax, in tenths if cl is 1
    push    rcx
    call    fmt_uint
    pop     r8
    mov     rdi, result
    cmp     byte [negative], 0
    je      .unsigned
    cmp     rdx, 1
    jne     .minus
    cmp     byte [rsi], '0'             ;no "-0"
    je      .unsigned
.minus:
    mov     byte [rdi], '-'
    inc     rdi
.unsigned:
    mov     rcx, rdx
    rep     movsb
    test    r8b, r8b
    jz      .suffix
    mov     al, [rdi - 1]
    mov     byte [rdi - 1], '.'
    stosb
.suffix:
    cmp     byte [to_unit], U_NONE
    je      .length
    test    r12d, r12d
    jz      .length
    mov     al, [units + r12 - 1]
    stosb
    cmp     byte [to_unit], U_IEC_I
    jne     .length
    mov     al, 'i'
    stosb
.length:
    sub     rdi, result
    mov     [result_len], rdi
    mov     rsi, result
    mov     rdx, rdi
.pad:
    push    rsi
    push    rdx
    mov     rax, [padding]
    test    rax, rax
    js      .left
    cmovz   rax, r14
    mov     r12, rax
    sub     r12, rdx
    call    blanks
    pop     rdx
    pop     rsi
    call    out_buf
    jmp     .out
.left:
    call    out_buf
    pop     rdx
    pop     rsi
    mov     r12, [padding]
    neg     r12
    sub     r12, rdx
    call    blanks
.out:
    add     rsp, 16
    pop     r15
    pop     r13
    pop     r12
    pop     rbx
    ret
.echo:
    mov     rdx, [rsp]
    mov     rsi, [rsp + 8]
    jmp     .pad
.set:                                   ;the value is rax / r12
    mov     [num], rax
    mov     qword [num + 8], 0
    mov     [den], r12
    mov     qword [den + 8], 0
    xor     r12d, r12d                  ;index of the unit to print
    ret
.no_unit:
    mov     rbx, m_unit
    jmp     .complain
.large:
    mov     rbx, m_large
    jmp     .complain
.invalid:
    mov     rbx, m_invalid
.complain:
    call    out_flush
    mov     rsi, prefix
    call    err_str
    pop     rdx
    pop     rsi
    mov     eax, SYS_WRITE
    mov     edi, STDERR_FILENO
    syscall
    mov     rsi, rbx
    call    err_str
    finish  2

; blanks: print r12 spaces, none when that is negative
blanks:
    test    r12, r12
    jle     .out
    mov     al, ' '
    call    out_byte
    dec     r12
    jmp     blanks
.out:
    ret

; multiply: the 128-bit number at rdi by ecx. Preserves rcx, r8.
multiply:
    mov     rax, [rdi]
    mul     rcx
    mov     [rdi], rax
    mov     r9, rdx
    mov     rax, [rdi + 8]
    mul     rcx
    add     rax, r9
    mov     [rdi + 8], rax
    ret

; times_fits: CF set when [num] < ecx * [den]
times_fits:
    push    qword [den + 8]
    push    qword [den]
    mov     rdi, rsp
    call    multiply
    mov     rax, [num]
    mov     rdx, [num + 8]
    cmp     rax, [rsp]
    sbb     rdx, [rsp + 8]
    lea     rsp, [rsp + 16]
    ret

; pick_unit: multiply [den] by the base until the quotient is below it, and
; count that in r12
pick_unit:
.next:
    mov     ecx, 1000
    cmp     byte [to_unit], U_SI
    je      .base
    mov     ecx, 1024
.base:
    cmp     r12d, 6
    jae     .out
    call    times_fits
    jc      .out
    mov     rdi, den
    call    multiply
    inc     r12d
    jmp     .next
.out:
    ret

; divide_round: rax = [num] / [den], rounded as --round says
divide_round:
    push    rbx
    xor     eax, eax                    ;quotient, low half
    xor     r8d, r8d                    ;remainder
    xor     r9d, r9d
    mov     r10, [num]
    mov     r11, [num + 8]
    mov     ecx, 128
.bit:
    add     rax, rax
    jc      .large
    add     r10, r10
    adc     r11, r11
    adc     r8, r8
    adc     r9, r9
    mov     rdx, r8
    mov     rbx, r9
    sub     rdx, [den]
    sbb     rbx, [den + 8]
    jc      .less
    mov     r8, rdx
    mov     r9, rbx
    inc     rax
.less:
    dec     ecx
    jnz     .bit
    mov     rdx, r8
    or      rdx, r9
    jz      .out                        ;exact
    mov     cl, [round]
    mov     dl, [negative]
    cmp     cl, R_FROM_ZERO
    je      .up
    cmp     cl, R_TOWARDS_ZERO
    je      .out
    cmp     cl, R_NEAREST
    je      .nearest
    cmp     cl, R_DOWN
    je      .down
    xor     dl, 1
.down:                                  ;away from zero for these signs
    test    dl, dl
    jnz     .up
    jmp     .out
.nearest:
    add     r8, r8
    adc     r9, r9
    sub     r8, [den]
    sbb     r9, [den + 8]
    jc      .out
.up:
    inc     rax
.out:
    pop     rbx
    ret
.large:
    die     2, "the result is too large"
