; src/od.asm -- od(1): dump files in octal and other formats.
; Usage: od [-abcdosxhilv] [-A BASE] [-t TYPE...] [-j SKIP] [-N COUNT]
;           [-w[WIDTH]] [FILE...]
;   -A  base of the offsets: d, o, x, or n for none
;   -t  a, c, or one of d, o, u, x with a size of 1, 2, 4, 8 (or C, S, I, L);
;       a z after it adds the printable characters at the end of the line
;   -j  skip so many bytes, -N  dump at most so many
;   -v  print repeated lines instead of a "*"
;   -w  bytes on a line (default 16; 32 without WIDTH)
; The rest are short for a type: a, o1, c, u2, o2, d2, x2, x2, d4, d8.
; Floating point types are not supported.

    %include "include/sysdefs.inc"

    %define PROG "od"

    %include "include/util.inc"

    %define BUFFER_SIZE 65536
    %define WIDTH_MAX 4096
    %define SPEC_MAX 64
    %define SP_KIND 0
    %define SP_BYTES 8
    %define SP_WIDTH 16                 ;digits in a field
    %define SP_TAIL 24                  ;print the characters as well
    %define SP_SIZE 32

section .bss
    buffer      resb BUFFER_SIZE
    block       resb WIDTH_MAX + 8
    previous    resb WIDTH_MAX + 8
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
    base        resb 1
    verbose     resb 1
    starred     resb 1
    have_prev   resb 1
    status      resb 1
    any_file    resb 1

section .rodata
    optstring   db "A:abcdhij:lN:ost:vwx", 0
    dash        db "-", 0
; option letter, then the type it stands for
    shorthand   db "a", "a", 1, "b", "o", 1, "c", "c", 1, "d", "u", 2
    db "o", "o", 2, "s", "d", 2, "x", "x", 2, "h", "x", 2
    db "i", "d", 4, "l", "d", 8, 0
; field widths for sizes 1, 2, 4 and 8
    widths      db "o", 3, 6, 11, 22, "d", 4, 6, 11, 20, "u", 3, 5, 10, 20
    db "x", 2, 4, 8, 16, 0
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
.options:
    mov     rdi, optstring
    call    getopt
    test    al, al
    jz      .parsed
    mov     rdi, [opt_arg]
    cmp     al, '?'
    je      .usage
    cmp     al, 'A'
    je      .base
    cmp     al, 'j'
    je      .skip
    cmp     al, 'N'
    je      .limit
    cmp     al, 't'
    je      .types
    cmp     al, 'v'
    je      .verbose
    cmp     al, 'w'
    je      .width
    mov     rsi, shorthand
.short:
    cmp     al, [rsi]
    je      .shorted
    add     rsi, 3
    jmp     .short
.shorted:
    movzx   eax, byte [rsi + 1]
    movzx   edx, byte [rsi + 2]
    call    add_spec
    jmp     .options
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

.parsed:
    cmp     qword [spec_count], 0
    jne     .measure
    mov     eax, 'o'
    mov     edx, 2
    call    add_spec
.measure:                               ;the widest type sets the line width
    mov     rbx, specs
    mov     r12, [spec_count]
.widest:
    mov     rax, [width]
    xor     edx, edx
    div     qword [rbx + SP_BYTES]
    test    rdx, rdx
    jnz     .badwidth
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
    call    print_offset
    mov     al, 10
    call    out_byte
.done:
    movzx   edi, byte [status]
    jmp     finish_rdi

.past_end:
    die     1, "cannot skip past end of combined input"
.badnum:
    die     1, "invalid number"
.badwidth:
    die     1, "the line width is not a multiple of the type's size"
.usage:
    usage   1, "od [-abcdosxhilv] [-A BASE] [-t TYPE] [-j SKIP] [-N COUNT] [-w[N]] [FILE...]"

; parse_size: rdi = decimal, 0octal or 0xhex, with b (512), k, m or g after a
; decimal or octal number -> rax, CF set when it is not one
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
    cmp     byte [rdi + 1], 0
    jne     .bad
    cmp     cl, 'b'
    mov     edx, 9
    je      .shift
    or      cl, 0x20
    mov     edx, 10
    cmp     cl, 'k'
    je      .shift
    mov     edx, 20
    cmp     cl, 'm'
    je      .shift
    mov     edx, 30
    cmp     cl, 'g'
    jne     .bad
.shift:
    mov     ecx, edx
    mov     rdx, rax
    shl     rax, cl
    mov     r8, rax
    shr     r8, cl
    cmp     r8, rdx
    jne     .bad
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
    add     rdi, 5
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
    mov     rax, [block + r13]
    mov     rcx, [rbx + SP_BYTES]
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
