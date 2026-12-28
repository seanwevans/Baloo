; include/glob.inc -- patterns as in the shell, for the names of things that
; are not files: "/" and a leading "." are nothing special.
;
;   glob    rdi = pattern, rsi = string -> ZF set when it matches as a whole.
;           * ? [a-z] [!a-z] [^a-z] and \ before a character that is meant as is

    %ifndef BALOO_GLOB_INC
    %define BALOO_GLOB_INC

section .text

glob:
    xor     r8d, r8d                    ;after the last "*", and
    xor     r9d, r9d                    ;where in the string that stopped
.next:
    movzx   eax, byte [rdi]
    cmp     al, '*'
    je      .star
    movzx   ecx, byte [rsi]
    test    cl, cl
    jz      .end
    cmp     al, '?'
    je      .same
    cmp     al, '['
    je      .set
    cmp     al, '\'
    jne     .compare
    cmp     byte [rdi + 1], 0
    je      .compare
    inc     rdi
    mov     al, [rdi]
.compare:
    cmp     al, cl
    jne     .back
.same:
    inc     rdi
    inc     rsi
    jmp     .next
.star:
    inc     rdi
    mov     r8, rdi
    mov     r9, rsi
    jmp     .next
.end:                                   ;of the string: of the pattern too?
    test    al, al
    ret
.back:                                  ;let the last "*" take one more
    test    r8, r8
    jz      .no
    inc     r9
    mov     rdi, r8
    mov     rsi, r9
    jmp     .next
.no:
    cmp     byte [rsi], 0               ;ZF clear: there is more
    ret

.set:                                   ;ecx = the character
    lea     rdx, [rdi + 1]
    xor     r10d, r10d                  ;1 for all others
    xor     r11d, r11d                  ;1 when it is in the set
    mov     al, [rdx]
    cmp     al, '!'
    je      .others
    cmp     al, '^'
    jne     .first
.others:
    inc     r10d
    inc     rdx
.first:                                 ;here a "]" is one of the characters
    mov     al, [rdx]
    jmp     .member
.item:
    mov     al, [rdx]
    cmp     al, ']'
    je      .set_end
.member:
    test    al, al
    jz      .plain                      ;no "]": the "[" is just that
    inc     rdx
    cmp     al, '\'
    jne     .range
    cmp     byte [rdx], 0
    je      .plain
    mov     al, [rdx]
    inc     rdx
.range:
    mov     ah, al
    cmp     byte [rdx], '-'
    jne     .in
    cmp     byte [rdx + 1], ']'
    je      .in
    cmp     byte [rdx + 1], 0
    je      .in
    mov     ah, [rdx + 1]
    add     rdx, 2
.in:
    cmp     cl, al
    jb      .item
    cmp     cl, ah
    ja      .item
    mov     r11d, 1
    jmp     .item
.set_end:
    cmp     r10d, r11d
    je      .back
    mov     rdi, rdx
    jmp     .same
.plain:
    mov     al, '['
    jmp     .compare

    %endif
