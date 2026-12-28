; include/paths.inc -- take paths apart and put them together.
;
;   base_name   rdi = path -> rsi = its last component, rdx = the length of
;               that without trailing slashes. "/" is its own last component.
;   path_join   rdi = directory, rsi = path -> rax = the last component of the
;               path in that directory. Valid until the next call.
;   cut_base    rdi = path -> rax = the directory it is in, made by cutting the
;               path itself off, until uncut_base puts it back.
;   make_above  rdi = path: create the directories that lead to it, with the
;               mode [above_mode] less the umask. What fails here makes the
;               caller fail with the same reason when it uses the path.
;
; Needs include/util.inc.

    %ifndef BALOO_PATHS_INC
    %define BALOO_PATHS_INC

section .data
    above_mode  dq 0o777

section .bss
    join_mem    resq 1
    join_cap    resq 1
    cut_at      resq 1
    cut_char    resb 1

section .rodata
    path_dot    db ".", 0

section .text

base_name:
    xor     edx, edx
.length:
    cmp     byte [rdi + rdx], 0
    je      .strip
    inc     rdx
    jmp     .length
.strip:
    cmp     rdx, 1
    jbe     .find
    cmp     byte [rdi + rdx - 1], '/'
    jne     .find
    dec     rdx
    jmp     .strip
.find:
    lea     rsi, [rdi + rdx]            ;its end
    cmp     rdx, 1
    ja      .back
    mov     rsi, rdi
    ret
.back:
    cmp     rsi, rdi
    je      .found
    cmp     byte [rsi - 1], '/'
    je      .found
    dec     rsi
    jmp     .back
.found:
    add     rdx, rdi
    sub     rdx, rsi
    ret

path_join:
    push    rbx
    push    r12
    push    r13
    push    r14
    mov     rbx, rdi
    mov     rdi, rsi
    call    base_name
    mov     r12, rsi
    mov     r13, rdx
    xor     r14d, r14d
.length:
    cmp     byte [rbx + r14], 0
    je      .room
    inc     r14
    jmp     .length
.room:
    lea     rdi, [r13 + r14 + 2]
    cmp     rdi, [join_cap]
    jbe     .copy
    add     rdi, 4096
    mov     [join_cap], rdi
    call    xalloc
    mov     [join_mem], rax
.copy:
    mov     rax, [join_mem]
    mov     rdi, rax
    mov     rsi, rbx
    mov     rcx, r14
    rep     movsb
    test    r14, r14
    jz      .slash
    cmp     byte [rdi - 1], '/'
    je      .name
.slash:
    mov     byte [rdi], '/'
    inc     rdi
.name:
    mov     rsi, r12
    mov     rcx, r13
    rep     movsb
    mov     byte [rdi], 0
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

cut_base:
    call    base_name
    mov     al, [rsi]
    mov     [cut_at], rsi
    mov     [cut_char], al
    cmp     rsi, rdi
    je      .none
    mov     byte [rsi], 0
    mov     rax, rdi
    ret
.none:
    cmp     al, '/'
    mov     rax, rdi
    je      .out
    mov     rax, path_dot
.out:
    ret

uncut_base:
    mov     rcx, [cut_at]
    mov     dl, [cut_char]
    mov     [rcx], dl
    ret

make_above:
    push    rbx
    push    r12
    mov     rbx, rdi
    call    base_name
    mov     r12, rsi
.next:
    inc     rbx
    cmp     rbx, r12
    jae     .out
    cmp     byte [rbx], '/'
    jne     .next
    push    rdi
    mov     byte [rbx], 0
    mov     eax, SYS_MKDIR
    mov     rsi, [above_mode]
    syscall
    mov     byte [rbx], '/'
    pop     rdi
    jmp     .next
.out:
    pop     r12
    pop     rbx
    ret

    %endif
