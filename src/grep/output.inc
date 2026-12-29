; ---------------------------------------------------------------------------
; Output, buffered so that a match is not a write of its own.
; ---------------------------------------------------------------------------
out_char:
    push    rcx
    mov     rcx, [outlen]
    mov     [outbuf + rcx], al
    inc     rcx
    mov     [outlen], rcx
    cmp     rcx, OUTCAP - 16
    jb      .out
    call    out_flush
.out:
    pop     rcx
    ret

out_bytes:
    push    rbx
    push    r12
    mov     rbx, rdi
    mov     r12, rsi
.byte:
    test    r12, r12
    jz      .out
    mov     al, [rbx]
    call    out_char
    inc     rbx
    dec     r12
    jmp     .byte
.out:
    pop     r12
    pop     rbx
    ret

out_str:
    push    rbx
    mov     rbx, rdi
.byte:
    mov     al, [rbx]
    test    al, al
    jz      .out
    call    out_char
    inc     rbx
    jmp     .byte
.out:
    pop     rbx
    ret

out_number:
    push    rbx
    push    r12
    mov     rax, rdi
    mov     rbx, numbuf + 31
    mov     r12, 10
    test    rax, rax
    jnz     .digit
    mov     byte [rbx], '0'
    dec     rbx
    jmp     .emit
.digit:
    test    rax, rax
    jz      .emit
    xor     rdx, rdx
    div     r12
    add     dl, '0'
    mov     [rbx], dl
    dec     rbx
    jmp     .digit
.emit:
    inc     rbx
    mov     rdi, rbx
    mov     rsi, numbuf + 32
    sub     rsi, rbx
    call    out_bytes
    pop     r12
    pop     rbx
    ret

out_flush:
    push    rcx
    push    rdi
    push    rsi
    push    rdx
    mov     rdx, [outlen]
    test    rdx, rdx
    jz      .out
    mov     rsi, outbuf
.write:
    mov     rax, SYS_WRITE
    mov     rdi, STDOUT_FILENO
    syscall
    test    rax, rax
    jle     .failed
    add     rsi, rax
    sub     rdx, rax
    jnz     .write
    mov     qword [outlen], 0
.out:
    pop     rdx
    pop     rsi
    pop     rdi
    pop     rcx
    ret
.failed:
    write   STDERR_FILENO, e_write, e_write_l
    exit    2
