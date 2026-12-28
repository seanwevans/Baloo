; src/numfmt.asm -- numfmt(1): convert numbers to and from a readable form.
; Usage: numfmt [OPTION]... [NUMBER]...
;   --from=UNIT, --to=UNIT  none, si (K is 1000), iec (K is 1024), iec-i (Ki is
;                1024), or for --from only auto: K is 1000 and Ki 1024
;   --from-unit=N, --to-unit=N  count in units of N, which can be like 4K
;   --field=LIST  convert these fields, like 2 or 1,3-5 or 4-, instead of the
;                first
;   -d, --delimiter=C  fields are separated by C instead of by blanks
;   --format=F   print as F says, where %f stands for the number, as in
;                "about %8.2f"; a minus sign, zeros, width and digits can follow
;                the %
;   --header[=N]  print the first line, or N lines, as they are
;   --invalid=MODE  for what is no number: abort (default); or go on and exit
;                with 2 (fail), or with 0 (warn), or with 0 and no message
;                (ignore)
;   --padding=N  at least N wide, or, if negative, that but aligned left
;   --round=METHOD  up, down, from-zero (default), towards-zero or nearest
;   --suffix=S   print S after numbers, and accept it after those that are read
;   -z           lines end in NUL
;   --grouping, --debug  accepted, but do nothing
;
; Without NUMBER, lines of standard input are converted. A field keeps its
; width when there are more blanks before it than needed. Without any option,
; numbers from 1024 on are shortened as in "2048" -> "2K", dropping the rest.
;
; A value is kept exactly, as the fraction [num] / [den] of 256-bit integers.

    %include "include/sysdefs.inc"

    %define PROG "numfmt"

    %include "include/util.inc"
    %include "include/permute.inc"
    %include "include/lines.inc"
    %include "include/longopts.inc"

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

    %define I_ABORT 0
    %define I_FAIL 1
    %define I_WARN 2
    %define I_IGNORE 3

; options without a letter
    %define O_FIELD 1
    %define O_FORMAT 2
    %define O_FROM 3
    %define O_FROM_UNIT 4
    %define O_GROUPING 5
    %define O_HEADER 6
    %define O_INVALID 7
    %define O_PADDING 8
    %define O_ROUND 14
    %define O_SUFFIX 15
    %define O_TO 16
    %define O_TO_UNIT 17
    %define O_DEBUG 18
    %define MINUS 1                     ;instead of the minus sign of a number

    %define MAX_INPUT 27                ;digits
    %define MAX_OUTPUT 19
    %define MAX_POWER 10
    %define MAX_PLACES 64
    %define MAX_WIDTH 65536
    %define Q 4                         ;qwords in a number

section .bss
    reader      resb LR_SIZE
    num         resq Q
    den         resq Q
    remainder       resq Q
    fields      resq 1                  ;the list, 0 for the first field
    padding     resq 1                  ;negative to align left
    zeros       resq 1                  ;pad the number with zeros to this
    places      resq 1                  ;digits after the point, or -1
    from_unit   resq 1
    to_unit     resq 1
    headers     resq 1
    suffix      resq 1
    suffix_len  resq 1
    before      resq 2                  ;the text around %f: address and length
    after       resq 2
    minimum     resq 1                  ;width of a field that keeps it
    delimiter   resd 1                  ;-1 for blanks
    from_kind        resb 1
    to_kind          resb 1
    round       resb 1
    on_invalid  resb 1
    plain       resb 1                  ;no options: the short form
    status      resb 1
    negative    resb 1
    power       resd 1                  ;0 for no unit, 1 for K, and so on
    input_places resd 1
    digits      resb 512                ;the result, from [first] to [last]
    first       resq 1
    last        resq 1

