; src/tr.asm -- tr(1): translate, squeeze or delete bytes.
; Usage: tr [-cCst] SET1 SET2       translate, then squeeze with -s
;        tr -d [-cC] SET1           delete
;        tr -s [-cC] SET1           squeeze repeats
;        tr -ds [-cC] SET1 SET2     delete SET1, then squeeze SET2
;   -c, -C  use the complement of SET1
;   -t      cut SET1 to the length of SET2 instead of padding SET2
;
; Sets understand ranges (a-z), classes ([:alpha:] and the rest), equivalence
; classes ([=a=]), repeats in SET2 ([x*3], [x*]), and the escapes \NNN \\ \a \b
; \f \n \r \t \v. Everything works on single bytes, as in the C locale.

    %include "include/sysdefs.inc"

    %define PROG "tr"

    %include "include/util.inc"

    %define SET_CAP 8192                ;expanded sets; only 256 can matter
    %define BUFFER_SIZE 65536

section .bss
    buffer      resb BUFFER_SIZE
    outbuf      resb BUFFER_SIZE
    set1        resb SET_CAP
    set2        resb SET_CAP
    set1_len    resq 1
    set2_len    resq 1
    member      resb 256                ;1 for each byte in SET1 (or not, -c)
    squeeze     resb 256                ;1 for each byte -s applies to
    map         resb 256
    opt_c       resb 1
    opt_d       resb 1
    opt_s       resb 1
    opt_t       resb 1
    is_set2     resb 1

section .rodata
    optstring   db "cCdst", 0

; name, then inclusive ranges, ended by a range that runs backwards
class_table:
    db "alnum:]", 0, "09AZaz", 1, 0
    db "alpha:]", 0, "AZaz", 1, 0
    db "blank:]", 0, 9, 9, 32, 32, 1, 0
    db "cntrl:]", 0, 0, 31, 127, 127, 1, 0
    db "digit:]", 0, "09", 1, 0
    db "graph:]", 0, 33, 126, 1, 0
    db "lower:]", 0, "az", 1, 0
    db "print:]", 0, 32, 126, 1, 0
    db "punct:]", 0, 33, 47, 58, 64, 91, 96, 123, 126, 1, 0
    db "space:]", 0, 9, 13, 32, 32, 1, 0
    db "upper:]", 0, "AZ", 1, 0
    db "xdigit:]", 0, "09AFaf", 1, 0
    db 0

section .text
global _start

_start:
    args_init
.options:
    mov     rdi, optstring
    call    getopt
    test    al, al
    jz      .parsed
    mov     rcx, opt_c
    cmp     al, 'c'
    je      .set
    cmp     al, 'C'
    je      .set
    mov     rcx, opt_d
    cmp     al, 'd'
    je      .set
    mov     rcx, opt_s
    cmp     al, 's'
    je      .set
    mov     rcx, opt_t
    cmp     al, 't'
    jne     .usage
.set:
    mov     byte [rcx], 1
    jmp     .options

.parsed:
    call    next_arg
    test    rax, rax
    jz      .usage
    mov     rsi, rax
    mov     rdi, set1
    call    expand_set
    mov     [set1_len], rax
    call    next_arg
    mov     rbx, rax                    ;SET2, or 0
    test    rax, rax
    jz      .one
    call    next_arg
    test    rax, rax
    jnz     .usage
    cmp     byte [opt_d], 0             ;-d takes a second set only with -s
    je      .two
    cmp     byte [opt_s], 0
    je      .usage
    jmp     .two
.one:
    mov     al, [opt_d]
    cmp     al, [opt_s]                 ;one set: exactly one of -d and -s
    je      .usage
.two:

; membership of SET1, complemented on request
    mov     rsi, set1
    mov     rcx, [set1_len]
    mov     rdi, member
    call    mark
    cmp     byte [opt_c], 0
    je      .marked
    xor     ecx, ecx
    xor     edx, edx
.complement:                            ;SET1 becomes the other bytes, in order
    xor     byte [member + rcx], 1
    jz      .outside
    mov     [set1 + rdx], cl
    inc     edx
.outside:
    inc     ecx
    cmp     ecx, 256
    jb      .complement
    mov     [set1_len], rdx
.marked:

    xor     ecx, ecx
.identity:
    mov     [map + rcx], cl
    inc     ecx
    cmp     ecx, 256
    jb      .identity

    test    rbx, rbx
    jz      .only_set1
    mov     byte [is_set2], 1
    mov     rsi, rbx
    mov     rdi, set2
    call    expand_set
    mov     [set2_len], rax
    cmp     byte [opt_d], 0
    jne     .squeeze_set2

