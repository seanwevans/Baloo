; src/od.asm -- od(1): dump files in octal and other formats.
; Usage: od [-abcdefhiloswxBDFHILOX] [-A BASE] [-t TYPE...] [-j SKIP] [-N COUNT]
;           [-w[WIDTH]] [-S LENGTH] [--endian=big|little] [FILE...]
;        od [-abc...] [FILE] [+]OFFSET[.][b]
;   -A  base of the offsets: d, o, x, or n for none
;   -t  a, c, or one of d, o, u, x with a size of 1, 2, 4, 8 (or C, S, I, L),
;       or f with a size of 4, 8, 16 (or F, D, L); a z after it adds the
;       printable characters at the end of the line
;   -j  skip so many bytes, -N  dump at most so many
;   -S  show only strings of at least LENGTH characters that end in a zero
;   -v  print repeated lines instead of a "*"
;   -w  bytes on a line (default 16; 32 without WIDTH)
;   --endian  the order of the bytes in a number
; The other letters are short for a type. They are in the table below.
; OFFSET is octal, or decimal with a "." or hexadecimal after "0x"; "b" stands
; for blocks of 512 bytes. This form needs the "+" when there is no FILE.
; Long options: --address-radix, --format, --skip-bytes, --read-bytes,
; --strings, --output-duplicates and --width.

    %include "include/sysdefs.inc"

    %define PROG "od"

    %include "include/util.inc"
    %include "include/permute.inc"
    %include "include/longopts.inc"
    %include "include/floattext.inc"

    %define BUFFER_SIZE 65536
    %define WIDTH_MAX (1 << 20)
    %define SPEC_MAX 64
    %define SP_KIND 0
    %define SP_BYTES 8
    %define SP_WIDTH 16                 ;digits in a field
    %define SP_TAIL 24                  ;print the characters as well
    %define SP_SIZE 32

section .bss
    buffer      resb BUFFER_SIZE
    block       resb WIDTH_MAX + 16
    previous    resb WIDTH_MAX + 16
    specs       resb SPEC_MAX * SP_SIZE
    spec_count  resq 1
    width       resq 1
    line_width  resq 1                  ;columns the widest type needs
    fields      resq 1                  ;on a full line, for the current type
    pad_left    resq 1
    offset      resq 1
    skip        resq 1
    limit       resq 1
    in_fd       resq 1                  ;-1 between files
    in_name     resq 1
    in_pos      resq 1
    in_end      resq 1
    text        resb 32
    swapped     resb 16                 ;an item in the order of the machine
    shortest    resq 1                  ;length for -S
    string      resq 1
    string_size resq 1
    base        resb 1
    verbose     resb 1
    starred     resb 1
    have_prev   resb 1
    status      resb 1
    any_file    resb 1
    strings     resb 1                  ;-S
    big         resb 1
    opened      resb 1                  ;at least one file
    modern      resb 1                  ;an option that rules out OFFSET

section .rodata
    optstring   db "A:aBbcDdeFfHhIij:LlN:OoS:st:vwXx", 1, ":", 0
    longnames   db "address-radix", 0, "A", "format", 0, "t"
    db "skip-bytes", 0, "j", "read-bytes", 0, "N", "output-duplicates", 0, "v"
    db "endian", 0, 1, 0
    s_width     db "--width", 0
    s_strings   db "--strings", 0
    s_w         db "-w", 0
    s_S         db "-S3", 0
    s_big       db "big", 0
    s_little    db "little", 0
    m_warning   db "od: warning: invalid width ", 0
    m_using     db "; using ", 0
    m_instead   db " instead", 10, 0
    dash        db "-", 0
; option letter, then the type it stands for
    shorthand   db "a", "a", 1, "b", "o", 1, "c", "c", 1, "d", "u", 2
    db "o", "o", 2, "s", "d", 2, "x", "x", 2, "h", "x", 2
    db "i", "d", 4, "l", "d", 8, "f", "f", 4, "e", "f", 8, "F", "f", 8
    db "B", "o", 2, "O", "o", 4, "D", "u", 4, "H", "x", 4, "X", "x", 4
    db "I", "d", 8, "L", "d", 8, 0
