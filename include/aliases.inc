; include/aliases.inc -- the file alias and unalias keep definitions in.
;
; Aliases belong to a shell, which a program cannot change, so these two keep
; them in $HOME/.baloo_aliases, one NAME=VALUE on a line. Needs util.inc.
;
;   load_aliases   read the file: [al_text], [al_end]. A missing one is empty.
;   find_alias     rdi, rdx = name -> rax = its line, rcx = the line's length
;                  without the newline. CF set when there is none.
;   drop_alias     rax, rcx from find_alias: take the line out
;   save_aliases   write what is there now, by way of a temporary file
;
; Failures are reported and exit 1. hash keeps the places of programs in the same
; way: with AL_FILE defined, that is the name of the file.

    %define SYS_GETPID 39
    %define AL_PATH_CAP 4096
    %ifndef AL_FILE
    %define AL_FILE "/.baloo_aliases"
    %endif

section .bss
    al_text     resq 1
    al_end      resq 1
    al_path     resb AL_PATH_CAP
    al_temp     resb AL_PATH_CAP + 32

section .rodata
    al_home     db "HOME=", 0
    al_name     db AL_FILE, 0
    al_name_len equ $ - al_name

section .text

load_aliases:
    push    rbx
    mov     rdi, al_home
    mov     rsi, [opt_envp]
    call    __find_env
    test    rax, rax
    jz      .homeless
    mov     rdi, al_path
    mov     rcx, AL_PATH_CAP - al_name_len
.home:
    mov     dl, [rax]
    test    dl, dl
    jz      .named
    mov     [rdi], dl
    inc     rax
    inc     rdi
    dec     rcx
    jnz     .home
    die     1, "HOME is too long"
.homeless:
    die     1, "HOME is not set"
.named:
    mov     rsi, al_name
    mov     ecx, al_name_len
    rep     movsb
    mov     eax, SYS_OPEN
    mov     rdi, al_path
    xor     esi, esi
    xor     edx, edx
    syscall
    test    rax, rax
    js      .missing
    mov     rbx, rax
    mov     rdi, rax
    call    slurp
    mov     [al_text], rax
    add     rdx, rax
    mov     [al_end], rdx
    mov     rdi, rbx
    call    close_in
    mov     rax, [slurp_err]
    test    rax, rax
    js      .error
    mov     rdx, [al_end]               ;so that every line ends in a newline
    cmp     rdx, [al_text]
    je      .out
    cmp     byte [rdx - 1], 10
    je      .out
    mov     byte [rdx], 10
    inc     qword [al_end]
.out:
    pop     rbx
    ret
.missing:
    cmp     rax, -ENOENT
    je      .out
.error:
    mov     rdi, al_path
    call    warn_errno
    finish  1

find_alias:
    mov     r8, [al_text]
    mov     r9, rdi
.line:
    cmp     r8, [al_end]
    jae     .none
    mov     rdi, r8
    mov     rcx, [al_end]
    sub     rcx, r8
    mov     al, 10
    repne   scasb                       ;rdi = the line after
    mov     r10, rdi
    sub     rdi, r8
    dec     rdi                         ;length of this one
    cmp     rdi, rdx
    jbe     .next
    cmp     byte [r8 + rdx], '='
    jne     .next
    mov     r11, rdi
    mov     rsi, r8
    mov     rdi, r9
    mov     rcx, rdx
    repe    cmpsb
    jne     .next
    mov     rax, r8
    mov     rcx, r11
    clc
    ret
.next:
    mov     r8, r10
    jmp     .line
.none:
    stc
    ret

drop_alias:
    mov     rdi, rax
    lea     rsi, [rax + rcx + 1]
    mov     rcx, [al_end]
    sub     rcx, rsi
    rep     movsb
    mov     [al_end], rdi
    ret

save_aliases:
    push    rbx
    mov     rsi, al_path
    mov     rdi, al_temp
.copy:
    lodsb
    stosb
    test    al, al
    jnz     .copy
    lea     rbx, [rdi - 1]
    mov     byte [rbx], '.'
    mov     eax, SYS_GETPID
    syscall
    call    fmt_uint
    lea     rdi, [rbx + 1]
    mov     rcx, rdx
    rep     movsb
    mov     byte [rdi], 0
    mov     eax, SYS_OPEN
    mov     rdi, al_temp
    mov     esi, O_WRONLY | O_CREAT | 0x80 ;O_EXCL
    mov     edx, 0o600
    syscall
    test    rax, rax
    js      .error
    mov     rbx, rax
    mov     rdi, rax
    mov     rsi, [al_text]
    mov     rdx, [al_end]
    sub     rdx, rsi
    call    write_all
    jc      .undo
    mov     rdi, rbx
    call    close_in
    mov     eax, SYS_RENAME
    mov     rdi, al_temp
    mov     rsi, al_path
    syscall
    test    rax, rax
    js      .undo
    pop     rbx
    ret
.undo:
    push    rax
    mov     eax, SYS_UNLINK
    mov     rdi, al_temp
    syscall
    pop     rax
.error:
    mov     rdi, al_path
    call    warn_errno
    finish  1