; build the translation table
    mov     rcx, [set1_len]
    mov     rdx, [set2_len]
    test    rdx, rdx
    jnz     .nonempty
    cmp     byte [opt_t], 0
    jne     .squeeze_set2
    test    rcx, rcx
    jz      .squeeze_set2
    die     1, "when not truncating set1, string2 must be non-empty"
.nonempty:
    cmp     rcx, rdx
    jbe     .pair
    cmp     byte [opt_t], 0
    jne     .cut
    mov     al, [set2 + rdx - 1]        ;repeat the last byte of SET2
.pad:
    mov     [set2 + rdx], al
    inc     rdx
    cmp     rdx, rcx
    jb      .pad
    jmp     .pair
.cut:
    mov     rcx, rdx
.pair:
    xor     r8d, r8d
.mapping:
    cmp     r8, rcx
    jae     .squeeze_set2
    movzx   eax, byte [set1 + r8]
    mov     dl, [set2 + r8]
    mov     [map + rax], dl
    inc     r8
    jmp     .mapping
.squeeze_set2:
    cmp     byte [opt_s], 0
    je      .copy
    mov     rsi, set2
    mov     rcx, [set2_len]
    mov     rdi, squeeze
    call    mark
    jmp     .copy
.only_set1:
    cmp     byte [opt_s], 0
    je      .copy
    mov     rsi, member
    mov     rdi, squeeze
    mov     ecx, 256
    rep     movsb

.copy:
    mov     r14d, -1                    ;last byte written
    movzx   r15d, byte [opt_d]
.read:
    xor     eax, eax
    xor     edi, edi
    mov     rsi, buffer
    mov     edx, BUFFER_SIZE
    syscall
    cmp     rax, -EINTR
    je      .read
    test    rax, rax
    jz      .done
    js      .unreadable
    mov     r12, rax
    xor     ebx, ebx
    xor     r13d, r13d                  ;bytes in outbuf
.byte:
    movzx   eax, byte [buffer + rbx]
    test    r15d, r15d
    jz      .translate
    cmp     byte [member + rax], 0
    jne     .skip
.translate:
    movzx   eax, byte [map + rax]
    cmp     eax, r14d
    jne     .emit
    cmp     byte [squeeze + rax], 0
    jne     .skip
.emit:
    mov     r14d, eax
    mov     [outbuf + r13], al
    inc     r13
.skip:
    inc     rbx
    cmp     rbx, r12
    jb      .byte
    mov     edi, STDOUT_FILENO
    mov     rsi, outbuf
    mov     rdx, r13
    call    write_all
    jnc     .read
    jmp     out_failed
.unreadable:
    xor     edi, edi
    call    warn_errno
    finish  1
.done:
    finish  0
.usage:
    usage   1, "tr [-cdst] SET1 [SET2]"

; mark: set rdi[b] for each of the rcx bytes b at rsi
mark:
    test    rcx, rcx
    jz      .out
    movzx   eax, byte [rsi]
    mov     byte [rdi + rax], 1
    inc     rsi
    dec     rcx
    jmp     mark
.out:
    ret

; get_char: take one possibly escaped byte from rsi -> al
get_char:
    movzx   eax, byte [rsi]
    inc     rsi
    cmp     al, '\'
    jne     .out
    movzx   ecx, byte [rsi]
    test    cl, cl                      ;a lone backslash at the end is itself
    jz      .out
    inc     rsi
    mov     edx, ecx
    sub     edx, '0'
    cmp     edx, 7
    jbe     .octal
    mov     al, 7
    cmp     cl, 'a'
    je      .out
    mov     al, 8
    cmp     cl, 'b'
    je      .out
    mov     al, 12
    cmp     cl, 'f'
    je      .out
    mov     al, 10
    cmp     cl, 'n'
    je      .out
    mov     al, 13
    cmp     cl, 'r'
    je      .out
    mov     al, 9
    cmp     cl, 't'
    je      .out
    mov     al, 11
    cmp     cl, 'v'
    je      .out
    mov     al, cl
.out:
    ret
.octal:
    mov     eax, edx
    mov     r8d, 2                      ;up to two more digits
.digit:
    movzx   ecx, byte [rsi]
    sub     ecx, '0'
    cmp     ecx, 7
    ja      .out
    lea     edx, [rcx + rax*8]
    cmp     edx, 255
    ja      .out
    mov     eax, edx
    inc     rsi
    dec     r8d
    jnz     .digit
    ret