; field widths for sizes 1, 2, 4, 8 and 16
    widths      db "o", 3, 6, 11, 22, 0, "d", 4, 6, 11, 20, 0
    db "u", 3, 5, 10, 20, 0, "x", 2, 4, 8, 16, 0, "f", 0, 0, 15, 24, 29, 0
    names       db "nulsohstxetxeotenqackbel bs ht nl vt ff cr so si"
    db "dledc1dc2dc3dc4naksynetbcan emsubesc fs gs rs us sp"
    escapes     db "0", 0, "a", 7, "b", 8, "f", 12, "n", 10, "r", 13, "t", 9
    db "v", 11, 0, 0
    digits      db "0123456789abcdef"

section .text
global _start

_start:
    args_init
    mov     byte [base], 'o'
    mov     qword [width], 16
    mov     qword [limit], -1
    mov     qword [in_fd], -1
    call    optional_values
    mov     rdi, optstring
    mov     rsi, longnames
    xor     edx, edx
    mov     ecx, 1
    call    long_args
.options:
    mov     rdi, optstring
    call    getopt_any
    test    al, al
    jz      .parsed
    mov     rdi, [opt_arg]
    cmp     al, '?'
    je      .usage
    mov     rsi, shorthand
.short:
    cmp     byte [rsi], 0
    je      .not_short
    cmp     al, [rsi]
    je      .shorted
    add     rsi, 3
    jmp     .short
.shorted:
    movzx   eax, byte [rsi + 1]
    movzx   edx, byte [rsi + 2]
    call    add_spec
    jmp     .options
.not_short:
    cmp     al, 1
    je      .endian
    mov     byte [modern], 1
    cmp     al, 'A'
    je      .base
    cmp     al, 'S'
    je      .strings
    cmp     al, 'j'
    je      .skip
    cmp     al, 'N'
    je      .limit
    cmp     al, 't'
    je      .types
    cmp     al, 'v'
    je      .verbose
.width:
    mov     qword [width], 32
    mov     rdi, [opt_pos]              ;the argument is optional, so attached
    test    rdi, rdi
    jz      .options
    mov     qword [opt_pos], 0
    call    parse_uint
    jc      .badnum
    test    rax, rax
    jz      .badnum
    cmp     rax, WIDTH_MAX
    ja      .badnum
    mov     [width], rax
    jmp     .options
.strings:
    call    parse_size
    jc      .badnum
    mov     [shortest], rax
    mov     byte [strings], 1
    jmp     .options
.endian:
    mov     rsi, s_big
    call    begins
    sete    [big]
    je      .options
    mov     rsi, s_little
    call    begins
    je      .options
    die     1, "the order of bytes must be big or little"
.base:
    mov     al, [rdi]
    cmp     byte [rdi + 1], 0
    jne     .badbase
    mov     [base], al
    cmp     al, 'd'
    je      .options
    cmp     al, 'o'
    je      .options
    cmp     al, 'x'
    je      .options
    cmp     al, 'n'
    je      .options
.badbase:
    die     1, "invalid offset base, should be one of d, o, x and n"
.skip:
    call    parse_size
    jc      .badnum
    mov     [skip], rax
    jmp     .options
.limit:
    call    parse_size
    jc      .badnum
    mov     [limit], rax
    jmp     .options
.types:
    call    parse_types
    jmp     .options
.verbose:
    mov     byte [verbose], 1
    jmp     .options
.parsed:
    cmp     byte [modern], 0
    jne     .offset_done
    call    old_offset
.offset_done:
    cmp     byte [strings], 0
    je      .check_types
    cmp     qword [spec_count], 0
    jne     .strings_types
.check_types:
    cmp     qword [spec_count], 0
    jne     .check_width
    mov     eax, 'o'
    mov     edx, 2
    call    add_spec