section .rodata
    optstring   db "d:z", O_FIELD, ":", O_FORMAT, ":", O_FROM, ":"
    db O_FROM_UNIT, ":", O_GROUPING, O_HEADER, ":", O_INVALID, ":"
    db O_PADDING, ":", O_ROUND, ":", O_SUFFIX, ":", O_TO, ":", O_TO_UNIT, ":"
    db O_DEBUG, 0
    long_names  db "delimiter", 0, "d", "zero-terminated", 0, "z"
    db "field", 0, O_FIELD, "format", 0, O_FORMAT, "from", 0, O_FROM
    db "from-unit", 0, O_FROM_UNIT, "grouping", 0, O_GROUPING
    db "header", 0, O_HEADER, "invalid", 0, O_INVALID
    db "padding", 0, O_PADDING, "round", 0, O_ROUND, "suffix", 0, O_SUFFIX
    db "to", 0, O_TO, "to-unit", 0, O_TO_UNIT, "debug", 0, O_DEBUG, 0
    s_header    db "--header", 0
    s_header_1  db "--header=1", 0
    unit_names  db U_NONE, "none", 0, U_SI, "si", 0, U_IEC, "iec", 0
    db U_IEC_I, "iec-i", 0, U_AUTO, "auto", 0, -1
    round_names db R_UP, "up", 0, R_DOWN, "down", 0, R_FROM_ZERO, "from-zero", 0
    db R_TOWARDS_ZERO, "towards-zero", 0, R_NEAREST, "nearest", 0, -1
    invalid_names db I_ABORT, "abort", 0, I_FAIL, "fail", 0, I_WARN, "warn", 0
    db I_IGNORE, "ignore", 0, -1
    units       db "KMGTPEZYRQ", 0
    dash        db "-", 0
    prefix      db "numfmt: '", 0
    m_invalid   db "' is not a valid number", 10, 0
    m_unit      db "' has a unit (see --from)", 10, 0
    m_missing_i db "' needs an i after the unit", 10, 0
    m_large     db "' has too many digits", 10, 0
    m_result    db "' is too large to be printed (see --to)", 10, 0

section .text
global _start

_start:
    args_init
    mov     qword [from_unit], 1
    mov     qword [to_unit], 1
    mov     qword [places], -1
    mov     dword [delimiter], -1
    cmp     qword [opt_argc], 1
    jle     .plain
    mov     rbx, [opt_argv]
    add     rbx, 8
    mov     rax, [rbx]
    cmp     byte [rax], '-'
    jne     .maybe_plain
    call    is_negative
    jne     .prepare
.maybe_plain:                           ;any option later on?
    mov     r12, rbx
.scan:
    mov     rax, [r12]
    test    rax, rax
    jz      .plain
    cmp     byte [rax], '-'
    jne     .scanned
    call    is_negative
    jne     .prepare
.scanned:
    add     r12, 8
    jmp     .scan
.plain:
    mov     byte [plain], 1
.prepare:                               ;for getopt: negative numbers are no
    mov     r12, [opt_argv]             ;options, and --header has a value
.argument:
    add     r12, 8
    mov     rdi, [r12]
    test    rdi, rdi
    jz      .prepared
    cmp     byte [rdi], '-'
    jne     .argument
    cmp     word [rdi + 1], '-'         ;"--"
    je      .prepared
    mov     rax, rdi
    call    is_negative
    jne     .header
    mov     byte [rdi], MINUS
    jmp     .argument
.header:
    mov     rsi, s_header
    call    streq
    jne     .argument
    mov     qword [r12], s_header_1
    jmp     .argument
.prepared:
    mov     rdi, optstring
    mov     rsi, long_names
    xor     edx, edx
    mov     ecx, 1
    mov     rax, s_header_1             ;long_args changes the text
    call    writable_header
    call    long_args
.options:
    mov     rdi, optstring
    call    getopt_any
    test    al, al
    jz      .parsed
    cmp     al, '?'
    je      .usage
    mov     rdi, [opt_arg]
    cmp     al, 'd'
    je      .delimiter
    cmp     al, 'z'
    je      .zero
    cmp     al, O_FIELD
    je      .field
    cmp     al, O_FORMAT
    je      .format
    cmp     al, O_FROM
    je      .from
    cmp     al, O_FROM_UNIT
    je      .from_unit
    cmp     al, O_HEADER
    je      .headers
    cmp     al, O_INVALID
    je      .invalid
    cmp     al, O_PADDING
    je      .padding
    cmp     al, O_ROUND
    je      .round
    cmp     al, O_SUFFIX
    je      .suffix
    cmp     al, O_TO
    je      .to
    cmp     al, O_TO_UNIT
    je      .to_unit
    jmp     .options                    ;--grouping and --debug
.usage:
    usage   1, "numfmt [-z] [-d C] [--from=UNIT] [--to=UNIT] [--field=LIST] [--format=F] [NUMBER]..."
.delimiter:
    movzx   eax, byte [rdi]
    test    eax, eax
    jz      .set_delimiter
    cmp     byte [rdi + 1], 0
    jne     .bad_delimiter
.set_delimiter:
    mov     [delimiter], eax
    jmp     .options
.bad_delimiter:
    die     1, "the delimiter has to be one character"
.zero:
    mov     byte [lr_delim], 0
    jmp     .options
.field:
    mov     [fields], rdi
    xor     eax, eax
    call    selected                    ;exits when the list is wrong
    jmp     .options
.format:
    call    parse_format
    jmp     .options
