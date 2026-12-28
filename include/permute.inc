; include/permute.inc -- accept options after operands, as in "head FILE -n 3".
;
;   getopt_any  the same as getopt in util.inc, which it needs, but options may
;               follow operands. Once it returns 0, next_arg gives the operands
;               in order. "--" still ends the options.

section .bss
    pm_stash    resq 1                  ;operands met so far
    pm_count    resq 1

section .text

getopt_any:
    push    rbx
    push    r12
    mov     rbx, rdi
    cmp     qword [pm_stash], 0
    jne     .next
    mov     rdi, [opt_argc]
    shl     rdi, 3
    call    xalloc
    mov     [pm_stash], rax
.next:
    mov     r12, [opt_idx]
    mov     rdi, rbx
    call    getopt
    test    al, al
    jnz     .out
    cmp     r12, [opt_idx]              ;it moves past "--"
    mov     r12d, 0
    jne     .rest
    inc     r12d                        ;just one operand, then look again
.rest:
    call    next_arg
    test    rax, rax
    jz      .end
    mov     rcx, [pm_count]
    mov     rdx, [pm_stash]
    mov     [rdx + rcx*8], rax
    inc     qword [pm_count]
    test    r12d, r12d
    jz      .rest
    jmp     .next
.end:                                   ;put them back at the end of argv
    mov     rcx, [pm_count]
    mov     rax, [opt_argc]
    sub     rax, rcx
    mov     [opt_idx], rax
    mov     rdi, [opt_argv]
    lea     rdi, [rdi + rax*8]
    mov     rsi, [pm_stash]
    rep     movsq
    xor     eax, eax
.out:
    pop     r12
    pop     rbx
    ret
