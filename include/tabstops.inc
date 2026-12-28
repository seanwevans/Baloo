; include/tabstops.inc -- tab stops for expand and unexpand.
;
;   add_stops   rdi = "N" or "N1,N2,..." (blanks separate too). CF when bad.
;   next_stop   rax = column -> rax = the first stop after it; CF set when
;               there is none, which only a list of several stops can run into.
;
; A single stop means "every N columns". Needs include/util.inc.

    %define STOPS_CAP 4096

section .bss
    stops       resq STOPS_CAP
    stop_count  resq 1

section .text

add_stops:
    mov     r8, [stop_count]
.number:
    xor     eax, eax
    xor     r9d, r9d                    ;digits
.digit:
    movzx   ecx, byte [rdi]
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .end
    lea     rax, [rax + rax*4]
    lea     rax, [rcx + rax*2]
    cmp     rax, 0x7fffffff
    ja      .bad
    inc     r9d
    inc     rdi
    jmp     .digit
.end:
    test    r9d, r9d
    jz      .bad
    test    rax, rax
    jz      .bad
    cmp     r8, STOPS_CAP
    jae     .bad
    test    r8, r8
    jz      .store
    cmp     rax, [stops + r8*8 - 8]     ;stops have to increase
    jbe     .bad
.store:
    mov     [stops + r8*8], rax
    inc     r8
    mov     al, [rdi]
    inc     rdi
    cmp     al, ','
    je      .number
    cmp     al, ' '
    je      .number
    test    al, al
    jnz     .bad
    mov     [stop_count], r8
    clc
    ret
.bad:
    stc
    ret

next_stop:
    mov     rcx, [stop_count]
    cmp     rcx, 1
    ja      .list
    mov     r8d, 8
    jb      .every
    mov     r8, [stops]
.every:
    mov     r9, rax
    xor     edx, edx
    div     r8
    mov     rax, r9
    sub     rax, rdx
    add     rax, r8
    clc
    ret
.list:
    xor     edx, edx
.scan:
    cmp     [stops + rdx*8], rax
    ja      .found
    inc     rdx
    cmp     rdx, rcx
    jb      .scan
    stc
    ret
.found:
    mov     rax, [stops + rdx*8]
    clc
    ret
