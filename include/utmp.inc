; include/utmp.inc -- read who is logged in from an utmp file.
;
;   utmp_load  rdi = name of the file, or 0 for the usual one -> the records
;              are at [slurp_ptr], and rax is the number of them. CF set, and
;              the reason has been printed, when it cannot be read. No usual
;              one means that nobody is logged in.
;   out_field  print the text at rsi, which ends with a NUL or after rdx bytes,
;              padded with spaces to r8 columns. Control characters are
;              printed as "?".
;
; Needs include/util.inc and include/slurp.inc.

    %ifndef BALOO_UTMP_INC
    %define BALOO_UTMP_INC

section .rodata
    utmp_usual  db "/run/utmp", 0
    utmp_old    db "/var/run/utmp", 0

section .text

utmp_load:
    push    rbx
    mov     rbx, rdi
    test    rdi, rdi
    jnz     .named
    mov     eax, SYS_OPEN
    mov     rdi, utmp_usual
    xor     esi, esi
    syscall
    test    rax, rax
    jns     .opened
    mov     eax, SYS_OPEN
    mov     rdi, utmp_old
    xor     esi, esi
    syscall
    mov     rbx, utmp_old
    test    rax, rax
    jns     .opened
    cmp     rax, -ENOENT
    jne     .failed
    xor     eax, eax
    pop     rbx
    ret
.named:
    call    open_in
    jc      .out
.opened:
    test    rbx, rbx
    jnz     .read
    mov     rbx, utmp_usual
.read:
    mov     rdi, rax
    call    slurp
    mov     rax, [slurp_err]
    test    rax, rax
    js      .failed
    mov     rax, [slurp_len]
    xor     edx, edx
    mov     ecx, UTMP_SIZE
    div     rcx
    clc
.out:
    pop     rbx
    ret
.failed:
    mov     rdi, rbx
    call    warn_errno
    stc
    jmp     .out

out_field:
    push    rbx
    push    r12
    push    r13
    mov     rbx, rsi
    lea     r12, [rsi + rdx]
    mov     r13, r8
.byte:
    cmp     rbx, r12
    jae     .pad
    mov     al, [rbx]
    test    al, al
    jz      .pad
    inc     rbx
    cmp     al, 127
    je      .control
    cmp     al, ' '
    jae     .print
.control:
    mov     al, '?'
.print:
    call    out_byte
    dec     r13
    jmp     .byte
.pad:
    test    r13, r13
    jle     .done
    mov     al, ' '
    call    out_byte
    dec     r13
    jmp     .pad
.done:
    pop     r13
    pop     r12
    pop     rbx
    ret

    %endif
