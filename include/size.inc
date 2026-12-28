; include/size.inc -- numbers with a size suffix.
;
;   parse_size  rdi = digits and an optional suffix -> rax, CF set when it is
;               malformed or does not fit in a signed qword. The suffix is b
;               for 512, or K, M, G, T, P or E: alone or before "iB" for a
;               power of 1024, before "B" for one of 1000. k is K.

section .rodata
    size_units  db "KMGTPE", 0

section .text

parse_size:
    xor     eax, eax
    xor     r9d, r9d                    ;digits
.digit:
    movzx   ecx, byte [rdi]
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .suffix
    mov     r8d, 10
    mul     r8
    jo      .bad
    add     rax, rcx
    jc      .bad
    js      .bad
    inc     r9d
    inc     rdi
    jmp     .digit
.suffix:
    test    r9d, r9d
    jz      .bad
    mov     cl, [rdi]
    test    cl, cl
    jz      .ok
    mov     r8d, 512                    ;factor...
    mov     r9d, 1                      ;...and how often to apply it
    inc     rdi
    cmp     cl, 'b'
    je      .last
    cmp     cl, 'k'
    jne     .unit
    mov     cl, 'K'
.unit:
    mov     rsi, size_units
.find:
    cmp     byte [rsi], 0
    je      .bad
    inc     rsi
    cmp     cl, [rsi - 1]
    jne     .find
    mov     r9, rsi
    sub     r9, size_units
    mov     r8d, 1024
    cmp     byte [rdi], 0
    je      .scale
    cmp     byte [rdi], 'i'
    je      .binary
    mov     r8d, 1000
    jmp     .b
.binary:
    inc     rdi
.b:
    cmp     byte [rdi], 'B'
    jne     .bad
    inc     rdi
.last:
    cmp     byte [rdi], 0
    jne     .bad
.scale:
    mul     r8
    jo      .bad
    test    rax, rax
    js      .bad
    dec     r9d
    jnz     .scale
.ok:
    clc
    ret
.bad:
    stc
    ret
