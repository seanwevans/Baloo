; include/gunzip.inc -- unpack data that gzip packed.
;
;   gunzip   rsi, rdx = the data -> rax, rdx = what was in it, in new memory.
;            CF set when it is not from gzip or damaged. Only the first member
;            is unpacked.
;
; Needs include/slurp.inc. Preserves rbx, rbp and r12-r15.

    %ifndef BALOO_GUNZIP_INC
    %define BALOO_GUNZIP_INC

section .bss
    gz_out      resq 1                  ;the memory for the result
    gz_size     resq 1                  ;how much there will be
    gz_stack    resq 1
    gz_lcount   resw 16                 ;codes of each length, for literals
    gz_lsym     resw 288
    gz_dcount   resw 16                 ;and for distances
    gz_dsym     resw 32
    gz_starts   resw 16
    gz_lengths  resb 320
    gz_crc      resd 256

section .rodata
    gz_order    db 16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15
    align   2
    gz_lbase    dw 3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51
    dw 59, 67, 83, 99, 115, 131, 163, 195, 227, 258
    gz_lextra   db 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4
    db 4, 5, 5, 5, 5, 0
    align   2
    gz_dbase    dw 1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385
    dw 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577
    gz_dextra   db 0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10
    db 10, 11, 11, 12, 12, 13, 13

section .text

; r12, r13 = the packed data and its end, rbx = bits that were taken from it,
; ebp = how many, r14 = place for the next byte, r15 = the end of the memory
gunzip:
    push    rbx
    push    rbp
    push    r12
    push    r13
    push    r14
    push    r15
    mov     [gz_stack], rsp
    mov     r12, rsi
    lea     r13, [rsi + rdx]
    cmp     rdx, 18
    jb      .bad
    cmp     word [rsi], 0x8B1F
    jne     .bad
    cmp     byte [rsi + 2], 8           ;deflate is the only method
    jne     .bad
    movzx   ebx, byte [rsi + 3]
    add     r12, 10
    test    ebx, 4                      ;an extra field
    jz      .names
    movzx   eax, word [r12]
    lea     r12, [r12 + rax + 2]
.names:
    test    ebx, 8                      ;the name of the file, and a comment
    jz      .comment
    call    .text
.comment:
    test    ebx, 16
    jz      .check
    call    .text
.check:
    test    ebx, 2
    jz      .start
    add     r12, 2
.start:
    cmp     r12, r13
    jae     .bad
    mov     edi, [r13 - 4]              ;the size, if nothing follows
    mov     eax, edi                    ;nothing gets 1032 times smaller
    mov     rcx, r13
    sub     rcx, r12
    imul    rcx, rcx, 1040
    cmp     rax, rcx
    ja      .bad
    mov     [gz_size], rdi
    add     rdi, 8
    call    xalloc
    mov     [gz_out], rax
    mov     r14, rax
    mov     r15, rax
    add     r15, [gz_size]
    xor     ebx, ebx
    xor     ebp, ebp

.block:
    mov     ecx, 3
    call    gz_bits
    push    rax                         ;1 in the last block
    shr     eax, 1
    jz      .stored
    cmp     eax, 2
    ja      .bad
    je      .dynamic
    call    gz_fixed
    jmp     .codes
.dynamic:
    call    gz_dynamic
.codes:
    call    gz_codes
    jmp     .next
.stored:
    mov     eax, ebp                    ;whole bytes go back
    shr     eax, 3
    sub     r12, rax
    xor     ebx, ebx
    xor     ebp, ebp
    lea     rax, [r12 + 4]
    cmp     rax, r13
    ja      .bad
    movzx   ecx, word [r12]
    mov     r12, rax
    mov     rax, r13
    sub     rax, r12
    cmp     rcx, rax
    ja      .bad
    mov     rax, r15
    sub     rax, r14
    cmp     rcx, rax
    ja      .bad
    mov     rsi, r12
    mov     rdi, r14
    rep     movsb
    mov     r12, rsi
    mov     r14, rdi
.next:
    pop     rax
    test    al, 1
    jz      .block

    cmp     r14, r15
    jne     .bad
    mov     eax, ebp
    shr     eax, 3
    sub     r12, rax
    mov     rsi, [gz_out]
    mov     rdx, [gz_size]
    call    gz_sum
    lea     rcx, [r12 + 4]
    cmp     rcx, r13
    ja      .bad
    cmp     eax, [r12]
    jne     .bad
    mov     rax, [gz_out]
    mov     rdx, [gz_size]
    clc
    jmp     .out
