; ---------------------------------------------------------------------------
; Patterns
; ---------------------------------------------------------------------------

; selected: CF clear when the member is wanted
selected:
    cmp     qword [pattern_n], 0
    jne     .patterns
    clc
    ret
.patterns:
    push    rbx
    push    r12
    push    r13
    xor     ebx, ebx
    xor     r12d, r12d                  ;1 when one matches
.each:
    mov     r13, [pattern_hit]
    lea     r13, [r13 + rbx*8]
    cmp     byte [opt_n], 0
    je      .match
    mov     rdi, [r13]
    test    rdi, rdi
    jz      .match
    mov     rsi, [m_name]               ;only what is in the first one
.under:
    mov     al, [rdi]
    test    al, al
    jz      .below
    cmp     al, [rsi]
    jne     .next
    inc     rdi
    inc     rsi
    jmp     .under
.below:
    cmp     byte [rsi - 1], '/'
    je      .hit
    cmp     byte [rsi], '/'
    jne     .next
    jmp     .hit
.match:
    mov     rax, [patterns]
    mov     rdi, [rax + rbx*8]
    mov     rsi, [m_name]
    call    glob
    jc      .next
    cmp     qword [r13], 0
    jne     .hit
    mov     rsi, [m_name]
    mov     rdx, [m_name + 8]
    call    keep_string
    mov     [r13], rax
.hit:
    mov     r12d, 1
.next:
    inc     rbx
    cmp     rbx, [pattern_n]
    jb      .each
    xor     r12b, [opt_c]
    cmp     r12b, 1                     ;CF when it is 0
    pop     r13
    pop     r12
    pop     rbx
    ret

; check_patterns: complain about those that nothing has matched
check_patterns:
    push    rbx
    xor     ebx, ebx
    cmp     byte [opt_c], 0
    jne     .out
.each:
    cmp     rbx, [pattern_n]
    jae     .out
    mov     rax, [pattern_hit]
    cmp     qword [rax + rbx*8], 0
    jne     .next
    mov     rax, [patterns]
    mov     rdi, [rax + rbx*8]
    mov     rsi, r_missing
    call    complain_of
.next:
    inc     rbx
    jmp     .each
.out:
    pop     rbx
    ret

; glob: CF clear when the pattern rdi matches the name rsi, or a directory that
; it is in
glob:
    xor     r8d, r8d                    ;after the last "*"
    xor     r9d, r9d                    ;the text that it has got so far
.next:
    movzx   eax, byte [rdi]
    inc     rdi
    test    eax, eax
    jz      .end
    cmp     eax, '*'
    je      .star
    movzx   edx, byte [rsi]
    test    edx, edx
    jz      .no                         ;more of the text for "*" cannot help
    inc     rsi
    cmp     eax, '?'
    je      .next
    cmp     eax, '['
    je      .bracket
    cmp     eax, '\'
    jne     .char
    cmp     byte [rdi], 0
    je      .char
    movzx   eax, byte [rdi]
    inc     rdi
.char:
    cmp     eax, edx
    je      .next
.back:
    test    r8, r8
    jz      .no
    inc     r9
    mov     rdi, r8
    mov     rsi, r9
    cmp     byte [rsi - 1], 0
    jne     .next
.no:
    stc
    ret
.star:
    mov     r8, rdi
    mov     r9, rsi
    jmp     .next
.end:
    mov     al, [rsi]
    test    al, al
    jz      .yes
    cmp     al, '/'
    jne     .back
    cmp     byte [rsi + 1], 0
    je      .yes
    cmp     byte [opt_d], 0
    jne     .back
.yes:
    clc
    ret

.bracket:                               ;dl = the character
    mov     r10, rdi
    xor     r11d, r11d                  ;1 for "!", 2 = found
    mov     al, [rdi]
    cmp     al, '!'
    je      .negated
    cmp     al, '^'
    jne     .first
.negated:
    inc     rdi
    or      r11d, 1
.first:
    mov     rcx, rdi
.member:
    mov     al, [rdi]
    test    al, al
    jz      .literal                    ;it is not closed
    cmp     al, ']'
    jne     .inside
    cmp     rdi, rcx
    jne     .closed
.inside:
    inc     rdi
    cmp     al, '\'
    jne     .plain
    cmp     byte [rdi], 0
    je      .plain
    mov     al, [rdi]
    inc     rdi
.plain:
    mov     ah, al                      ;the end of the range
    cmp     byte [rdi], '-'
    jne     .range
    cmp     byte [rdi + 1], ']'
    je      .range
    cmp     byte [rdi + 1], 0
    je      .range
    mov     ah, [rdi + 1]
    add     rdi, 2
.range:
    cmp     dl, al
    jb      .member
    cmp     dl, ah
    ja      .member
    or      r11d, 2
    jmp     .member
.closed:
    inc     rdi
    cmp     r11d, 1
    je      .next
    cmp     r11d, 2
    je      .next
    jmp     .back
.literal:
    mov     rdi, r10
    mov     eax, '['
    jmp     .char
