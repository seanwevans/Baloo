; src/crontab.asm -- crontab(1): keep a table of commands to run.
; Usage: crontab [FILE | -]
;        crontab -l | -r
;   -l  print the table
;   -r  remove it
;
; The table is kept in $HOME/.baloo_crontab. Nothing here runs the commands.

    %include "include/sysdefs.inc"

    %define PROG "crontab"

    %include "include/util.inc"
    %include "include/slurp.inc"

    %define SYS_RENAME_ID 82
    %define PATHCAP 4096

section .bss
    path        resb PATHCAP
    new_path    resb PATHCAP
    out_fd      resq 1

section .rodata
    optstring   db "lr", 0
    dash        db "-", 0
    suffix      db "/.baloo_crontab", 0
    new_suffix  db ".new", 0

section .text
global _start

_start:
    args_init
    xor     ebx, ebx
.options:
    mov     rdi, optstring
    call    getopt
    test    al, al
    jz      .parsed
    cmp     al, '?'
    je      .usage
    test    bl, bl                      ;only one of them
    jnz     .usage
    mov     bl, al
    jmp     .options
.parsed:
    call    make_paths
    call    next_arg
    mov     r12, rax
    test    rax, rax
    jz      .noargs
    test    bl, bl
    jnz     .usage
    call    next_arg
    test    rax, rax
    jnz     .usage
.noargs:
    cmp     bl, 'l'
    je      .list
    cmp     bl, 'r'
    je      .remove

    test    r12, r12                    ;read all of it before changing anything
    jnz     .install
    mov     r12, dash
.install:
    mov     rdi, r12
    call    open_in
    jc      .failed
    mov     rdi, rax
    call    slurp
    mov     rax, [slurp_err]
    test    rax, rax
    js      .unreadable
    mov     eax, SYS_OPEN
    mov     rdi, new_path
    mov     esi, O_WRONLY | O_CREAT | O_TRUNC
    mov     edx, 0o600
    syscall
    test    rax, rax
    js      .badnew
    mov     [out_fd], rax
    mov     rdi, rax
    mov     rsi, [slurp_ptr]
    mov     rdx, [slurp_len]
    call    write_all
    jc      .unwritten
    mov     eax, SYS_CLOSE
    mov     rdi, [out_fd]
    syscall
    test    rax, rax
    js      .unwritten
    mov     eax, SYS_RENAME_ID
    mov     rdi, new_path
    mov     rsi, path
    syscall
    test    rax, rax
    js      .unwritten
    finish  0
.unwritten:
    push    rax
    mov     eax, SYS_UNLINK
    mov     rdi, new_path
    syscall
    pop     rax
.badnew:
    mov     r12, new_path
    jmp     .unreadable

.list:
    mov     eax, SYS_OPEN
    mov     rdi, path
    xor     esi, esi
    syscall
    cmp     rax, -ENOENT
    je      .none
    mov     r12, path
    test    rax, rax
    js      .unreadable
    mov     rdi, rax
    call    slurp
    mov     rax, [slurp_err]
    test    rax, rax
    js      .unreadable
    mov     rsi, [slurp_ptr]
    mov     rdx, [slurp_len]
    call    out_buf
    finish  0
.none:
    die     1, "there is no crontab"

.remove:
    mov     r12, path
    mov     eax, SYS_UNLINK
    mov     rdi, path
    syscall
    cmp     rax, -ENOENT
    je      .done
    test    rax, rax
    js      .unreadable
.done:
    finish  0
.unreadable:
    mov     rdi, r12
    call    warn_errno
.failed:
    finish  1
.usage:
    usage   1, "crontab [FILE | - | -l | -r]"

; make_paths: set [path] and [new_path]
make_paths:
    mov     rdx, [opt_envp]
.variable:
    mov     rsi, [rdx]
    add     rdx, 8
    test    rsi, rsi
    jz      .nohome
    cmp     dword [rsi], "HOME"
    jne     .variable
    cmp     byte [rsi + 4], '='
    jne     .variable
    add     rsi, 5
    cmp     byte [rsi], 0
    je      .nohome
    mov     rdi, path
.copy:
    lodsb
    test    al, al
    jz      .suffix
    stosb
    cmp     rdi, path + PATHCAP - 32
    jb      .copy
    die     1, "HOME is too long"
.nohome:
    die     1, "HOME is not set"
.suffix:
    mov     rsi, suffix
    call    .append
    mov     rsi, path
    mov     rdi, new_path
    call    .append
    mov     rsi, new_suffix
.append:                                ;rdi stays at the end of the string
    lodsb
    mov     [rdi], al
    test    al, al
    jz      .out
    inc     rdi
    jmp     .append
.out:
    ret