.check_width:                           ;a multiple of all sizes
    mov     rbx, specs
    mov     r12, [spec_count]
    mov     r13d, 1                     ;the largest
.size:
    mov     rax, [rbx + SP_BYTES]
    cmp     r13, rax
    cmovb   r13, rax
    add     rbx, SP_SIZE
    dec     r12
    jnz     .size
    mov     rax, [width]
    lea     rcx, [r13 - 1]
    test    rax, rcx
    jz      .measure
    mov     rsi, m_warning
    call    err_str
    mov     rax, [width]
    call    err_uint
    mov     [width], r13
    mov     rsi, m_using
    call    err_str
    mov     rax, r13
    call    err_uint
    mov     rsi, m_instead
    call    err_str
.measure:                               ;the widest type sets the line width
    mov     rbx, specs
    mov     r12, [spec_count]
.widest:
    mov     rax, [width]
    xor     edx, edx
    div     qword [rbx + SP_BYTES]
    mov     rcx, [rbx + SP_WIDTH]
    inc     rcx
    imul    rax, rcx
    cmp     rax, [line_width]
    jbe     .narrower
    mov     [line_width], rax
.narrower:
    add     rbx, SP_SIZE
    dec     r12
    jnz     .widest

    mov     r12, [skip]
    mov     [offset], r12
.skipping:
    test    r12, r12
    jz      .line
    call    get_byte
    jc      .past_end
    dec     r12
    jmp     .skipping
.line:
    cmp     byte [strings], 0
    je      .line_begin
    call    show_strings
    jmp     .done
.line_begin:
    xor     r12d, r12d                  ;bytes on this line
.fill:
    cmp     r12, [width]
    jae     .filled
    cmp     qword [limit], 0
    je      .filled
    call    get_byte
    jc      .filled
    mov     [block + r12], al
    inc     r12
    dec     qword [limit]
    jmp     .fill
.filled:
    test    r12, r12
    jz      .end
    cmp     byte [verbose], 0
    jne     .print
    cmp     r12, [width]
    jne     .print
    cmp     byte [have_prev], 0
    je      .print
    mov     rsi, block
    mov     rdi, previous
    mov     rcx, r12
    repe    cmpsb
    jne     .print
    cmp     byte [starred], 0
    jne     .advance
    mov     byte [starred], 1
    mov     al, '*'
    call    out_byte
    mov     al, 10
    call    out_byte
    jmp     .advance
.print:
    mov     byte [starred], 0
    mov     qword [block + r12], 0      ;a partial item is filled with zeros
    mov     qword [block + r12 + 8], 0
    call    print_line
    mov     rsi, block
    mov     rdi, previous
    mov     rcx, [width]
    rep     movsb
    mov     byte [have_prev], 1
.advance:
    add     [offset], r12
    jmp     .line
.end:
    cmp     byte [base], 'n'
    je      .done
    cmp     byte [opened], 0            ;-N 0 does not even look
    jne     .last
    cmp     byte [any_file], 0
    jne     .done
.last:
    call    print_offset
    mov     al, 10
    call    out_byte
.done:
    movzx   edi, byte [status]
    jmp     finish_rdi

.strings_types:
    die     1, "-S prints strings: it cannot be used with a type"
.past_end:
    cmp     byte [opened], 0            ;there was no file at all
    je      .done
    die     1, "cannot skip past end of combined input"
.badnum:
    die     1, "invalid number"
.usage:
    usage   1, "od [-abcdefhilosxv] [-A BASE] [-t TYPE] [-j SKIP] [-N COUNT] [-w[N]] [-S N] [FILE...]"

; err_uint: rax to standard error
err_uint:
    call    fmt_uint
    mov     edi, STDERR_FILENO
    jmp     write_all

; optional_values: change --width and --strings to -w and -S, as only those can
; be without a value
optional_values:
    push    rbx
    mov     rbx, [opt_argv]