.from:
    mov     rsi, unit_names
    call    lookup
    mov     [from_kind], al
    jmp     .options
.to:
    mov     rsi, unit_names
    call    lookup
    cmp     al, U_AUTO
    je      bad_value
    mov     [to_kind], al
    jmp     .options
.round:
    mov     rsi, round_names
    call    lookup
    mov     [round], al
    jmp     .options
.invalid:
    mov     rsi, invalid_names
    call    lookup
    mov     [on_invalid], al
    jmp     .options
.from_unit:
    call    parse_unit
    mov     [from_unit], rax
    jmp     .options
.to_unit:
    call    parse_unit
    mov     [to_unit], rax
    jmp     .options
.suffix:
    mov     [suffix], rdi
    call    string_length
    mov     [suffix_len], rdx
    jmp     .options
.headers:
    call    parse_uint
    jc      bad_value
    test    rax, rax
    jz      bad_value
    mov     [headers], rax
    jmp     .options
.padding:
    cmp     byte [rdi], MINUS
    jne     .signed
    mov     byte [rdi], '-'
.signed:
    call    parse_int
    jc      bad_value
    test    rax, rax
    jz      bad_value
    lea     rcx, [rax + MAX_WIDTH]
    cmp     rcx, 2*MAX_WIDTH
    ja      bad_value
    mov     [padding], rax
    jmp     .options

.parsed:
    call    next_arg
    test    rax, rax
    jz      .stdin
.number:
    mov     rbx, rax
    cmp     byte [rbx], MINUS
    jne     .operand
    mov     byte [rbx], '-'
.operand:
    mov     rdi, rbx
    call    string_length
    mov     rsi, rbx
    call    convert_line
    call    end_line
    call    next_arg
    test    rax, rax
    jnz     .number
.done:
    movzx   edi, byte [status]
    jmp     finish_rdi

.stdin:
    mov     rdi, reader
    call    lr_next
    jc      .eof
    cmp     qword [headers], 0
    je      .convert
    dec     qword [headers]
    call    out_buf
    jmp     .end
.convert:
    call    convert_line
.end:
    cmp     qword [reader + LR_NL], 0
    je      .stdin
    call    end_line
    jmp     .stdin
.eof:
    mov     rax, [reader + LR_ERR]
    test    rax, rax
    jns     .done
    mov     rdi, dash
    call    warn_errno
    finish  1

end_line:
    mov     al, [lr_delim]
    jmp     out_byte

bad_value:
    die     1, "invalid argument to an option"

; is_negative: ZF set when the argument rax is a negative number
is_negative:
    movzx   ecx, byte [rax + 1]
    cmp     cl, '.'
    je      .out
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .out
    cmp     eax, eax
.out:
    ret

; writable_header: put a copy that can be changed wherever argv has "--header"
writable_header:
    push    rdi
    push    rsi
    push    rcx
    mov     r8, [opt_argv]
.next:
    add     r8, 8
    mov     rcx, [r8]
    test    rcx, rcx
    jz      .out
    cmp     rcx, rax
    jne     .next
    mov     qword [r8], .copy
    mov     rsi, rax
    mov     rdi, .copy
    mov     ecx, 11
    rep     movsb
    jmp     .next
.out:
    pop     rcx
    pop     rsi
    pop     rdi
    ret
section .bss
.copy:
    resb 16
section .text

; string_length: rdx = length of the string rdi. Preserves rdi.
string_length:
    or      rdx, -1
.byte:
    inc     rdx
    cmp     byte [rdi + rdx], 0
    jne     .byte
    ret

; lookup: al = the value of the name rdi in the table rsi. Exits when it is
; not there.
lookup:
    mov     cl, [rsi]
    inc     rsi
    test    cl, cl
    js      bad_value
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

; parse_unit: rax = the number rdi, which can have or be a unit: K is 1000,
; and Ki 1024
parse_unit:
    xor     eax, eax
    mov     r8d, 1
    movzx   ecx, byte [rdi]
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .unit
    xor     r8d, r8d
.digit:
    movzx   ecx, byte [rdi]
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .unit
    inc     rdi
    mov     edx, 10
    mov     rax, r8
    mul     rdx
    jc      bad_value
    add     rax, rcx
    jc      bad_value
    mov     r8, rax
    jmp     .digit
.unit:
    movzx   eax, byte [rdi]
    test    eax, eax
    jz      .end
    inc     rdi
    call    unit_power
    jc      bad_value
    mov     r9d, 1000
    cmp     byte [rdi], 'i'
    jne     .times
    inc     rdi
    mov     r9d, 1024
.times:
    mov     rax, r8
    mul     r9
    jc      bad_value
    mov     r8, rax
    dec     ecx
    jnz     .times
