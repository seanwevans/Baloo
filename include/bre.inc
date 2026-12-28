; include/bre.inc -- find basic regular expressions in text.
;
;   bre_compile  rsi, rdx = the expression -> rax = a program for it.
;                CF set, and rsi = what is wrong, when there is something.
;   bre_search   rdi = program, rsi, rdx = text: CF clear when it matches
;                anywhere in the text
;
; Supported are ordinary characters, "\" to quote one, ".", bracket
; expressions with ranges and classes like [:digit:], "*", "\+", "\?",
; "\{N,M\}", "^" at the start and "$" at the end. Groups and back references
; are not. Clobbers all but rbx, rbp and r12-r15. Needs include/util.inc and
; include/slurp.inc.

    %ifndef BALOO_BRE_INC
    %define BALOO_BRE_INC

    struc bre                           ;the program: this, then elements
    .count      resq 1
    .start      resb 1                  ;1 for "^"
    .end        resb 1                  ;1 for "$"
    .pad        resb 6
.size:
    endstruc

    struc bre_elem
    .set        resb 32                 ;a bit for each character
    .min        resd 1
    .max        resd 1                  ;-1 for any number
.size:
    endstruc

section .rodata
    bre_classes db "alnum", 0, "alpha", 0, "blank", 0, "cntrl", 0, "digit", 0
    db "graph", 0, "lower", 0, "print", 0, "punct", 0, "space", 0, "upper", 0
    db "xdigit", 0, 0
    bre_group   db "groups in expressions are not supported", 0
    bre_bracket db "unmatched [ in expression", 0
    bre_class   db "unknown character class in expression", 0
    bre_brace   db "invalid \{\} in expression", 0
    bre_escape  db "expression ends in a backslash", 0

section .text

; rbx = the program, r12 = position, r13 = end, r14 = the next element
bre_compile:
    push    rbx
    push    r12
    push    r13
    push    r14
    mov     r12, rsi
    lea     r13, [rsi + rdx]
    lea     rdi, [rdx + 1]
    imul    rdi, bre_elem.size
    add     rdi, bre.size
    call    xalloc
    mov     rbx, rax
    lea     r14, [rax + bre.size]
    cmp     r12, r13
    je      .done
    cmp     byte [r12], '^'
    jne     .next
    mov     byte [rbx + bre.start], 1
    inc     r12
.next:
    cmp     r12, r13
    je      .done
    movzx   eax, byte [r12]
    inc     r12
    cmp     al, '*'
    je      .star
    cmp     al, '$'
    je      .dollar
    cmp     al, '.'
    je      .any
    cmp     al, '['
    je      .bracket
    cmp     al, 92
    je      .escape
.literal:
    bts     [r14 + bre_elem.set], eax
.added:
    mov     dword [r14 + bre_elem.min], 1
    mov     dword [r14 + bre_elem.max], 1
    add     r14, bre_elem.size
    inc     qword [rbx + bre.count]
    jmp     .next
.dollar:
    cmp     r12, r13
    jne     .literal
    mov     byte [rbx + bre.end], 1
.done:
    mov     rax, rbx
    clc
    jmp     .out
.fail:
    stc
.out:
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret
.any:
    or      qword [r14 + bre_elem.set], -1
    or      qword [r14 + bre_elem.set + 8], -1
    or      qword [r14 + bre_elem.set + 16], -1
    or      qword [r14 + bre_elem.set + 24], -1
    jmp     .added
.star:
    cmp     qword [rbx + bre.count], 0  ;at the start it is ordinary
    je      .literal
    mov     dword [r14 - bre_elem.size + bre_elem.min], 0
.unlimited:
    mov     dword [r14 - bre_elem.size + bre_elem.max], -1
    jmp     .next
