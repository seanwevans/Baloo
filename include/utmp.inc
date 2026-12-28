; include/utmp.inc -- read who is logged in from an utmp file.
;
;   utmp_load  rdi = name of the file, or 0 for the usual one -> the records
;              are at [slurp_ptr], and rax is the number of them. CF set, and
;              the reason has been printed, when it cannot be read. No usual
;              one means that nobody is logged in.
;   out_field  print the text at rsi, which ends with a NUL or after rdx bytes,
;              padded with spaces to r8 columns. Control characters are
;              printed as "?".
;   out_time   print the time rax, in seconds since 1970, as in
;              "2020-01-02 03:04", in UTC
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

out_time:
    push    rbx
    push    r12
    xor     edx, edx
    mov     ecx, 86400
    div     rcx
    mov     r12, rdx                    ;second of the day
    mov     ebx, 1970
.year:                                  ;rax = days left
    mov     ecx, 365
    test    bl, 3
    jnz     .common
    call    .is_leap
    jc      .common
    inc     ecx
.common:
    cmp     rax, rcx
    jb      .this
    sub     rax, rcx
    inc     ebx
    jmp     .year
.this:
    mov     rdx, .days
    sub     ecx, 365 - 28               ;28 or 29 for February
    xor     r8d, r8d
.month:
    movzx   r9d, byte [rdx + r8]
    cmp     r8d, 1
    cmove   r9d, ecx
    cmp     rax, r9
    jb      .found
    sub     rax, r9
    inc     r8d
    jmp     .month
.found:
    push    rax
    push    r8
    mov     eax, ebx
    call    out_uint
    mov     al, '-'
    call    out_byte
    pop     rax
    inc     eax
    call    .two
    mov     al, '-'
    call    out_byte
    pop     rax
    inc     eax
    call    .two
    mov     al, ' '
    call    out_byte
    mov     eax, r12d
    xor     edx, edx
    mov     ecx, 3600
    div     ecx
    mov     r12d, edx
    call    .two
    mov     al, ':'
    call    out_byte
    mov     eax, r12d
    xor     edx, edx
    mov     ecx, 60
    div     ecx
    pop     r12
    pop     rbx
.two:
    mov     r8d, 2
    mov     r9b, '0'
    jmp     out_uint_pad
.is_leap:                               ;CF set when a multiple of 4 is not one
    push    rax
    mov     eax, ebx
    xor     edx, edx
    mov     r8d, 100
    div     r8d
    test    edx, edx
    jnz     .leap
    test    al, 3
    jz      .leap
    stc
    pop     rax
    ret
.leap:
    clc
    pop     rax
    ret
.days:
    db 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31

    %endif