.next:
    add     rbx, 8
    mov     rdi, [rbx]
    test    rdi, rdi
    jz      .out
    cmp     word [rdi], "--"
    jne     .next
    cmp     byte [rdi + 2], 0
    je      .out
    mov     rsi, s_width
    mov     rdx, s_w
    call    .try
    mov     rdi, [rbx]
    mov     rsi, s_strings
    mov     rdx, s_S
    call    .try
    jmp     .next
.out:
    pop     rbx
    ret
.try:                                   ;is rdi the start of rsi? Then use rdx
    lea     r8, [rdi + 3]               ;at least a letter
.char:
    mov     al, [rdi]
    cmp     al, '='
    je      .value
    test    al, al
    jz      .no_value
    cmp     al, [rsi]
    jne     .tried
    inc     rdi
    inc     rsi
    jmp     .char
.no_value:
    cmp     rdi, r8
    jb      .tried
    mov     [rbx], rdx
    ret
.value:
    cmp     rdi, r8
    jb      .tried
    mov     al, [rdx + 1]
    mov     [rdi], al
    mov     byte [rdi - 1], '-'
    dec     rdi
    mov     [rbx], rdi
.tried:
    ret

; begins: ZF set when rdi is the beginning of rsi, or all of it
begins:
    cmp     byte [rdi], 1               ;ZF clear when it is empty
    jb      .out
    xor     ecx, ecx
.next:
    mov     al, [rdi + rcx]
    test    al, al
    jz      .out
    cmp     al, [rsi + rcx]
    jne     .out
    inc     ecx
    jmp     .next
.out:
    ret

; old_offset: use the last operand as an offset, if it looks like one
old_offset:
    push    rbx
    mov     rax, [opt_argc]
    mov     rcx, rax
    sub     rcx, [opt_idx]
    jz      .out
    cmp     rcx, 2
    ja      .out
    mov     rbx, [opt_argv]
    lea     rbx, [rbx + rax*8 - 8]
    mov     rdi, [rbx]
    mov     al, [rdi]
    cmp     al, '+'
    je      .parse
    cmp     rcx, 2
    jne     .out
    sub     al, '0'
    cmp     al, 9
    ja      .out
    dec     rdi
.parse:
    inc     rdi
    call    parse_offset
    jc      .out
    mov     [skip], rax
    dec     qword [opt_argc]
    mov     qword [rbx], 0
.out:
    pop     rbx
    ret

; parse_offset: rax = the offset rdi, CF set when it is not one
parse_offset:
    mov     r8d, 8
    mov     rsi, rdi
.look:
    mov     al, [rsi]
    inc     rsi
    cmp     al, '.'
    je      .decimal
    test    al, al
    jnz     .look
    cmp     byte [rdi], '0'
    jne     .digits
    mov     al, [rdi + 1]
    or      al, 0x20
    cmp     al, 'x'
    jne     .digits
    add     rdi, 2
    mov     r8d, 16
    jmp     .digits
.decimal:
    mov     r8d, 10
.digits:
    xor     eax, eax
    xor     r9d, r9d
.next:
    movzx   ecx, byte [rdi]
    sub     ecx, '0'
    cmp     ecx, 9
    jbe     .digit
    movzx   ecx, byte [rdi]
    or      ecx, 0x20
    sub     ecx, 'a' - 10
    cmp     ecx, 10
    jb      .suffix
.digit:
    cmp     ecx, r8d
    jae     .suffix
    mul     r8
    jo      .bad
    add     rax, rcx
    jc      .bad
    inc     r9d
    inc     rdi
    jmp     .next
.suffix:
    test    r9d, r9d
    jz      .bad
    cmp     byte [rdi], '.'
    jne     .blocks
    inc     rdi
.blocks:
    mov     cl, [rdi]
    or      cl, 0x20
    cmp     cl, 'b'
    jne     .end
    inc     rdi
    mov     rcx, rax
    shr     rcx, 55
    jnz     .bad
    shl     rax, 9