; expand_set: write out the set at rsi to rdi -> rax = its length
expand_set:
    push    rbx
    push    r12
    push    r13
    mov     rbx, rdi                    ;start
    xor     r12d, r12d                  ;length so far
.next:
    mov     al, [rsi]
    test    al, al
    jz      .done
    cmp     al, '['
    jne     .plain
    cmp     byte [rsi + 1], ':'
    je      .class
    cmp     byte [rsi + 1], '='
    je      .equiv
    cmp     byte [is_set2], 0
    je      .plain
    mov     r13, rsi                    ;"[c*N]"?
    inc     rsi
    cmp     byte [rsi], 0
    je      .not_repeat
    call    get_char
    cmp     byte [rsi], '*'
    jne     .not_repeat
    inc     rsi
    mov     r8d, 10
    cmp     byte [rsi], '0'
    jne     .radix
    mov     r8d, 8
.radix:
    xor     edx, edx
.count:
    movzx   ecx, byte [rsi]
    cmp     cl, ']'
    je      .repeat
    sub     ecx, '0'
    cmp     ecx, r8d
    jae     .not_repeat
    imul    edx, r8d
    add     edx, ecx
    cmp     edx, 256
    jbe     .small
    mov     edx, 256                    ;more can make no difference
.small:
    inc     rsi
    jmp     .count
.repeat:
    inc     rsi
    test    edx, edx
    jnz     .fill
    mov     rdx, [set1_len]             ;"[c*]": as many as SET1 still needs
    sub     rdx, r12
    push    rsi                         ;less what follows it in SET2
    mov     r9b, al
    xor     ecx, ecx
.tail:
    cmp     byte [rsi], 0
    je      .tailed
    push    rcx
    push    rdx
    call    get_char
    pop     rdx
    pop     rcx
    inc     ecx
    jmp     .tail
.tailed:
    pop     rsi
    mov     al, r9b
    sub     rdx, rcx
    jle     .next
.fill:
    call    .put
    dec     rdx
    jnz     .fill
    jmp     .next
.not_repeat:
    mov     rsi, r13

.plain:
    call    get_char
    cmp     byte [rsi], '-'
    jne     .single
    cmp     byte [rsi + 1], 0
    je      .single
    inc     rsi
    movzx   r13d, al
    call    get_char
    movzx   ecx, al
    cmp     ecx, r13d
    jb      .backwards
    mov     edx, ecx
.range:
    mov     eax, r13d
    call    .put
    inc     r13d
    cmp     r13d, edx
    jbe     .range
    jmp     .next
.single:
    call    .put
    jmp     .next
.equiv:                                 ;"[=c=]"
    mov     r13, rsi
    add     rsi, 2
    cmp     byte [rsi], 0
    je      .as_is
    call    get_char
    cmp     word [rsi], "=]"
    jne     .as_is
    add     rsi, 2
    jmp     .single
.as_is:
    mov     rsi, r13
    jmp     .plain

.class:
    add     rsi, 2
    mov     r13, class_table
.try:
    cmp     byte [r13], 0
    je      .unknown
    xor     ecx, ecx
.cmp:
    mov     al, [r13 + rcx]
    test    al, al
    jz      .matched
    cmp     al, [rsi + rcx]
    jne     .other
    inc     ecx
    jmp     .cmp
.other:
    inc     r13                         ;past the name...
    cmp     byte [r13 - 1], 0
    jne     .other
.ranges:                                ;...and its ranges
    mov     al, [r13]
    cmp     al, [r13 + 1]
    lea     r13, [r13 + 2]
    jbe     .ranges
    jmp     .try
.matched:
    add     rsi, rcx
    lea     r13, [r13 + rcx + 1]
.span:
    movzx   eax, byte [r13]
    movzx   edx, byte [r13 + 1]
    add     r13, 2
    cmp     eax, edx
    ja      .next
.member:
    call    .put
    inc     eax
    cmp     eax, edx
    jbe     .member
    jmp     .span
.done:
    mov     rax, r12
    pop     r13
    pop     r12
    pop     rbx
    ret
.put:
    cmp     r12, SET_CAP - 256
    jae     .long
    mov     [rbx + r12], al
    inc     r12
    ret
.long:
    die     1, "set too long"
.unknown:
    die     1, "invalid character class"
.backwards:
    die     1, "range endpoints are in reverse order"
