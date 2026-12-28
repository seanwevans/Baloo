; include/msort.inc -- a stable merge sort for arrays of qwords.
;
;   msort   rdi = array, rsi = number of items, rdx = function that compares
;           two of them, rdi and rsi, and returns "above" (as for ja) when the
;           first one comes after the second. rax = the sorted array, which is
;           another one than the first or the same.
;
; Clobbers what xalloc does and the function; preserves rbx, rbp, r12-r15.

    %ifndef BALOO_MSORT_INC
    %define BALOO_MSORT_INC

    %include "include/slurp.inc"

section .text

msort:
    push    rbx
    push    rbp
    push    r12
    push    r13
    push    r14
    push    r15
    sub     rsp, 40
    mov     r12, rdi                    ;from here
    mov     r14, rsi                    ;number of items
    mov     [rsp], rdx
    mov     rax, rdi
    cmp     rsi, 2
    jb      .out
    lea     rdi, [rsi * 8]
    call    xalloc
    mov     r13, rax                    ;to here
    mov     ebp, 1                      ;length of the runs that are sorted
.pass:
    xor     ebx, ebx                    ;start of a pair of runs
.pair:
    cmp     rbx, r14
    jae     .passed
    mov     [rsp + 8], rbx              ;next of the first run
    lea     rax, [rbx + rbp]
    cmp     rax, r14
    jbe     .middle
    mov     rax, r14
.middle:
    mov     [rsp + 16], rax             ;its end
    mov     [rsp + 24], rax             ;next of the second
    add     rax, rbp
    cmp     rax, r14
    jbe     .last
    mov     rax, r14
.last:
    mov     [rsp + 32], rax             ;its end
    mov     r15, rbx                    ;where to write
.item:
    mov     rax, [rsp + 8]
    cmp     rax, [rsp + 16]
    jae     .second
    mov     rcx, [rsp + 24]
    cmp     rcx, [rsp + 32]
    jae     .first
    mov     rdi, [r12 + rax*8]
    mov     rsi, [r12 + rcx*8]
    call    [rsp]
    ja      .second
.first:
    mov     rax, [rsp + 8]
    inc     qword [rsp + 8]
    jmp     .take
.second:
    mov     rax, [rsp + 24]
    cmp     rax, [rsp + 32]
    jae     .merged
    inc     qword [rsp + 24]
.take:
    mov     rax, [r12 + rax*8]
    mov     [r13 + r15*8], rax
    inc     r15
    jmp     .item
.merged:
    mov     rbx, [rsp + 32]
    jmp     .pair
.passed:
    xchg    r12, r13
    add     rbp, rbp
    cmp     rbp, r14
    jb      .pass
    mov     rax, r12
.out:
    add     rsp, 40
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbp
    pop     rbx
    ret

    %endif