.end:
    cmp     byte [rdi], 0
    jne     .bad
    clc
    ret
.bad:
    stc
    ret

; show_strings: what -S asks for. rbx = length so far, r12 = address, r13 = the
; end that -N sets
show_strings:
    push    rbx
    push    r12
    push    r13
    mov     r12, [offset]
    mov     r13, -1
    cmp     qword [limit], -1
    je      .no_limit
    mov     r13, r12
    add     r13, [limit]
.no_limit:
    mov     rdi, 1 << 16
    mov     [string_size], rdi
    call    xalloc
    mov     [string], rax
.next:
    xor     ebx, ebx
    cmp     r13, -1
    je      .char
    mov     rax, r13                    ;too little left for one more
    sub     rax, r12
    cmp     rax, [shortest]
    jbe     .out
.char:
    cmp     rbx, [shortest]
    jb      .get
    cmp     r12, r13
    jae     .show
.get:
    call    get_byte
    jc      .out
    inc     r12
    cmp     rbx, [shortest]
    jb      .printable
    test    al, al
    jz      .show
.printable:
    lea     ecx, [rax - 32]
    cmp     cl, 94
    ja      .next
    cmp     rbx, [string_size]
    jae     .grow
.store:
    mov     rcx, [string]
    mov     [rcx + rbx], al
    inc     rbx
    jmp     .char
.grow:
    push    rax
    mov     rdi, [string_size]
    add     rdi, rdi
    call    xalloc
    mov     rdi, rax
    mov     rsi, [string]
    mov     rcx, [string_size]
    add     [string_size], rcx
    mov     [string], rax
    rep     movsb
    pop     rax
    jmp     .store
.show:
    mov     rax, r12
    sub     rax, rbx
    dec     rax
    mov     [offset], rax
    cmp     byte [base], 'n'
    je      .text
    call    print_offset
    mov     al, ' '
    call    out_byte
.text:
    mov     rsi, [string]
    mov     rdx, rbx
    call    out_buf
    mov     al, 10
    call    out_byte
    jmp     .next
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret

; parse_size: rdi = decimal, 0octal or 0xhex, with b (512), K, M and so on, KB
; (1000) or KiB after it -> rax, CF set when it is not one
parse_size:
    xor     eax, eax
    mov     r8d, 10
    cmp     byte [rdi], '0'
    jne     .digits
    mov     r8d, 8
    mov     cl, [rdi + 1]
    or      cl, 0x20
    cmp     cl, 'x'
    jne     .digits
    mov     r8d, 16
    add     rdi, 2
.digits:
    xor     r9d, r9d
.next:
    movzx   ecx, byte [rdi]
    sub     ecx, '0'
    cmp     ecx, 9
    jbe     .digit
    movzx   ecx, byte [rdi]
    or      ecx, 0x20
    sub     ecx, 'a' - 10
    cmp     ecx, 10
    jb      .suffix
.digit:
    cmp     ecx, r8d
    jae     .suffix
    mul     r8
    jo      .bad
    add     rax, rcx
    jc      .bad
    inc     r9d
    inc     rdi
    jmp     .next
.suffix:
    test    r9d, r9d
    jz      .bad
    mov     cl, [rdi]
    test    cl, cl
    jz      .ok
    cmp     word [rdi], "b"
    jne     .units
    mov     ecx, 512
    mul     rcx
    jno     .ok
    jmp     .bad
.units:
    or      cl, 0x20
    mov     rsi, .letters
    xor     edx, edx
.unit:                                  ;edx = how many times 1024
    inc     edx
    cmp     byte [rsi], 0
    je      .bad
    inc     rsi
    cmp     cl, [rsi - 1]
    jne     .unit
    mov     r8d, 1024
    mov     ecx, [rdi + 1]
    test    cl, cl
    jz      .multiply
    cmp     cx, "B"
    je      .thousands
    and     ecx, 0xFFFFFF
    cmp     ecx, "iB"
    je      .multiply
    jmp     .bad