.end:
    cmp     byte [rdi], 0
    jne     bad_value
    mov     rax, r8
    test    rax, rax
    jz      bad_value
    ret

; unit_power: ecx = 1 for al = 'K', 2 for 'M' and so on. CF set for others.
unit_power:
    cmp     al, 'k'
    jne     .search
    mov     al, 'K'
.search:
    xor     ecx, ecx
.next:
    inc     ecx
    cmp     byte [units + rcx - 1], 0
    je      .none
    cmp     al, [units + rcx - 1]
    jne     .next
    clc
    ret
.none:
    stc
    ret

; parse_format: the text rdi with one %f
parse_format:
    mov     rsi, rdi
    mov     [before], rdi
.find:
    mov     al, [rsi]
    test    al, al
    jz      .bad
    cmp     al, '%'
    je      .percent
.next:
    inc     rsi
    jmp     .find
.percent:
    cmp     byte [rsi + 1], '%'
    jne     .directive
    inc     rsi
    jmp     .next
.directive:
    mov     rax, rsi
    sub     rax, rdi
    mov     [before + 8], rax
    xor     r8d, r8d                    ;zeros
    xor     r9d, r9d                    ;align left
.flag:
    inc     rsi
    mov     al, [rsi]
    cmp     al, "'"
    je      .flag
    cmp     al, ' '
    je      .flag
    cmp     al, '0'
    jne     .left
    inc     r8d
    jmp     .flag
.left:
    cmp     al, '-'
    jne     .width
    inc     r9d
    jmp     .flag
.width:
    call    .number
    test    rax, rax
    jz      .places
    test    r9d, r9d
    jz      .right
    neg     rax
    mov     [padding], rax
    jmp     .places
.right:
    mov     rcx, padding
    mov     rdx, zeros
    test    r8d, r8d
    cmovnz  rcx, rdx
    mov     [rcx], rax
.places:
    cmp     byte [rsi], '.'
    jne     .letter
    inc     rsi
    call    .number
    cmp     rax, MAX_PLACES
    ja      .bad
    mov     [places], rax
.letter:
    cmp     byte [rsi], 'f'
    jne     .bad
    inc     rsi
    mov     [after], rsi
    xor     edx, edx
.rest:
    mov     al, [rsi + rdx]
    test    al, al
    jz      .end
    inc     rdx
    cmp     al, '%'
    jne     .rest
    cmp     byte [rsi + rdx], '%'
    jne     .bad
    inc     rdx
    jmp     .rest
.end:
    mov     [after + 8], rdx
    ret
.bad:
    die     1, "the format needs one %f, and nothing but %[0][-][WIDTH][.DIGITS]f"
.number:
    xor     eax, eax
.digit:
    movzx   ecx, byte [rsi]
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .out
    inc     rsi
    lea     rax, [rax + rax*4]
    lea     rax, [rcx + rax*2]
    cmp     rax, MAX_WIDTH
    jbe     .digit
    jmp     .bad
.out:
    ret

; selected: CF set when the field rax is in the list of --field
selected:
    mov     rsi, [fields]
    test    rsi, rsi
    jz      .first
    xor     r10d, r10d                  ;found
.range:
    mov     r8d, 1
    mov     r9, -1
    movzx   ecx, byte [rsi]
    cmp     cl, '-'
    je      .to
    call    .number
    mov     r8, rdx
    mov     r9, rdx
    cmp     byte [rsi], '-'
    jne     .compare
    mov     r9, -1
.to:
    inc     rsi
    movzx   ecx, byte [rsi]
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .compare
    call    .number
    mov     r9, rdx
    cmp     r9, r8
    jb      .bad
.compare:
    cmp     rax, r8
    jb      .next
    cmp     rax, r9
    ja      .next
    inc     r10d
.next:
    movzx   ecx, byte [rsi]
    test    ecx, ecx
    jz      .end
    inc     rsi
    cmp     cl, ','
    je      .range
    cmp     cl, ' '
    je      .range
    cmp     cl, 9
    je      .range
.bad:
    die     1, "invalid list of fields"
.end:
    neg     r10d                        ;CF set unless it is 0
    ret
.first:
    cmp     rax, 2
    ret
.number:
    xor     edx, edx
    movzx   ecx, byte [rsi]
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .bad
.digit:
    movzx   ecx, byte [rsi]
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .numbered
    inc     rsi
    imul    rdx, 10
    jo      .bad
    add     rdx, rcx
    jmp     .digit
.numbered:
    test    rdx, rdx
    jz      .bad
    ret