.escape:
    mov     rsi, bre_escape
    cmp     r12, r13
    je      .fail
    movzx   eax, byte [r12]
    inc     r12
    mov     rsi, bre_group
    cmp     al, '('
    je      .fail
    cmp     al, ')'
    je      .fail
    cmp     al, '|'
    je      .fail
    mov     ecx, eax
    sub     ecx, '1'
    cmp     ecx, 9
    jb      .fail
    cmp     qword [rbx + bre.count], 0
    je      .literal
    cmp     al, '+'
    je      .unlimited
    cmp     al, '{'
    je      .braces
    cmp     al, '?'
    jne     .literal
    mov     dword [r14 - bre_elem.size + bre_elem.min], 0
    jmp     .next
.braces:
    call    .number
    jc      .badbraces
    mov     [r14 - bre_elem.size + bre_elem.min], eax
    mov     [r14 - bre_elem.size + bre_elem.max], eax
    cmp     r12, r13
    je      .badbraces
    cmp     byte [r12], ','
    jne     .close
    inc     r12
    call    .number
    jnc     .upper
    mov     eax, -1
.upper:
    mov     [r14 - bre_elem.size + bre_elem.max], eax
    cmp     eax, [r14 - bre_elem.size + bre_elem.min]
    jb      .badbraces
.close:
    lea     rax, [r12 + 2]
    cmp     rax, r13
    ja      .badbraces
    cmp     word [r12], 0x7D5C          ;\}
    jne     .badbraces
    mov     r12, rax
    jmp     .next
.badbraces:
    mov     rsi, bre_brace
    jmp     .fail
.number:                                ;at r12 -> eax, CF set for none
    xor     eax, eax
    mov     rdx, r12
.digit:
    cmp     r12, r13
    je      .numbered
    movzx   ecx, byte [r12]
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .numbered
    inc     r12
    lea     eax, [rax + rax*4]
    lea     eax, [rcx + rax*2]
    and     eax, 0xFFFFFF
    jmp     .digit
.numbered:
    cmp     rdx, r12
    cmc
    ret

.bracket:
    mov     rsi, bre_bracket
    xor     r8d, r8d                    ;1 when it is negated
    cmp     r12, r13
    je      .fail
    cmp     byte [r12], '^'
    jne     .first
    inc     r8d
    inc     r12
.first:                                 ;"]" is ordinary here
    cmp     r12, r13
    je      .fail
    movzx   eax, byte [r12]
    inc     r12
    jmp     .member
.members:
    cmp     r12, r13
    je      .fail
    movzx   eax, byte [r12]
    inc     r12
    cmp     al, ']'
    je      .closed
.member:
    cmp     al, '['
    jne     .range
    cmp     r12, r13
    je      .fail
    cmp     byte [r12], ':'
    je      .class
.range:
    lea     rcx, [r12 + 1]              ;a-b, unless "-" is the last one
    cmp     rcx, r13
    jae     .single
    cmp     byte [r12], '-'
    jne     .single
    movzx   edx, byte [r12 + 1]
    cmp     dl, ']'
    je      .single
    add     r12, 2
.through:
    cmp     eax, edx
    ja      .members
    bts     [r14 + bre_elem.set], eax
    inc     eax
    jmp     .through
.single:
    bts     [r14 + bre_elem.set], eax
    jmp     .members
.closed:
    test    r8d, r8d
    jz      .added
    not     qword [r14 + bre_elem.set]
    not     qword [r14 + bre_elem.set + 8]
    not     qword [r14 + bre_elem.set + 16]
    not     qword [r14 + bre_elem.set + 24]
    jmp     .added
.class:
    inc     r12
    mov     rdi, bre_classes
    xor     r9d, r9d                    ;its number
.name:
    mov     rsi, bre_class
    cmp     byte [rdi], 0
    je      .fail
    xor     ecx, ecx
.letter:
    mov     al, [rdi + rcx]
    test    al, al
    jz      .ended
    lea     rdx, [r12 + rcx]
    cmp     rdx, r13
    jae     .fail
    cmp     al, [rdx]
    jne     .different
    inc     ecx
    jmp     .letter
.different:
    inc     rdi
    cmp     byte [rdi - 1], 0
    jne     .different
    inc     r9d
    jmp     .name
.ended:
    lea     rdx, [r12 + rcx + 2]
    cmp     rdx, r13
    ja      .fail
    cmp     word [rdx - 2], 0x5D3A      ;:]
    jne     .fail
    mov     r12, rdx
    xor     edx, edx