.thousands:
    mov     r8d, 1000
.multiply:
    mov     r9d, edx
.multiply_next:
    mul     r8
    jo      .bad
    dec     r9d
    jnz     .multiply_next
    jmp     .ok
.letters:
    db "kmgtpe", 0
.ok:
    clc
    ret
.bad:
    stc
    ret

; parse_types: add every type in the -t argument at rdi
parse_types:
    push    rbx
    mov     rbx, rdi
.type:
    movzx   eax, byte [rbx]
    test    al, al
    jz      .out
    inc     rbx
    mov     edx, 1
    cmp     al, 'a'
    je      .add
    cmp     al, 'c'
    je      .add
    cmp     al, 'd'
    je      .size
    cmp     al, 'o'
    je      .size
    cmp     al, 'u'
    je      .size
    cmp     al, 'f'
    je      .float
    cmp     al, 'x'
    jne     .bad
.size:
    mov     edx, 4
    movzx   ecx, byte [rbx]
    cmp     cl, 'C'
    je      .size1
    cmp     cl, 'S'
    je      .size2
    cmp     cl, 'I'
    je      .sized
    cmp     cl, 'L'
    je      .size8
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .add                        ;no size: an int
    cmp     ecx, 1
    je      .size1
    cmp     ecx, 2
    je      .size2
    cmp     ecx, 4
    je      .sized
    cmp     ecx, 8
    jne     .bad
    jmp     .size8
.float:
    mov     edx, 8
    movzx   ecx, byte [rbx]
    cmp     cl, 'F'
    je      .size4
    cmp     cl, 'D'
    je      .sized
    cmp     cl, 'L'
    je      .size16
    cmp     cl, '4'
    je      .size4
    cmp     cl, '8'
    je      .sized
    cmp     word [rbx], "16"
    je      .digits16
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .add                        ;no size: a double
    jmp     .bad
.digits16:
    inc     rbx
.size16:
    mov     edx, 16
    jmp     .sized
.size4:
    mov     edx, 4
    jmp     .sized
.size8:
    mov     edx, 8
    jmp     .sized
.size1:
    mov     edx, 1
    jmp     .sized
.size2:
    mov     edx, 2
.sized:
    inc     rbx
    movzx   ecx, byte [rbx]             ;nothing like "x16"
    sub     ecx, '0'
    cmp     ecx, 9
    jbe     .bad
.add:
    call    add_spec
    cmp     byte [rbx], 'z'
    jne     .type
    inc     rbx
    mov     qword [rsi + SP_TAIL], 1
    jmp     .type
.out:
    pop     rbx
    ret
.bad:
    die     1, "invalid type string"

; add_spec: al = kind, edx = size -> rsi = the new entry
add_spec:
    mov     rsi, [spec_count]
    cmp     rsi, SPEC_MAX
    jae     .full
    inc     qword [spec_count]
    shl     rsi, 5
    add     rsi, specs
    movzx   eax, al
    mov     [rsi + SP_KIND], rax
    mov     [rsi + SP_BYTES], rdx
    mov     qword [rsi + SP_WIDTH], 3
    bsf     ecx, edx                    ;index of the size
    mov     rdi, widths
.find:
    cmp     byte [rdi], 0
    je      .out
    cmp     al, [rdi]
    je      .found
    add     rdi, 6
    jmp     .find
.found:
    movzx   eax, byte [rdi + rcx + 1]
    mov     [rsi + SP_WIDTH], rax
.out:
    ret
.full:
    die     1, "too many types"

; get_byte: next byte of all the files together -> al, CF set at the end
get_byte:
    mov     rcx, [in_pos]
    cmp     rcx, [in_end]
    jae     .refill
.take:
    mov     al, [buffer + rcx]
    inc     qword [in_pos]
    clc
    ret
.refill:
    cmp     qword [in_fd], 0
    jl      .open