; convert_line: print the rdx bytes at rsi with the chosen fields converted
convert_line:
    push    rbx
    push    r12
    push    r13
    push    r14
    mov     rbx, rsi
    lea     r12, [rsi + rdx]
    xor     r13d, r13d                  ;number of the field
.field:
    inc     r13
    mov     r14, rbx                    ;where it begins
    mov     ecx, [delimiter]
    test    ecx, ecx
    js      .leading
.char:
    cmp     rbx, r12
    jae     .ended
    cmp     [rbx], cl
    je      .ended
    inc     rbx
    jmp     .char
.leading:
    cmp     rbx, r12
    jae     .ended
    cmp     byte [rbx], ' '
    je      .blank
    cmp     byte [rbx], 9
    jne     .text
.blank:
    inc     rbx
    jmp     .leading
.text:
    cmp     rbx, r12
    jae     .ended
    cmp     byte [rbx], ' '
    je      .ended
    cmp     byte [rbx], 9
    je      .ended
    inc     rbx
    jmp     .text
.ended:
    mov     rax, r13
    call    selected
    mov     rsi, r14
    mov     rdx, rbx
    jnc     .copy
    sub     rdx, r14
    mov     rax, r13
    call    convert
    jmp     .separator
.copy:
    sub     rdx, r14
    call    out_buf
.separator:
    cmp     rbx, r12
    jae     .out
    inc     rbx
    mov     al, ' '
    cmp     dword [delimiter], 0
    jl      .print
    mov     al, [delimiter]
.print:
    call    out_byte
    jmp     .field
.out:
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; ---------------------------------------------------------------------------
; Numbers of Q qwords, the lowest one first. These preserve r8-r15 but r9.
; ---------------------------------------------------------------------------

; multiply: [rdi] *= rcx. CF set when it does not fit.
multiply:
    push    rbx
    xor     ebx, ebx
    xor     r9d, r9d
.next:
    mov     rax, [rdi + rbx*8]
    mul     rcx
    add     rax, r9
    adc     rdx, 0
    mov     [rdi + rbx*8], rax
    mov     r9, rdx
    inc     ebx
    cmp     ebx, Q
    jb      .next
    neg     r9
    pop     rbx
    ret

; add_small: [rdi] += rcx
add_small:
    add     [rdi], rcx
    adc     qword [rdi + 8], 0
    adc     qword [rdi + 16], 0
    adc     qword [rdi + 24], 0
    ret

; below: CF set when [rdi] < [rsi]
below:
    mov     rax, [rdi]
    cmp     rax, [rsi]
    mov     rax, [rdi + 8]
    sbb     rax, [rsi + 8]
    mov     rax, [rdi + 16]
    sbb     rax, [rsi + 16]
    mov     rax, [rdi + 24]
    sbb     rax, [rsi + 24]
    ret

; subtract: [rdi] -= [rsi]
subtract:
    mov     rax, [rsi]
    sub     [rdi], rax
    mov     rax, [rsi + 8]
    sbb     [rdi + 8], rax
    mov     rax, [rsi + 16]
    sbb     [rdi + 16], rax
    mov     rax, [rsi + 24]
    sbb     [rdi + 24], rax
    ret

; ---------------------------------------------------------------------------
; convert: print the field rax, which is the rdx bytes at rsi, converted
; ---------------------------------------------------------------------------
convert:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    push    rsi
    push    rdx
    mov     rbx, rsi
    lea     r15, [rsi + rdx]            ;end
    mov     r13, rax
    mov     r14, rdx
    mov     rcx, [suffix_len]
    test    rcx, rcx
    jz      .skip
    cmp     rdx, rcx
    jbe     .skip
    mov     rdi, r15
    sub     rdi, rcx
    mov     rsi, [suffix]
    repe    cmpsb
    jne     .skip
    sub     r15, [suffix_len]
.skip:
    cmp     rbx, r15
    jae     .invalid
    cmp     byte [rbx], ' '
    je      .blank
    cmp     byte [rbx], 9
    jne     .width
.blank:
    inc     rbx
    jmp     .skip
.width:
    mov     qword [minimum], 0
    cmp     dword [delimiter], 0
    jge     .sign
    cmp     r13, 1
    ja      .keep
    cmp     rbx, [rsp + 8]
    je      .sign
.keep:
    mov     [minimum], r14
.sign:
    mov     byte [negative], 0
    cmp     byte [rbx], '-'
    jne     .digits
    mov     byte [negative], 1
    inc     rbx
