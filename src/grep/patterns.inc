; ---------------------------------------------------------------------------
; sort_patterns: a pattern that is a plain string -- letters, dots, anchors,
; backslashed punctuation -- is filed under its first literal character and
; matched directly. Anything with a bracket, a repeat, a group or an
; alternation in it is compiled instead.
; ---------------------------------------------------------------------------
sort_patterns:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    mov     rcx, 256
    xor     rax, rax
.clear:
    dec     rcx
    mov     [bucket + rcx * 8], rax
    test    rcx, rcx
    jnz     .clear
    mov     rcx, 256
.clearheads:
    dec     rcx
    mov     qword [bucket + rcx * 8], -1
    test    rcx, rcx
    jnz     .clearheads
    xor     r12, r12
.pattern:
    cmp     r12, [patcount]
    jae     .bucketed
    mov     rbx, [pat_ptr + r12 * 8]
    call    is_plain_pattern
    test    al, al
    jz      .compile
; a plain pattern: work out the character it is filed under
    xor     rcx, rcx
    cmp     byte [opt_F], 0
    jne     .havekey
    cmp     byte [rbx], '^'
    jne     .notcaret
    mov     rcx, 1
.notcaret:
    cmp     byte [rbx + rcx], '\'
    jne     .notescape
    inc     rcx
    jmp     .havekey
.notescape:
    cmp     byte [rbx + rcx], '$'
    jne     .havekey
    cmp     byte [rbx + rcx + 1], 0
    jne     .havekey
    inc     rcx
.havekey:
    movzx   eax, byte [rbx + rcx]
    cmp     byte [opt_i], 0
    je      .keyready
    call    upper_al
.keyready:
    mov     rdi, rax
    mov     rsi, r12
    call    bucket_insert
    inc     r12
    jmp     .pattern
.compile:
    mov     rdi, rbx
    call    regex_compile
    mov     rcx, [regexcount]
    mov     [regexes + rcx * 8], rax
    mov     rdi, rax
    call    states_build
    inc     qword [regexcount]
    inc     r12
    jmp     .pattern
.bucketed:
; every bucket ends with the patterns filed under nothing, which match
; wherever they are tried
    mov     r12, 1
.chain:
    cmp     r12, 256
    jae     .out
    mov     rax, [bucket + r12 * 8]
    cmp     rax, -1
    jne     .append
    mov     rax, [bucket]
    mov     [bucket + r12 * 8], rax
    inc     r12
    jmp     .chain
.append:
    mov     rcx, rax
.tail:
    mov     rdx, [pat_next + rcx * 8]
    cmp     rdx, -1
    je      .attach
    mov     rcx, rdx
    jmp     .tail
.attach:
    mov     rax, [bucket]
    mov     [pat_next + rcx * 8], rax
    inc     r12
    jmp     .chain
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; bucket_insert: put pattern rsi into bucket rdi, longest first so that the
; first pattern that fits is the longest one that could.
bucket_insert:
    push    rbx
    push    r12
    push    r13
    mov     rbx, rdi
    mov     r12, rsi
    mov     r13, [pat_len + r12 * 8]
    mov     rcx, [bucket + rbx * 8]
    cmp     rcx, -1
    je      .head
    mov     rax, [pat_len + rcx * 8]
    cmp     r13, rax
    ja      .head
.walk:
    mov     rdx, [pat_next + rcx * 8]
    cmp     rdx, -1
    je      .after
    mov     rax, [pat_len + rdx * 8]
    cmp     r13, rax
    ja      .after
    mov     rcx, rdx
    jmp     .walk
.after:
    mov     rax, [pat_next + rcx * 8]
    mov     [pat_next + r12 * 8], rax
    mov     [pat_next + rcx * 8], r12
    jmp     .out
.head:
    mov     rax, [bucket + rbx * 8]
    mov     [pat_next + r12 * 8], rax
    mov     [bucket + rbx * 8], r12
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret

; is_plain_pattern: al = 1 when the pattern at rbx can be matched directly.
is_plain_pattern:
    push    rbx
    push    r12
    cmp     byte [opt_F], 0
    jne     .plain
    cmp     byte [rbx], '.'
    je      .needsregex
    cmp     byte [rbx], '^'
    jne     .scan
    cmp     byte [rbx + 1], '.'         ;the byte after it is the key
    je      .needsregex
    cmp     byte [rbx + 1], '$'
    jne     .scan
    cmp     byte [rbx + 2], 0
    je      .needsregex
.scan:
    movzx   eax, byte [rbx]
    test    al, al
    jz      .plain
    cmp     al, '\'
    je      .escape
    call    is_regex_char
    test    al, al
    jnz     .needsregex
    inc     rbx
    jmp     .scan
.escape:
    movzx   eax, byte [rbx + 1]
    test    al, al
    jz      .needsregex
    call    is_special_char
    test    al, al
    jz      .needsregex
    cmp     byte [opt_E], 0
    jne     .escapeok
    movzx   eax, byte [rbx + 1]
    cmp     al, '('                     ;these are what is special here
    je      .needsregex
    cmp     al, ')'
    je      .needsregex
    cmp     al, '{'
    je      .needsregex
    cmp     al, '|'
    je      .needsregex
    cmp     al, '?'
    je      .needsregex
    cmp     al, '+'
    je      .needsregex
.escapeok:
    add     rbx, 2
    jmp     .scan
.plain:
    mov     al, 1
    pop     r12
    pop     rbx
    ret
.needsregex:
    xor     al, al
    pop     r12
    pop     rbx
    ret

; is_regex_char: the characters that a direct match cannot handle.
is_regex_char:
    cmp     al, '['
    je      .yes
    cmp     al, '('
    je      .yes
    cmp     al, ')'
    je      .yes
    cmp     al, '|'
    je      .yes
    cmp     al, '*'
    je      .yes
    cmp     al, '+'
    je      .yes
    cmp     al, '?'
    je      .yes
    cmp     al, '{'
    je      .yes
    xor     al, al
    ret
.yes:
    mov     al, 1
    ret

; is_special_char: the characters a backslash may stand in front of and
; still leave the pattern a plain one.
is_special_char:
    cmp     al, '\'
    je      .yes
    cmp     al, '.'
    je      .yes
    cmp     al, '^'
    je      .yes
    cmp     al, '$'
    je      .yes
    jmp     is_regex_char
.yes:
    mov     al, 1
    ret

upper_al:
    cmp     al, 'a'
    jb      .out
    cmp     al, 'z'
    ja      .out
    sub     al, 32
.out:
    ret