.read:
    mov     edx, BUFFER_SIZE
    cmp     qword [skip], 0             ;do not take more than -N asks for
    jne     .full
    cmp     rdx, [limit]
    jbe     .full
    mov     rdx, [limit]
.full:
    xor     eax, eax
    mov     rdi, [in_fd]
    mov     rsi, buffer
    syscall
    cmp     rax, -EINTR
    je      .read
    test    rax, rax
    js      .error
    jz      .close
    mov     [in_end], rax
    mov     qword [in_pos], 0
    xor     ecx, ecx
    jmp     .take
.error:
    mov     rdi, [in_name]
    call    warn_errno
    mov     byte [status], 1
.close:
    mov     rdi, [in_fd]
    call    close_in
    mov     qword [in_fd], -1
.open:
    call    next_arg
    test    rax, rax
    jnz     .named
    cmp     byte [any_file], 0
    jne     .end
    mov     rax, dash
.named:
    mov     byte [any_file], 1
    mov     [in_name], rax
    mov     rdi, rax
    call    open_in
    jc      .missing
    mov     [in_fd], rax
    mov     byte [opened], 1
    jmp     .read
.missing:
    mov     byte [status], 1
    jmp     .open
.end:
    stc
    ret

; print_offset: write [offset] in the chosen base
print_offset:
    mov     rax, [offset]
    mov     r8d, 7
    mov     ecx, 8
    cmp     byte [base], 'o'
    je      .based
    mov     ecx, 10
    cmp     byte [base], 'd'
    je      .based
    mov     ecx, 16
    dec     r8d
.based:
    call    to_digits
    jmp     out_buf

; to_digits: rax in base ecx, at least r8 digits -> rsi, rdx
to_digits:
    mov     rsi, text + 32
.digit:
    xor     edx, edx
    div     rcx
    mov     dl, [digits + rdx]
    dec     rsi
    mov     [rsi], dl
    dec     r8
    jg      .digit
    test    rax, rax
    jnz     .digit
    mov     rdx, text + 32
    sub     rdx, rsi
    ret

; print_line: the r12 bytes in block, once for each type
print_line:
    push    rbx
    push    r13
    push    r14
    push    r15
    push    rbp
    xor     ebp, ebp                    ;type index
.type:
    mov     rbx, rbp
    shl     rbx, 5
    add     rbx, specs
    cmp     byte [base], 'n'
    je      .fields
    test    ebp, ebp
    jnz     .indent
    call    print_offset
    jmp     .fields
.indent:                                ;line the other types up under the first
    mov     r13d, 7
    cmp     byte [base], 'x'
    jne     .blank
    dec     r13d
.blank:
    mov     al, ' '
    call    out_byte
    dec     r13d
    jnz     .blank
.fields:
    mov     rax, [width]
    xor     edx, edx
    div     qword [rbx + SP_BYTES]
    mov     [fields], rax
    mov     r14, rax                    ;fields left on a full line
    mov     rcx, [rbx + SP_WIDTH]
    inc     rcx
    imul    rax, rcx
    mov     rcx, [line_width]
    sub     rcx, rax
    mov     [pad_left], rcx
    mov     r15, rcx                    ;padding not used yet
    xor     r13d, r13d                  ;position in block
.field:
    cmp     r13, r12
    jae     .tail
    call    next_width
    push    rdx
    call    format_field                ;rsi, rdx = text
    pop     r8
    sub     r8, rdx                     ;one blank, then right-justified
    inc     r8
    push    rsi
    push    rdx
    call    out_blanks
    pop     rdx
    pop     rsi
    call    out_buf
    add     r13, [rbx + SP_BYTES]
    jmp     .field
.tail:
    cmp     qword [rbx + SP_TAIL], 0
    je      .end
.absent:                                ;fill in for the missing fields
    test    r14, r14
    jz      .open
    call    next_width
    lea     r8, [rdx + 1]
    call    out_blanks
    jmp     .absent