.digits:
    mov     rdi, num
    mov     ecx, 2*Q
    xor     eax, eax
    rep     stosq
    mov     qword [den], 1
    mov     dword [input_places], 0
    xor     r12d, r12d                  ;significant digits
    xor     r13d, r13d                  ;digits after the point
    xor     r14d, r14d                  ;1 after it
    xor     r8d, r8d                    ;digits here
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
    push    rcx
    mov     ecx, 10
    mov     rdi, num
    call    multiply
    pop     rcx
    call    add_small
    test    ecx, ecx
    jnz     .significant
    test    r12d, r12d
    jz      .counted
.significant:
    inc     r12d
    cmp     r12d, MAX_INPUT
    ja      .large
.counted:
    test    r14d, r14d
    jz      .digit
    inc     r13d
    cmp     r13d, MAX_INPUT
    ja      .large
    mov     ecx, 10
    mov     rdi, den
    call    multiply
    jmp     .digit
.point:
    test    r14d, r14d
    jnz     .invalid
    inc     r14d
    xor     r8d, r8d                    ;it needs digits after it
    inc     rbx
    jmp     .digit
.read:
    test    r8d, r8d
    jz      .invalid
    mov     [input_places], r13d
    jmp     .value
.unit:
    test    r8d, r8d
    jz      .invalid
    mov     al, [rbx]
    inc     rbx
    call    unit_power
    jc      .invalid
    mov     r8d, ecx
    mov     al, [from_kind]
    test    al, al
    jz      .no_unit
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
    je      .missing_i
.scale:
    cmp     rbx, r15
    jne     .invalid
.power:
    mov     rdi, num
    call    multiply
    jc      .large
    dec     r8d
    jnz     .power
.value:
    mov     rcx, [from_unit]
    mov     rdi, num
    call    multiply
    jc      .large
    mov     rcx, [to_unit]
    mov     rdi, den
    call    multiply
    jc      .large
    call    format_number
    jc      .result
    call    print_number
.out:
    add     rsp, 16
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret
.no_unit:
    mov     rbx, m_unit
    jmp     .complain
.missing_i:
    mov     rbx, m_missing_i
    jmp     .complain
.large:
    mov     rbx, m_large
    jmp     .complain
.result:
    mov     rbx, m_result
    jmp     .complain
.invalid:
    mov     rbx, m_invalid
.complain:
    mov     al, [on_invalid]
    cmp     al, I_IGNORE
    je      .as_it_is
    cmp     al, I_WARN
    je      .message
    mov     byte [status], 2
.message:
    call    out_flush
    mov     rsi, prefix
    call    err_str
    mov     rdx, [rsp]
    mov     rsi, [rsp + 8]
    mov     eax, SYS_WRITE
    mov     edi, STDERR_FILENO
    syscall
    mov     rsi, rbx
    call    err_str
    cmp     byte [on_invalid], I_ABORT
    je      .abort
.as_it_is:
    mov     rdx, [rsp]
    mov     rsi, [rsp + 8]
    call    out_buf
    jmp     .out
.abort:
    finish  2

; format_number: [first] to [last] = the digits of [num] / [den], and [power]
; the unit for them. CF set when there are too many.
format_number:
    push    rbx
    push    r12
    push    r13
    mov     dword [power], 0
    cmp     byte [plain], 0
    jne     .short
    cmp     byte [to_kind], U_NONE
    jne     .scaled
    movsxd  rbx, dword [input_places]
    cmp     qword [places], 0
    cmovge  rbx, [places]
    mov     ecx, ebx
    call    divide
    jc      .out
    mov     rcx, [last]                 ;at most 19 digits in all
    sub     rcx, [first]
    test    ebx, ebx
    setg    al
    movzx   eax, al
    sub     rcx, rax
    cmp     rcx, MAX_OUTPUT
    ja      .too_large
    jmp     .done

.short:                                 ;no options at all
    mov     byte [round], R_TOWARDS_ZERO
    mov     byte [to_kind], U_IEC
    call    pick_unit
    xor     ecx, ecx
    call    divide
    mov     byte [to_kind], U_NONE
    jmp     .out

.scaled:
    call    pick_unit
    mov     r12, [places]
    test    r12, r12
    js      .automatic
    mov     ecx, [power]                ;three more digits for each unit, but no
    lea     ecx, [rcx + rcx*2]          ;more than asked for
    cmp     ecx, r12d
    cmova   ecx, r12d
    mov     ebx, ecx
    call    divide
    jc      .out
    call    carry_unit
    jnc     .zeros
    xor     ebx, ebx
.zeros:                                 ;add zeros for the other digits
    mov     rdi, [last]
.zero:
    cmp     ebx, r12d
    jae     .zeroed
    test    ebx, ebx
    jnz     .digit
    mov     al, '.'
    stosb
