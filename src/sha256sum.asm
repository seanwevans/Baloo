; src/sha256sum.asm -- sha256sum(1): print or (-c) verify SHA-256 digests.
; The digest is computed in-process; include/digest.inc has the command line.

    %include "include/sysdefs.inc"

    %define PROG "sha256sum"
    %define DG_LEN 32
    %define DG_BLOCK 64

    %include "include/digest.inc"

section .bss
    H           resd 8                  ;running hash state
    W           resd 64                 ;message schedule

section .rodata
sha_init:
    dd 0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a
    dd 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19
sha_k:
    dd 0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5
    dd 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5
    dd 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3
    dd 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174
    dd 0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc
    dd 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da
    dd 0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7
    dd 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967
    dd 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13
    dd 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85
    dd 0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3
    dd 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070
    dd 0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5
    dd 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3
    dd 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208
    dd 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2

section .text

digest_init:
    mov     rsi, sha_init
    mov     rdi, H
    mov     ecx, 8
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
    cmp     ecx, 8
    jb      .word
    ret

; digest_block: fold the 64-byte block in dg_blk into H (register-transparent)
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
    push    r13
    push    r14
    push    r15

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
    mov     eax, [W + rcx*4 - 60]
    mov     ebx, eax
    ror     eax, 7
    ror     ebx, 18
    xor     eax, ebx
    mov     ebx, [W + rcx*4 - 60]
    shr     ebx, 3
    xor     eax, ebx
    mov     ebx, [W + rcx*4 - 8]
    mov     edx, ebx
    ror     ebx, 17
    ror     edx, 19
    xor     ebx, edx
    mov     edx, [W + rcx*4 - 8]
    shr     edx, 10
    xor     ebx, edx
    add     eax, ebx
    add     eax, [W + rcx*4 - 64]
    add     eax, [W + rcx*4 - 28]
    mov     [W + rcx*4], eax
    inc     rcx
    cmp     rcx, 64
    jl      .sched

    mov     r8d, [H + 0]
    mov     r9d, [H + 4]
    mov     r10d, [H + 8]
    mov     r11d, [H + 12]
    mov     r12d, [H + 16]
    mov     r13d, [H + 20]
    mov     r14d, [H + 24]
    mov     r15d, [H + 28]

    xor     rbp, rbp
.round:
    mov     eax, r12d
    ror     eax, 6
    mov     ebx, r12d
    ror     ebx, 11
    xor     eax, ebx
    mov     ebx, r12d
    ror     ebx, 25
    xor     eax, ebx
    mov     ebx, r12d
    and     ebx, r13d
    mov     ecx, r12d
    not     ecx
    and     ecx, r14d
    xor     ebx, ecx
    add     eax, ebx
    add     eax, r15d
    mov     ecx, [sha_k + rbp*4]
    add     eax, ecx
    mov     ecx, [W + rbp*4]
    add     eax, ecx
    mov     ebx, r8d
    ror     ebx, 2
    mov     ecx, r8d
    ror     ecx, 13
    xor     ebx, ecx
    mov     ecx, r8d
    ror     ecx, 22
    xor     ebx, ecx
    mov     ecx, r8d
    and     ecx, r9d
    mov     edx, r8d
    and     edx, r10d
    xor     ecx, edx
    mov     edx, r9d
    and     edx, r10d
    xor     ecx, edx
    add     ebx, ecx
    mov     r15d, r14d
    mov     r14d, r13d
    mov     r13d, r12d
    mov     r12d, r11d
    add     r12d, eax
    mov     r11d, r10d
    mov     r10d, r9d
    mov     r9d, r8d
    mov     r8d, eax
    add     r8d, ebx
    inc     rbp
    cmp     rbp, 64
    jl      .round

    add     [H + 0], r8d
    add     [H + 4], r9d
    add     [H + 8], r10d
    add     [H + 12], r11d
    add     [H + 16], r12d
    add     [H + 20], r13d
    add     [H + 24], r14d
    add     [H + 28], r15d

    pop     r15
    pop     r14
    pop     r13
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
