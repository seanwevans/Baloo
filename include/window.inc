; Append to a sliding input window. Include after util.inc. One active
; window per program. Start each file with rsi = rdx = 0.
; In: rdi descriptor, [rsi,rdx) retained bytes from the previous call.
; Out: [rsi,rcx) relocated retained bytes, [rcx,rdx) new data,
; rax = bytes read, 0 at EOF or negative errno. Save offsets, not pointers.
; Preserves rbx, rbp, r12-r15. Storage persists across files.

section .bss
    window_base resq 1
    window_cap  resq 1

section .text
window_read:
    push    rbx
    mov     rbx, rdi
    cmp     qword [window_cap], 0
    jne     .check
    mov     edi, 65536
    call    xalloc
    mov     [window_base], rax
    mov     qword [window_cap], 65536
    mov     rsi, rax
    mov     rdx, rax
.check:
    mov     rdi, [window_base]
    test    rdx, rdx
    jnz     .space
    mov     rsi, rdi
    mov     rdx, rdi
.space:
    mov     r8, [window_cap]
    add     r8, rdi
    cmp     rdx, r8
    jb      .read
    mov     rcx, rdx
    sub     rcx, rsi
    lea     rax, [rcx * 2]
    cmp     rax, [window_cap]
    ja      .grow
    mov     r8, rdi                     ;compact only if at least half is dead
    rep     movsb
    mov     rsi, r8
    mov     rdx, rdi
    jmp     .space_reset
.grow:
    sub     rsi, rdi
    push    rsi
    mov     rsi, [window_cap]
    lea     rdx, [rsi * 2]
    mov     r10d, SLURP_MAYMOVE
    mov     eax, SYS_MREMAP
    syscall
    cmp     rax, -4095
    jae     slurp_oom
    mov     [window_base], rax
    mov     [window_cap], rdx
    lea     rdx, [rax + rsi]
    pop     rsi
    add     rsi, rax
.space_reset:
    mov     rdi, [window_base]
    jmp     .space
.read:
    mov     r9, rsi
    mov     rsi, rdx
    sub     r8, rdx
    mov     rdx, r8
    cmp     rdx, 65536
    jbe     .retry
    mov     edx, 65536
.retry:
    mov     rdi, rbx
    mov     eax, SYS_READ
    syscall
    cmp     rax, -EINTR
    je      .retry
    mov     rcx, rsi
    mov     rsi, r9
    mov     rdx, rcx
    test    rax, rax
    jle     .out
    add     rdx, rax
.out:
    pop     rbx
    ret