.digit:
    mov     al, '0'
    stosb
    inc     ebx
    jmp     .zero
.zeroed:
    mov     [last], rdi
    jmp     .done

.automatic:                             ;one digit when the number has just one
    mov     rsi, den                    ;before the point
    mov     rdi, remainder
    mov     ecx, Q
    rep     movsq
    mov     rdi, remainder
    mov     ecx, 10
    call    multiply
    mov     rdi, num
    mov     rsi, remainder
    call    below
    setc    bl
    movzx   ebx, bl
    mov     ecx, ebx
    call    divide
    jc      .out
    call    carry_unit
    jc      .one_place
    test    ebx, ebx
    jz      .done
    mov     rax, [last]
    sub     rax, [first]
    cmp     rax, 3
    ja      .drop                       ;it has become 10.0
    cmp     dword [power], 0
    jne     .done
.drop:
    mov     rdi, [last]
    sub     rdi, 2
    mov     [last], rdi
    mov     al, [rdi + 1]               ;without a unit it is rounded once more,
    cmp     al, '5'                     ;halves to an even number
    jb      .done
    ja      .up
    test    byte [rdi - 1], 1
    jz      .done
.up:
    call    increment
    jmp     .done
.one_place:
    mov     rdi, [last]
    mov     word [rdi], ".0"
    add     qword [last], 2
.done:
    clc
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret
.too_large:
    stc
    jmp     .out

; carry_unit: when rounding made the number as large as the next unit, make it
; 1 of that, without places, and set CF
carry_unit:
    mov     rsi, [first]
    mov     ecx, 4
    xor     eax, eax
.digit:
    cmp     rsi, [last]
    jae     .no
    movzx   edx, byte [rsi]
    inc     rsi
    sub     edx, '0'
    js      .no
    imul    eax, 10
    add     eax, edx
    dec     ecx
    jnz     .digit
    cmp     rsi, [last]
    je      .whole
    cmp     byte [rsi], '.'
    jne     .no                         ;there is no larger unit
.whole:
    mov     ecx, 1000
    cmp     byte [to_kind], U_SI
    je      .base
    mov     ecx, 1024
.base:
    cmp     eax, ecx
    jb      .no
    cmp     dword [power], MAX_POWER
    jae     .no
    inc     dword [power]
    mov     rdi, [first]
    mov     byte [rdi], '1'
    inc     rdi
    mov     [last], rdi
    stc
    ret
.no:
    clc
    ret

; pick_unit: multiply [den] by the base until the quotient is below that, and
; count in [power]
pick_unit:
    push    rbx
    mov     ebx, 1000
    cmp     byte [to_kind], U_SI
    je      .next
    mov     ebx, 1024
.next:
    cmp     dword [power], MAX_POWER
    jae     .out
    mov     rsi, den
    mov     rdi, remainder
    mov     ecx, Q
    rep     movsq
    mov     rdi, remainder
    mov     ecx, ebx
    call    multiply
    jc      .out                        ;larger than any number
    mov     rdi, num
    mov     rsi, remainder
    call    below
    jc      .out
    mov     rdi, den
    mov     ecx, ebx
    call    multiply
    inc     dword [power]
    jmp     .next
.out:
    pop     rbx
    ret

; divide: [first] to [last] = [num] / [den] with ecx digits after the point,
; rounded as --round says. CF set when it is too large.
divide:
    push    rbx
    push    r12
    push    r13
    mov     r12d, ecx
    mov     qword [remainder], 0
    mov     qword [remainder + 8], 0
    mov     qword [remainder + 16], 0
    mov     qword [remainder + 24], 0
    xor     r13d, r13d                  ;quotient
    mov     ebx, Q*64
.bit:
    add     r13, r13
    jc      .out
    shl     qword [num], 1
    rcl     qword [num + 8], 1
    rcl     qword [num + 16], 1
    rcl     qword [num + 24], 1
    rcl     qword [remainder], 1
    rcl     qword [remainder + 8], 1
    rcl     qword [remainder + 16], 1
    rcl     qword [remainder + 24], 1
    mov     rdi, remainder
    mov     rsi, den
    call    below
    jc      .less
    call    subtract
    inc     r13
.less:
    dec     ebx
    jnz     .bit
    mov     rax, r13
    call    fmt_uint
    mov     rdi, digits + 1             ;room for a carry
    mov     [first], rdi
    mov     rcx, rdx
    rep     movsb
    mov     rbx, rdi
    test    r12d, r12d
    jz      .round
    mov     byte [rbx], '.'
    inc     rbx
.place:
    mov     rdi, remainder
    mov     ecx, 10
    call    multiply
    mov     al, '0'
    mov     [rbx], al
