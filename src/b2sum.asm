; src/b2sum.asm -- b2sum(1): print or (-c) verify BLAKE2b digests.
; Usage: b2sum [-l BITS] [FILE...]; -l picks a shorter digest than 512 bits.
;
; BLAKE2b is computed in-process (RFC 7693): the kernel's AF_ALG interface is
; often not built in, and then there would be no digest at all.
; include/digest.inc has the command line.

    %include "include/sysdefs.inc"

    %define PROG "b2sum"
    %define DG_LEN 64
    %define DG_BLOCK 128
    %define DG_VARLEN

    %include "include/digest.inc"

section .bss
    b2_h        resq 8                  ;chained state
    b2_v        resq 16                 ;working vector
    b2_t        resq 1                  ;bytes folded in so far
    b2_last     resq 1                  ;all ones for the final block

section .rodata
    align 8
b2_iv:
    dq 0x6a09e667f3bcc908, 0xbb67ae8584caa73b, 0x3c6ef372fe94f82b, 0xa54ff53a5f1d36f1
    dq 0x510e527fade682d1, 0x9b05688c2b3e6c1f, 0x1f83d9abfb41bd6b, 0x5be0cd19137e2179
b2_sigma:
    db 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15
    db 14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3
    db 11, 8, 12, 0, 5, 2, 15, 13, 10, 14, 3, 6, 7, 1, 9, 4
    db 7, 9, 3, 1, 13, 12, 11, 14, 2, 6, 5, 10, 4, 0, 15, 8
    db 9, 0, 5, 7, 2, 4, 10, 15, 14, 1, 11, 12, 6, 8, 3, 13
    db 2, 12, 6, 10, 0, 11, 8, 3, 4, 13, 7, 5, 15, 14, 1, 9
    db 12, 5, 1, 15, 14, 13, 4, 10, 0, 7, 6, 3, 9, 2, 8, 11
    db 13, 11, 7, 14, 12, 1, 3, 9, 5, 0, 15, 4, 8, 6, 2, 10
    db 6, 15, 14, 9, 11, 3, 0, 8, 12, 2, 13, 7, 1, 4, 10, 5
    db 10, 2, 8, 4, 7, 6, 1, 5, 15, 11, 9, 14, 3, 12, 13, 0
    db 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15
    db 14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3
b2_sigma_end:

section .text

digest_init:
    mov     rsi, b2_iv
    mov     rdi, b2_h
    mov     ecx, 8
    rep     movsq
    mov     rax, 0x01010000             ;fanout 1, depth 1, no key
    xor     rax, [dg_len]
    xor     [b2_h], rax
    mov     qword [b2_t], 0
    mov     qword [b2_last], 0
    ret

digest_block:
    add     qword [b2_t], DG_BLOCK
    jmp     b2_compress

digest_final:
    mov     rcx, [dg_fill]
    add     [b2_t], rcx
    lea     rdi, [dg_blk + rcx]
    neg     rcx
    add     rcx, DG_BLOCK
    xor     eax, eax
    rep     stosb
    mov     qword [b2_last], -1
    call    b2_compress
    mov     rsi, b2_h
    mov     rdi, dg_out
    mov     ecx, 8
    rep     movsq
    ret

; b2_g A, B, C, D, N: mix message words sigma[N] and sigma[N+1] into the vector
    %macro b2_g 5
    mov     rax, [b2_v + %1*8]
    mov     rdx, [b2_v + %2*8]
    mov     r8, [b2_v + %3*8]
    mov     r9, [b2_v + %4*8]
    movzx   ecx, byte [rsi + %5]
    add     rax, rdx
    add     rax, [dg_blk + rcx*8]
    xor     r9, rax
    ror     r9, 32
    add     r8, r9
    xor     rdx, r8
    ror     rdx, 24
    movzx   ecx, byte [rsi + %5 + 1]
    add     rax, rdx
    add     rax, [dg_blk + rcx*8]
    xor     r9, rax
    ror     r9, 16
    add     r8, r9
    xor     rdx, r8
    ror     rdx, 63
    mov     [b2_v + %1*8], rax
    mov     [b2_v + %2*8], rdx
    mov     [b2_v + %3*8], r8
    mov     [b2_v + %4*8], r9
    %endmacro

b2_compress:
    mov     rsi, b2_h
    mov     rdi, b2_v
    mov     ecx, 8
    rep     movsq
    mov     rsi, b2_iv
    mov     ecx, 8
    rep     movsq
    mov     rax, [b2_t]
    xor     [b2_v + 12*8], rax
    mov     rax, [b2_last]
    xor     [b2_v + 14*8], rax
    mov     rsi, b2_sigma
.round:
    b2_g    0, 4, 8, 12, 0
    b2_g    1, 5, 9, 13, 2
    b2_g    2, 6, 10, 14, 4
    b2_g    3, 7, 11, 15, 6
    b2_g    0, 5, 10, 15, 8
    b2_g    1, 6, 11, 12, 10
    b2_g    2, 7, 8, 13, 12
    b2_g    3, 4, 9, 14, 14
    add     rsi, 16
    cmp     rsi, b2_sigma_end
    jb      .round
    xor     ecx, ecx
.fold:
    mov     rax, [b2_v + rcx*8]
    xor     rax, [b2_v + rcx*8 + 64]
    xor     [b2_h + rcx*8], rax
    inc     ecx
    cmp     ecx, 8
    jb      .fold
    ret
