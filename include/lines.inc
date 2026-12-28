; include/lines.inc -- read lines of any length from a descriptor.
;
; A reader is LR_SIZE zeroed bytes with the descriptor stored at LR_FD.
;
;   lr_next     rdi = reader -> rsi = line, rdx = length without the newline.
;               CF is set at end of input. The line stays valid until the next
;               call on the same reader. [reader + LR_NL] is 1 when the line
;               ended in a newline, and [reader + LR_ERR] holds the -errno of a
;               failed read, which otherwise looks like end of input.
;
; The buffer doubles when a line does not fit, so length is bounded only by
; memory. Preserves rbx, rbp and r12-r15. Needs include/util.inc.

    %ifndef BALOO_LINES_INC
    %define BALOO_LINES_INC

    %define LR_FD   0
    %define LR_BUF  8
    %define LR_CAP  16
    %define LR_POS  24                  ;start of unread data
    %define LR_END  32                  ;end of it
    %define LR_EOF  40
    %define LR_NL   48
    %define LR_ERR  56
    %define LR_SIZE 64

    %define LR_INIT 65536

section .data
    lr_delim    db 10

section .text

lr_next:
    push    rbx
    push    r12
    mov     rbx, rdi
    mov     r12, [rbx + LR_POS]         ;where to look for a newline from
.scan:
    mov     rcx, [rbx + LR_END]
    sub     rcx, r12
    jz      .more
    mov     rdi, [rbx + LR_BUF]
    add     rdi, r12
    mov     al, [lr_delim]
    repne   scasb
    jne     .more
    sub     rdi, [rbx + LR_BUF]
    mov     rsi, [rbx + LR_POS]
    mov     [rbx + LR_POS], rdi
    lea     rdx, [rdi - 1]
    mov     qword [rbx + LR_NL], 1
.return:
    sub     rdx, rsi
    add     rsi, [rbx + LR_BUF]
    clc
    jmp     .out
.more:
    mov     r12, [rbx + LR_END]
    cmp     qword [rbx + LR_EOF], 0
    jne     .last
    cmp     r12, [rbx + LR_CAP]
    jb      .read
    mov     rsi, [rbx + LR_POS]
    test    rsi, rsi
    jz      .grow
    mov     rcx, r12                    ;slide the unread data to the front
    sub     rcx, rsi
    mov     rdi, [rbx + LR_BUF]
    add     rsi, rdi
    mov     r12, rcx
    rep     movsb
    mov     qword [rbx + LR_POS], 0
    mov     [rbx + LR_END], r12
    jmp     .read
.grow:
    cmp     qword [rbx + LR_BUF], 0
    jne     .double
    mov     edi, LR_INIT
    call    xalloc
    mov     [rbx + LR_BUF], rax
    mov     qword [rbx + LR_CAP], LR_INIT
    jmp     .read
.double:
    mov     eax, SYS_MREMAP
    mov     rdi, [rbx + LR_BUF]
    mov     rsi, [rbx + LR_CAP]
    lea     rdx, [rsi * 2]
    mov     r10d, SLURP_MAYMOVE
    syscall
    cmp     rax, -4095
    jae     slurp_oom
    mov     [rbx + LR_BUF], rax
    shl     qword [rbx + LR_CAP], 1
.read:
    xor     eax, eax
    mov     rdi, [rbx + LR_FD]
    mov     rsi, [rbx + LR_BUF]
    add     rsi, r12
    mov     rdx, [rbx + LR_CAP]
    sub     rdx, r12
    syscall
    cmp     rax, -EINTR
    je      .read
    test    rax, rax
    jg      .got
    mov     [rbx + LR_ERR], rax
    mov     qword [rbx + LR_EOF], 1
    jmp     .last
.got:
    add     [rbx + LR_END], rax
    jmp     .scan
.last:
    mov     rsi, [rbx + LR_POS]
    mov     rdx, [rbx + LR_END]
    mov     [rbx + LR_POS], rdx
    mov     qword [rbx + LR_NL], 0
    cmp     rsi, rdx
    jne     .return
    stc
.out:
    pop     r12
    pop     rbx
    ret

    %endif