.subtract:
    mov     rdi, remainder
    mov     rsi, den
    call    below
    jc      .placed
    call    subtract
    inc     byte [rbx]
    jmp     .subtract
.placed:
    inc     rbx
    dec     r12d
    jnz     .place
.round:
    mov     [last], rbx
    mov     rax, [remainder]
    or      rax, [remainder + 8]
    or      rax, [remainder + 16]
    or      rax, [remainder + 24]
    jz      .exact
    mov     cl, [round]
    mov     dl, [negative]
    cmp     cl, R_FROM_ZERO
    je      .up
    cmp     cl, R_TOWARDS_ZERO
    je      .exact
    cmp     cl, R_NEAREST
    je      .nearest
    cmp     cl, R_DOWN
    je      .down
    xor     dl, 1
.down:                                  ;away from zero for these signs
    test    dl, dl
    jnz     .up
    jmp     .exact
.nearest:
    mov     rdi, remainder
    mov     ecx, 2
    call    multiply
    mov     rsi, den
    call    below
    jc      .exact
.up:
    call    increment
.exact:
    clc
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret

; increment: add one to the last digit of [first] to [last]
increment:
    mov     rdi, [last]
.digit:
    dec     rdi
    cmp     rdi, [first]
    jb      .longer
    cmp     byte [rdi], '.'
    je      .digit
    inc     byte [rdi]
    cmp     byte [rdi], '9'
    jbe     .out
    mov     byte [rdi], '0'
    jmp     .digit
.longer:
    mov     byte [rdi], '1'
    mov     [first], rdi
.out:
    ret

; ---------------------------------------------------------------------------
; print_number: [first] to [last] with everything around it
; ---------------------------------------------------------------------------
print_number:
    push    rbx
    push    r12
    push    r13
    mov     rsi, [before]
    mov     rdx, [before + 8]
    call    literal
    mov     rsi, [first]                ;no "-0"
.zero:
    lodsb
    cmp     al, '0'
    je      .more
    cmp     al, '.'
    jne     .sign
.more:
    cmp     rsi, [last]
    jb      .zero
    mov     byte [negative], 0
.sign:
    mov     rbx, [last]                 ;length without padding
    sub     rbx, [first]
    movzx   eax, byte [negative]
    add     rbx, rax
    mov     r13, [zeros]
    sub     r13, rbx
    jle     .no_zeros
    add     rbx, r13
.no_zeros:
    xor     r12d, r12d                  ;characters of the unit
    cmp     dword [power], 0
    je      .suffix
    inc     r12d
    cmp     byte [to_kind], U_IEC_I
    jne     .suffix
    inc     r12d
.suffix:
    add     rbx, r12
    add     rbx, [suffix_len]
    mov     rax, [padding]
    test    rax, rax
    cmovz   rax, [minimum]
    test    rax, rax
    js      .number
    sub     rax, rbx
    mov     rbx, rax
    call    blanks
    xor     ebx, ebx
.number:
    cmp     byte [negative], 0
    je      .leading
    mov     al, '-'
    call    out_byte
.leading:
    dec     r13
    js      .digits
    mov     al, '0'
    call    out_byte
    jmp     .leading
.digits:
    mov     rsi, [first]
    mov     rdx, [last]
    sub     rdx, rsi
    call    out_buf
    test    r12d, r12d
    jz      .plain
    mov     eax, [power]
    mov     al, [units + rax - 1]
    call    out_byte
    cmp     r12d, 2
    jb      .plain
    mov     al, 'i'
    call    out_byte
.plain:
    mov     rdx, [suffix_len]
    mov     rsi, [suffix]
    call    out_buf
    mov     rax, [padding]
    test    rax, rax
    jns     .after
    neg     rax
    sub     rax, rbx
    mov     rbx, rax
    call    blanks
.after:
    mov     rsi, [after]
    mov     rdx, [after + 8]
    call    literal
    pop     r13
    pop     r12
    pop     rbx
    ret

; blanks: print rbx spaces, none when that is negative
blanks:
    dec     rbx
    js      .out
    mov     al, ' '
    call    out_byte
    jmp     blanks
.out:
    ret

; literal: print the rdx bytes of the format at rsi, where %% is a percent sign
literal:
    push    rbx
    push    r12
    mov     rbx, rsi
    lea     r12, [rsi + rdx]
.byte:
    cmp     rbx, r12
    jae     .out
    mov     al, [rbx]
    inc     rbx
    cmp     al, '%'
    jne     .print
    inc     rbx
.print:
    call    out_byte
    jmp     .byte
.out:
    pop     r12
    pop     rbx
    ret
