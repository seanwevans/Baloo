; include/mode.inc -- file modes as chmod(1) takes them, octal or symbolic.
;
;   new_mode    edi = the present mode of a file, with its type -> eax = the
;               permissions that [mode_text] makes of it; CF set when that is
;               invalid. Clauses that do not say whom they are for leave the
;               bits in [mode_mask] alone.
;
; Within: r8 = the mode so far, r9d = whom the clause is for, r10d = 1 if it
; says so, r11b = operator, edx = bits, r13d = directory.

    %ifndef BALOO_MODE_INC
    %define BALOO_MODE_INC

    %define MODE_IDS 0o6000

section .bss
    mode_text   resq 1
    mode_mask   resd 1

section .text

new_mode:
    push    rbx
    push    r12
    push    r13
    mov     r8d, edi
    and     r8d, 0o7777
    mov     r12d, r8d
    xor     r13d, r13d
    and     edi, 0xF000
    cmp     edi, 0x4000
    sete    r13b
    mov     rbx, [mode_text]
    movzx   eax, byte [rbx]
    sub     eax, '0'
    cmp     eax, 7
    ja      .clause
    xor     r8d, r8d
.digit:
    movzx   eax, byte [rbx]
    test    eax, eax
    jz      .octal
    sub     eax, '0'
    cmp     eax, 7
    ja      .bad
    lea     r8d, [rax + r8*8]
    cmp     r8d, 0o7777
    ja      .bad
    inc     rbx
    jmp     .digit
.octal:                                 ;a directory keeps its set-id bits
    test    r13d, r13d                  ;unless there are five digits
    jz      .ok
    mov     rax, rbx
    sub     rax, [mode_text]
    cmp     rax, 5
    jae     .ok
    and     r12d, MODE_IDS
    or      r8d, r12d
.ok:
    mov     eax, r8d
    clc
    jmp     .out
.bad:
    stc
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret

.clause:
    xor     r9d, r9d
.who:
    mov     al, [rbx]
    mov     ecx, 0o4700
    cmp     al, 'u'
    je      .whom
    mov     ecx, 0o2070
    cmp     al, 'g'
    je      .whom
    mov     ecx, 0o1007
    cmp     al, 'o'
    je      .whom
    mov     ecx, 0o7777
    cmp     al, 'a'
    jne     .operators
.whom:
    or      r9d, ecx
    inc     rbx
    jmp     .who
.operators:
    xor     r10d, r10d
    test    r9d, r9d
    setnz   r10b
    jnz     .operator
    mov     r9d, 0o7777
.operator:
    mov     r11b, [rbx]
    cmp     r11b, '+'
    je      .permissions
    cmp     r11b, '-'
    je      .permissions
    cmp     r11b, '='
    jne     .bad                        ;at least one is needed
.permissions:
    inc     rbx
    xor     edx, edx
    mov     al, [rbx]                   ;a copy of u, g or o?
    mov     ecx, 6
    cmp     al, 'u'
    je      .copy
    mov     ecx, 3
    cmp     al, 'g'
    je      .copy
    xor     ecx, ecx
    cmp     al, 'o'
    jne     .permission
.copy:
    mov     edx, r8d
    shr     edx, cl
    and     edx, 7
    imul    edx, 0o111
    inc     rbx
    jmp     .apply
.permission:
    mov     al, [rbx]
    mov     ecx, 0o444
    cmp     al, 'r'
    je      .add
    mov     ecx, 0o222
    cmp     al, 'w'
    je      .add
    mov     ecx, 0o111
    cmp     al, 'x'
    je      .add
    mov     ecx, MODE_IDS
    cmp     al, 's'
    je      .add
    mov     ecx, 0o1000
    cmp     al, 't'
    je      .add
    cmp     al, 'X'
    jne     .apply
    mov     ecx, 0o111
    test    r13d, r13d
    jnz     .add
    test    r8d, ecx
    jnz     .add
    xor     ecx, ecx
.add:
    or      edx, ecx
    inc     rbx
    jmp     .permission
.apply:
    mov     ecx, r9d                    ;what "=" clears
    test    r13d, r13d
    jz      .limit
    mov     eax, edx                    ;for a directory, set-id bits only
    and     eax, MODE_IDS               ;when they are mentioned
    or      eax, ~MODE_IDS
    and     ecx, eax
.limit:
    and     edx, r9d
    test    r10d, r10d
    jnz     .operate
    mov     eax, [mode_mask]
    not     eax
    and     edx, eax
.operate:
    cmp     r11b, '+'
    je      .plus
    cmp     r11b, '-'
    je      .minus
    not     ecx
    and     r8d, ecx
.plus:
    or      r8d, edx
    jmp     .next
.minus:
    not     edx
    and     r8d, edx
.next:
    mov     al, [rbx]
    test    al, al
    jz      .ok
    cmp     al, ','
    jne     .operator
    inc     rbx
    jmp     .clause

    %endif
