; src/md5sum.asm -- md5sum(1): print or (-c) verify MD5 digests.
; MD5 is computed in-process (RFC 1321); include/digest.inc has the command line.

    %include "include/sysdefs.inc"

    %define PROG "md5sum"
    %define DG_LEN 16
    %define DG_BLOCK 64

    %include "include/digest.inc"

section .bss
    md5_state   resd 4

section .rodata
md5_K:
    dd 0xd76aa478, 0xe8c7b756, 0x242070db, 0xc1bdceee
    dd 0xf57c0faf, 0x4787c62a, 0xa8304613, 0xfd469501
    dd 0x698098d8, 0x8b44f7af, 0xffff5bb1, 0x895cd7be
    dd 0x6b901122, 0xfd987193, 0xa679438e, 0x49b40821
    dd 0xf61e2562, 0xc040b340, 0x265e5a51, 0xe9b6c7aa
    dd 0xd62f105d, 0x02441453, 0xd8a1e681, 0xe7d3fbc8
    dd 0x21e1cde6, 0xc33707d6, 0xf4d50d87, 0x455a14ed
    dd 0xa9e3e905, 0xfcefa3f8, 0x676f02d9, 0x8d2a4c8a
    dd 0xfffa3942, 0x8771f681, 0x6d9d6122, 0xfde5380c
    dd 0xa4beea44, 0x4bdecfa9, 0xf6bb4b60, 0xbebfbc70
    dd 0x289b7ec6, 0xeaa127fa, 0xd4ef3085, 0x04881d05
    dd 0xd9d4d039, 0xe6db99e5, 0x1fa27cf8, 0xc4ac5665
    dd 0xf4292244, 0x432aff97, 0xab9423a7, 0xfc93a039
    dd 0x655b59c3, 0x8f0ccc92, 0xffeff47d, 0x85845dd1
    dd 0x6fa87e4f, 0xfe2ce6e0, 0xa3014314, 0x4e0811a1
    dd 0xf7537e82, 0xbd3af235, 0x2ad7d2bb, 0xeb86d391
md5_s:
    db 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22
    db 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20
    db 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23
    db 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21

section .text

digest_init:
    mov     dword [md5_state + 0], 0x67452301
    mov     dword [md5_state + 4], 0xefcdab89
    mov     dword [md5_state + 8], 0x98badcfe
    mov     dword [md5_state + 12], 0x10325476
    ret

digest_final:
    md_pad  8, le
    mov     rax, [md5_state]
    mov     [dg_out], rax
    mov     rax, [md5_state + 8]
    mov     [dg_out + 8], rax
    ret

; digest_block: process the 64 bytes in dg_blk into md5_state
digest_block:
    push    rbp
    push    rbx
    mov     r8d, [md5_state + 0]        ;A
    mov     r9d, [md5_state + 4]        ;B
    mov     r10d, [md5_state + 8]       ;C
    mov     r11d, [md5_state + 12]      ;D
    xor     ebp, ebp                    ;i
.round:
    cmp     ebp, 16
    jl      .r1
    cmp     ebp, 32
    jl      .r2
    cmp     ebp, 48
    jl      .r3
;round 4: F = C xor (B or (not D)); g = (7*i) mod 16
    mov     eax, r11d
    not     eax
    or      eax, r9d
    xor     eax, r10d
    mov     ecx, ebp
    imul    ecx, ecx, 7
    and     ecx, 15
    jmp     .have
.r1:
;round 1: F = (B and C) or ((not B) and D); g = i
    mov     eax, r9d
    and     eax, r10d
    mov     edx, r9d
    not     edx
    and     edx, r11d
    or      eax, edx
    mov     ecx, ebp
    jmp     .have
.r2:
;round 2: F = (D and B) or ((not D) and C); g = (5*i + 1) mod 16
    mov     eax, r11d
    and     eax, r9d
    mov     edx, r11d
    not     edx
    and     edx, r10d
    or      eax, edx
    mov     ecx, ebp
    imul    ecx, ecx, 5
    inc     ecx
    and     ecx, 15
    jmp     .have
.r3:
;round 3: F = B xor C xor D; g = (3*i + 5) mod 16
    mov     eax, r9d
    xor     eax, r10d
    xor     eax, r11d
    mov     ecx, ebp
    imul    ecx, ecx, 3
    add     ecx, 5
    and     ecx, 15
.have:
    add     eax, r8d                    ;+ A
    add     eax, [md5_K + ebp*4]        ;+ K[i]
    mov     edx, [dg_blk + ecx*4]       ;+ M[g] (little-endian word)
    add     eax, edx
    movzx   ecx, byte [md5_s + ebp]     ;rotate left by s[i]
    rol     eax, cl
    add     eax, r9d                    ;+ B  -> new B
    mov     r8d, r11d                   ;A = old D
    mov     r11d, r10d                  ;D = old C
    mov     r10d, r9d                   ;C = old B
    mov     r9d, eax                    ;B = new B
    inc     ebp
    cmp     ebp, 64
    jl      .round
    add     [md5_state + 0], r8d
    add     [md5_state + 4], r9d
    add     [md5_state + 8], r10d
    add     [md5_state + 12], r11d
    pop     rbx
    pop     rbp
    ret