.text:
    cmp     r12, r13
    jae     .bad
    inc     r12
    cmp     byte [r12 - 1], 0
    jne     .text
    ret
.bad:
    mov     rsp, [gz_stack]
    stc
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbp
    pop     rbx
    ret

; gz_bits: the next ecx bits, at most 16 -> eax
gz_bits:
    cmp     ebp, ecx
    jae     .enough
    cmp     r12, r13
    jae     gunzip.bad
    movzx   eax, byte [r12]
    inc     r12
    xchg    ecx, ebp
    shl     rax, cl
    xchg    ecx, ebp
    or      rbx, rax
    add     ebp, 8
    jmp     gz_bits
.enough:
    mov     eax, 1
    shl     eax, cl
    dec     eax
    and     eax, ebx
    shr     rbx, cl
    sub     ebp, ecx
    ret

; gz_symbol: the next one of the code rdi, rsi (counts and symbols) -> eax
gz_symbol:
    xor     r8d, r8d                    ;the bits so far
    xor     r9d, r9d                    ;the first code of this length
    xor     r10d, r10d                  ;the index of its symbol
    mov     r11d, 1
.length:
    mov     ecx, 1
    call    gz_bits
    or      r8d, eax
    movzx   ecx, word [rdi + r11*2]
    mov     eax, r8d
    sub     eax, r9d
    cmp     eax, ecx
    jb      .found
    add     r10d, ecx
    add     r9d, ecx
    add     r9d, r9d
    add     r8d, r8d
    inc     r11d
    cmp     r11d, 15
    jbe     .length
    jmp     gunzip.bad
.found:
    add     eax, r10d
    movzx   eax, word [rsi + rax*2]
    ret

; gz_code: make the counts rdi and symbols rsi of a code from the edx lengths at r8
gz_code:
    xor     eax, eax
    mov     [rdi], rax
    mov     [rdi + 8], rax
    mov     [rdi + 16], rax
    mov     [rdi + 24], rax
    xor     ecx, ecx
.count:
    movzx   eax, byte [r8 + rcx]
    inc     word [rdi + rax*2]
    inc     ecx
    cmp     ecx, edx
    jb      .count
    mov     word [gz_starts + 2], 0
    mov     ecx, 1
.start:
    mov     ax, [gz_starts + rcx*2]
    add     ax, [rdi + rcx*2]
    mov     [gz_starts + rcx*2 + 2], ax
    inc     ecx
    cmp     ecx, 15
    jb      .start
    xor     ecx, ecx
.symbol:
    movzx   eax, byte [r8 + rcx]
    test    eax, eax
    jz      .next
    movzx   r9d, word [gz_starts + rax*2]
    inc     word [gz_starts + rax*2]
    mov     [rsi + r9*2], cx
.next:
    inc     ecx
    cmp     ecx, edx
    jb      .symbol
    mov     word [rdi], 0
    ret

; gz_fixed: the codes for blocks that do not come with their own
gz_fixed:
    mov     rdi, gz_lengths
    mov     al, 8
    mov     ecx, 144
    rep     stosb
    mov     al, 9
    mov     ecx, 112
    rep     stosb
    mov     al, 7
    mov     ecx, 24
    rep     stosb
    mov     al, 8
    mov     ecx, 8
    rep     stosb
    mov     al, 5
    mov     ecx, 30
    rep     stosb
    mov     r8, gz_lengths
    mov     edx, 288
    push    30
    jmp     gz_both

; gz_dynamic: read the codes in front of a block
gz_dynamic:
    push    r14
    push    r15
    mov     ecx, 5
    call    gz_bits
    lea     r14d, [rax + 257]           ;literals and lengths
    cmp     r14d, 286
    ja      gunzip.bad
    mov     ecx, 5
    call    gz_bits
    inc     eax
    cmp     eax, 30
    ja      gunzip.bad
    push    rax                         ;distances
    lea     r15d, [r14 + rax]
    mov     ecx, 4
    call    gz_bits
    lea     r10d, [rax + 4]
    mov     rdi, gz_lengths
    xor     eax, eax
    mov     ecx, 19
    rep     stosb
    xor     r11d, r11d
