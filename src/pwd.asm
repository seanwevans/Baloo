; src/pwd.asm -- pwd(1): print the working directory.
; Usage: pwd [-L|-P]
;   -L  use $PWD when it is an absolute name of this directory without "." or
;       ".." components, so symbolic links in it are kept
;   -P  print the name with symbolic links resolved (the default)

    %include "include/sysdefs.inc"

    %define PROG "pwd"

    %include "include/util.inc"

    %define PATH_CAP 65536              ;the kernel accepts up to one page less

section .bss
    path        resb PATH_CAP
    stat_dot    resb 144
    stat_env    resb 144

section .rodata
    optstring   db "LP", 0
    pwd_key     db "PWD=", 0
    dot         db ".", 0

section .text
global _start

_start:
    args_init
    xor     ebx, ebx
.options:
    mov     rdi, optstring
    call    getopt
    test    al, al
    jz      .go
    cmp     al, '?'
    je      .usage
    mov     bl, al
    jmp     .options
.go:
    cmp     bl, 'L'
    jne     .physical
    mov     rdi, pwd_key
    mov     rsi, [opt_envp]
    call    __find_env
    test    rax, rax
    jz      .physical
    mov     r12, rax
    call    plain_absolute
    jc      .physical
    mov     eax, SYS_STAT
    mov     rdi, r12
    mov     rsi, stat_env
    syscall
    test    rax, rax
    js      .physical
    mov     eax, SYS_STAT
    mov     rdi, dot
    mov     rsi, stat_dot
    syscall
    test    rax, rax
    js      .physical
    mov     rax, [stat_env]             ;same device and inode?
    cmp     rax, [stat_dot]
    jne     .physical
    mov     rax, [stat_env + 8]
    cmp     rax, [stat_dot + 8]
    jne     .physical
    mov     rsi, r12
    jmp     .print
.physical:
    mov     eax, SYS_GETCWD
    mov     rdi, path
    mov     esi, PATH_CAP
    syscall
    test    rax, rax
    js      .fail
    mov     rsi, path
.print:
    call    out_str
    mov     al, 10
    call    out_byte
    finish  0
.fail:
    xor     edi, edi
    call    warn_errno
    finish  1
.usage:
    usage   1, "pwd [-L|-P]"

; plain_absolute: rax = path; CF clear when it is absolute with no "." or ".."
plain_absolute:
    cmp     byte [rax], '/'
    jne     .no
.next:
    cmp     byte [rax], 0
    je      .yes
    inc     rax
    cmp     byte [rax - 1], '/'
    jne     .next
    mov     rcx, rax
    cmp     byte [rcx], '.'
    jne     .next
    inc     rcx
    cmp     byte [rcx], '.'
    jne     .end
    inc     rcx
.end:
    cmp     byte [rcx], 0
    je      .no
    cmp     byte [rcx], '/'
    jne     .next
.no:
    stc
    ret
.yes:
    clc
    ret