.test:
    call    .in_class
    jnc     .notin
    bts     [r14 + bre_elem.set], edx
.notin:
    inc     edx
    cmp     edx, 128
    jb      .test
    jmp     .members

.in_class:                              ;CF set when character edx is in class r9d
    mov     r10d, 1                     ;what kinds it is of, as bits: 1 alnum,
    lea     eax, [rdx - '0']            ;2 alpha, 8 cntrl, 16 digit, ...
    cmp     eax, 10
    jb      .isdigit
    mov     eax, edx
    or      eax, 32
    sub     eax, 'a'
    cmp     eax, 26
    jb      .isalpha
    lea     eax, [rdx - 33]
    cmp     eax, 94
    jb      .ispunct
    mov     r10d, 1 << 3                ;control characters, and the space
    cmp     edx, ' '
    jne     .control
    mov     r10d, 1 << 2 | 1 << 7 | 1 << 9
.control:
    cmp     edx, 9
    jne     .space
    or      r10d, 1 << 2
.space:
    lea     eax, [rdx - 9]
    cmp     eax, 5
    jae     .kinds
    or      r10d, 1 << 9
    jmp     .kinds
.isdigit:
    mov     r10d, 1 | 1 << 4 | 1 << 5 | 1 << 7 | 1 << 11
    jmp     .kinds
.ispunct:
    mov     r10d, 1 << 5 | 1 << 7 | 1 << 8
    jmp     .kinds
.isalpha:
    mov     r10d, 1 | 1 << 1 | 1 << 5 | 1 << 7
    cmp     eax, 6
    jae     .case
    or      r10d, 1 << 11
.case:
    mov     eax, 1 << 10
    test    edx, 32
    jz      .cased
    mov     eax, 1 << 6
.cased:
    or      r10d, eax
.kinds:
    bt      r10d, r9d
    ret

; rbx = the program, rbp = end of the text, r12 = start of the attempt
bre_search:
    push    rbx
    push    rbp
    push    r12
    mov     rbx, rdi
    mov     r12, rsi
    lea     rbp, [rsi + rdx]
.attempt:
    lea     rdi, [rbx + bre.size]
    mov     r8, [rbx + bre.count]
    mov     rsi, r12
    call    bre_here
    jnc     .out
    cmp     byte [rbx + bre.start], 0
    jne     .no
    inc     r12
    cmp     r12, rbp
    jbe     .attempt
.no:
    stc
.out:
    pop     r12
    pop     rbp
    pop     rbx
    ret

; bre_here: do the r8 elements from rdi on match the text at rsi? CF clear if
bre_here:
    test    r8, r8
    jz      .end
    mov     ecx, [rdi + bre_elem.min]
.needed:
    test    ecx, ecx
    jz      .optional
    call    .one
    jnc     .no
    dec     ecx
    jmp     .needed
.optional:
    mov     ecx, [rdi + bre_elem.max]
    sub     ecx, [rdi + bre_elem.min]
    jnz     .more
    add     rdi, bre_elem.size
    dec     r8
    jmp     bre_here
.more:                                  ;with as few as possible, then others
    push    rdi
    push    rsi
    push    rcx
    push    r8
    add     rdi, bre_elem.size
    dec     r8
    call    bre_here
    pop     r8
    pop     rcx
    pop     rsi
    pop     rdi
    jnc     .out
    test    ecx, ecx
    jz      .no
    call    .one
    jnc     .no
    cmp     dword [rdi + bre_elem.max], -1
    je      .more
    dec     ecx
    jmp     .more
.end:
    cmp     byte [rbx + bre.end], 0
    je      .out                        ;CF is clear
    cmp     rsi, rbp                    ;CF set before the end
.out:
    ret
.no:
    stc
    ret
.one:                                   ;CF set, and rsi moved on, for a match
    cmp     rsi, rbp
    jae     .none
    movzx   eax, byte [rsi]
    bt      [rdi + bre_elem.set], eax
    jnc     .none
    inc     rsi
    stc
    ret
.none:
    clc
    ret

    %endif