.first:
    mov     ecx, 3
    call    gz_bits
    movzx   ecx, byte [gz_order + r11]
    mov     [gz_lengths + rcx], al
    inc     r11d
    cmp     r11d, r10d
    jb      .first
    mov     rdi, gz_lcount
    mov     rsi, gz_lsym
    mov     r8, gz_lengths
    mov     edx, 19
    call    gz_code
    xor     edx, edx                    ;lengths so far
.length:
    cmp     edx, r15d
    jae     .read
    mov     rdi, gz_lcount
    mov     rsi, gz_lsym
    call    gz_symbol
    cmp     eax, 16
    jae     .repeat
    mov     [gz_lengths + rdx], al
    inc     edx
    jmp     .length
.repeat:
    mov     r8d, 0
    mov     r9d, 3
    mov     ecx, 3
    ja      .zeros
    test    edx, edx
    jz      gunzip.bad
    movzx   r8d, byte [gz_lengths + rdx - 1]
    mov     ecx, 2
    jmp     .times
.zeros:
    cmp     eax, 17
    je      .times
    mov     r9d, 11
    mov     ecx, 7
.times:
    call    gz_bits
    lea     ecx, [rax + r9]
    lea     eax, [rdx + rcx]
    cmp     eax, r15d
    ja      gunzip.bad
.again:
    mov     [gz_lengths + rdx], r8b
    inc     edx
    dec     ecx
    jnz     .again
    jmp     .length
.read:
    mov     edx, r14d
    pop     rax
    pop     r15
    pop     r14
    push    rax
    mov     r8, gz_lengths
gz_both:                                ;edx literals, distances on the stack
    push    rdx
    mov     rdi, gz_lcount
    mov     rsi, gz_lsym
    call    gz_code
    pop     r8
    add     r8, gz_lengths
    pop     rdx
    mov     rdi, gz_dcount
    mov     rsi, gz_dsym
    jmp     gz_code

; gz_codes: what is in a block, up to its end
gz_codes:
    mov     rdi, gz_lcount
    mov     rsi, gz_lsym
    call    gz_symbol
    cmp     eax, 256
    ja      .copy
    je      .out
    cmp     r14, r15
    jae     gunzip.bad
    mov     [r14], al
    inc     r14
    jmp     gz_codes
.copy:
    lea     edx, [rax - 257]
    cmp     edx, 29
    jae     gunzip.bad
    movzx   ecx, byte [gz_lextra + rdx]
    call    gz_bits
    movzx   edx, word [gz_lbase + rdx*2]
    add     edx, eax                    ;how much
    mov     rdi, gz_dcount
    mov     rsi, gz_dsym
    call    gz_symbol
    cmp     eax, 30
    jae     gunzip.bad
    mov     edi, eax
    movzx   ecx, byte [gz_dextra + rdi]
    call    gz_bits
    movzx   ecx, word [gz_dbase + rdi*2]
    add     ecx, eax                    ;from how far back
    mov     rsi, r14
    sub     rsi, rcx
    cmp     rsi, [gz_out]
    jb      gunzip.bad
    mov     rax, r15
    sub     rax, r14
    cmp     rdx, rax
    ja      gunzip.bad
    mov     rdi, r14
    mov     ecx, edx
    rep     movsb                       ;they can overlap
    mov     r14, rdi
    jmp     gz_codes
.out:
    ret

; gz_sum: eax = the checksum of the rdx bytes at rsi
gz_sum:
    cmp     dword [gz_crc + 4], 0
    jne     .ready
    xor     ecx, ecx
.entry:
    mov     eax, ecx
    mov     edi, 8
.bit:
    shr     eax, 1
    jnc     .shifted
    xor     eax, 0xEDB88320
.shifted:
    dec     edi
    jnz     .bit
    mov     [gz_crc + rcx*4], eax
    inc     ecx
    cmp     ecx, 256
    jb      .entry
.ready:
    mov     eax, -1
    add     rdx, rsi
.byte:
    cmp     rsi, rdx
    jae     .out
    movzx   ecx, byte [rsi]
    inc     rsi
    xor     cl, al
    shr     eax, 8
    xor     eax, [gz_crc + rcx*4]
    jmp     .byte
.out:
    not     eax
    ret

    %endif
