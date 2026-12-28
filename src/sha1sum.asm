; src/sha1sum.asm -- sha1sum(1): print or (-c) verify SHA-1 digests.
; The digest is computed in-process; include/digest.inc has the command line.

    %include "include/sysdefs.inc"

    %define PROG "sha1sum"
    %define DG_LEN 20
    %define DG_BLOCK 64

    %include "include/digest.inc"

section .bss
    H           resd 5                  ;running hash state
    W           resd 80                 ;message schedule

section .rodata
sha_init:
    dd 0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476, 0xc3d2e1f0

section .text

digest_init:
    mov     rsi, sha_init
    mov     rdi, H
    mov     ecx, 5
    rep     movsd
    ret

digest_final:
    md_pad  8, be
    xor     ecx, ecx
.word:
    mov     eax, [H + rcx*4]
    bswap   eax
    mov     [dg_out + rcx*4], eax
    inc     ecx
    cmp     ecx, 5
    jb      .word
    ret

digest_block:
    push    rax
    push    rbx
    push    rcx
    push    rdx
    push    rbp
    push    r8
    push    r9
    push    r10
    push    r11
    push    r12

    xor     rcx, rcx
.load:
    mov     eax, [dg_blk + rcx*4]
    bswap   eax
    mov     [W + rcx*4], eax
    inc     rcx
    cmp     rcx, 16
    jl      .load

    mov     rcx, 16
.sched:
    mov     eax, [W + rcx*4 - 12]
    xor     eax, [W + rcx*4 - 32]
    xor     eax, [W + rcx*4 - 56]
    xor     eax, [W + rcx*4 - 64]
    rol     eax, 1
    mov     [W + rcx*4], eax
    inc     rcx
    cmp     rcx, 80
    jl      .sched

    mov     r8d, [H + 0]                ;a
    mov     r9d, [H + 4]                ;b
    mov     r10d, [H + 8]               ;c
    mov     r11d, [H + 12]              ;d
    mov     r12d, [H + 16]              ;e

    xor     rbp, rbp
.round:
    cmp     rbp, 20
    jl      .phase1
    cmp     rbp, 40
    jl      .phase2
    cmp     rbp, 60
    jl      .phase3
    mov     eax, r9d
    xor     eax, r10d
    xor     eax, r11d
    mov     edx, 0xca62c1d6
    jmp     .have_fk
.phase1:
    mov     eax, r9d
    and     eax, r10d
    mov     ebx, r9d
    not     ebx
    and     ebx, r11d
    or      eax, ebx
    mov     edx, 0x5a827999
    jmp     .have_fk
.phase2:
    mov     eax, r9d
    xor     eax, r10d
    xor     eax, r11d
    mov     edx, 0x6ed9eba1
    jmp     .have_fk
.phase3:
    mov     eax, r9d
    and     eax, r10d
    mov     ebx, r9d
    and     ebx, r11d
    or      eax, ebx
    mov     ebx, r10d
    and     ebx, r11d
    or      eax, ebx
    mov     edx, 0x8f1bbcdc
.have_fk:
    mov     ebx, r8d
    rol     ebx, 5
    add     ebx, eax
    add     ebx, r12d
    add     ebx, edx
    add     ebx, [W + rbp*4]
    mov     r12d, r11d
    mov     r11d, r10d
    mov     ecx, r9d
    rol     ecx, 30
    mov     r10d, ecx
    mov     r9d, r8d
    mov     r8d, ebx
    inc     rbp
    cmp     rbp, 80
    jl      .round

    add     [H + 0], r8d
    add     [H + 4], r9d
    add     [H + 8], r10d
    add     [H + 12], r11d
    add     [H + 16], r12d

    pop     r12
    pop     r11
    pop     r10
    pop     r9
    pop     r8
    pop     rbp
    pop     rdx
    pop     rcx
    pop     rbx
    pop     rax
    ret