.open:
    mov     r8d, 2
    call    out_blanks
    mov     al, '>'
    call    out_byte
    xor     r13d, r13d
.char:
    mov     al, [block + r13]
    lea     ecx, [rax - 32]
    cmp     cl, 94
    jbe     .shown
    mov     al, '.'
.shown:
    call    out_byte
    inc     r13
    cmp     r13, r12
    jb      .char
    mov     al, '<'
    call    out_byte
.end:
    mov     al, 10
    call    out_byte
    inc     ebp
    cmp     rbp, [spec_count]
    jb      .type
    pop     rbp
    pop     r15
    pop     r14
    pop     r13
    pop     rbx
    ret

; next_width: take a field off r14 -> rdx = its width, with its share of the
; padding that is left in r15
next_width:
    dec     r14
    mov     rax, [pad_left]
    mul     r14
    div     qword [fields]
    mov     rdx, r15
    sub     rdx, rax
    mov     r15, rax
    add     rdx, [rbx + SP_WIDTH]
    ret

; out_blanks: write r8 blanks
out_blanks:
    push    r13
    mov     r13, r8
.blank:
    test    r13, r13
    jle     .out
    mov     al, ' '
    call    out_byte
    dec     r13
    jmp     .blank
.out:
    pop     r13
    ret

; format_field: the item at block + r13, as type rbx says -> rsi, rdx
format_field:
    lea     rdi, [block + r13]
    mov     rcx, [rbx + SP_BYTES]
    cmp     byte [big], 0
    je      .order
    lea     rsi, [rdi + rcx]
    mov     rdi, swapped
    mov     edx, ecx
.swap:
    dec     rsi
    mov     al, [rsi]
    stosb
    dec     edx
    jnz     .swap
    mov     rdi, swapped
.order:
    cmp     qword [rbx + SP_KIND], 'f'
    je      float_text
    mov     rax, [rdi]
    cmp     ecx, 8
    je      .loaded
    shl     ecx, 3
    mov     edx, 1
    shl     rdx, cl
    dec     rdx
    and     rax, rdx
.loaded:
    mov     r8, [rbx + SP_WIDTH]
    mov     r9, [rbx + SP_KIND]
    mov     ecx, 8
    cmp     r9b, 'o'
    je      to_digits
    mov     ecx, 16
    cmp     r9b, 'x'
    je      to_digits
    xor     r8d, r8d
    mov     ecx, 10
    cmp     r9b, 'u'
    je      to_digits
    cmp     r9b, 'a'
    je      .name
    cmp     r9b, 'c'
    je      .char
    mov     rcx, [rbx + SP_BYTES]       ;signed: extend the sign
    shl     ecx, 3
    neg     ecx
    add     ecx, 64
    shl     rax, cl
    sar     rax, cl
    mov     ecx, 10
    test    rax, rax
    jns     to_digits
    neg     rax
    call    to_digits
    dec     rsi
    inc     rdx
    mov     byte [rsi], '-'
    ret
.name:
    and     eax, 0x7F
    cmp     eax, 32
    jbe     .control
    cmp     eax, 127
    jne     .one
    mov     dword [text], "del"
    mov     rsi, text
    mov     edx, 3
    ret
.control:
    lea     rsi, [names + rax + rax*2]
    mov     edx, 3
    ret
.char:
    mov     rsi, escapes
.escape:
    cmp     byte [rsi], 0
    je      .plain
    cmp     al, [rsi + 1]
    je      .escaped
    add     rsi, 2
    jmp     .escape
.escaped:
    mov     al, [rsi]
    mov     byte [text], '\'
    mov     [text + 1], al
    mov     rsi, text
    mov     edx, 2
    ret
.plain:
    lea     ecx, [rax - 32]
    cmp     ecx, 94
    jbe     .one
    mov     ecx, 8
    mov     r8d, 3
    jmp     to_digits
.one:
    mov     [text], al
    mov     rsi, text
    mov     edx, 1
    ret
