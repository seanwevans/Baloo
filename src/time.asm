; src/time.asm -- time(1): run a command and report how long it took.
; Usage: time [-p] COMMAND [ARG...]
;
; The elapsed, user and system times go to standard error in seconds, in the
; format POSIX gives for -p, which is the only one here. The exit status is the
; command's own: 128 + N when signal N ended it, 127 when it was not found and
; 126 when it could not be run.

    %include "include/sysdefs.inc"

    %define PROG "time"

    %include "include/util.inc"

    %define SIGINT 2
    %define SIGQUIT 3

section .bss
    start       resq 2
    stop        resq 2
    rusage      resb 144
    status      resd 1
    sigact      resq 4                  ;struct kernel_sigaction
    text        resb 32

section .rodata
    optstring   db "p", 0
    real_str    db "real ", 0
    user_str    db "user ", 0
    sys_str     db "sys ", 0

section .text
global _start

_start:
    args_init
.options:
    mov     rdi, optstring
    call    getopt
    cmp     al, 'p'
    je      .options
    test    al, al
    jnz     .usage
    mov     rcx, [opt_idx]
    cmp     rcx, [opt_argc]
    jge     .usage
    mov     rsi, start
    call    now
    mov     eax, SYS_FORK
    syscall
    test    rax, rax
    js      .fail
    jnz     .parent
    mov     rcx, [opt_idx]
    mov     rax, [opt_argv]
    lea     rdi, [rax + rcx*8]
    jmp     exec_or_die
.parent:
    mov     rbx, rax
    mov     qword [sigact], SIG_IGN     ;an interrupt is meant for the command
    mov     edi, SIGINT
    call    ignore
    mov     edi, SIGQUIT
    call    ignore
.wait:
    mov     eax, SYS_WAIT4
    mov     rdi, rbx
    mov     rsi, status
    xor     edx, edx
    mov     r10, rusage
    syscall
    cmp     rax, -EINTR
    je      .wait
    test    rax, rax
    js      .fail
    mov     rsi, stop
    call    now

    mov     rsi, real_str
    call    err_str
    mov     rax, [stop]
    sub     rax, [start]
    mov     rdx, [stop + 8]
    sub     rdx, [start + 8]
    jns     .elapsed
    dec     rax
    add     rdx, 1000000000
.elapsed:
    mov     rcx, rax
    mov     rax, rdx
    xor     edx, edx
    mov     r8d, 10000000               ;hundredths of a second
    div     r8
    call    show
    mov     rsi, user_str
    call    err_str
    mov     rdi, rusage
    call    show_timeval
    mov     rsi, sys_str
    call    err_str
    mov     rdi, rusage + 16
    call    show_timeval

    mov     eax, [status]
    mov     edi, eax
    shr     edi, 8
    and     edi, 0xff
    and     eax, 0x7f
    jz      .exit
    lea     edi, [rax + 128]
.exit:
    mov     eax, SYS_EXIT
    syscall
.fail:
    xor     edi, edi
    call    warn_errno
    finish  1
.usage:
    usage   2, "time [-p] COMMAND [ARG...]"

now:
    mov     eax, SYS_CLOCK_GETTIME
    mov     edi, CLOCK_MONOTONIC
    syscall
    ret

ignore:
    mov     eax, SYS_RT_SIGACTION
    mov     rsi, sigact
    xor     edx, edx
    mov     r10d, 8
    syscall
    ret

show_timeval:
    mov     rcx, [rdi]
    mov     rax, [rdi + 8]
    xor     edx, edx
    mov     r8d, 10000
    div     r8
; show: rcx = seconds, rax = hundredths -> "S.HH" and a newline
show:
    mov     r8d, 10
    xor     edx, edx
    div     r8
    add     al, '0'
    add     dl, '0'
    mov     rdi, text + 24
    mov     byte [rdi], '.'
    mov     [rdi + 1], al
    mov     [rdi + 2], dl
    mov     byte [rdi + 3], 10
    mov     rax, rcx
    call    fmt_uint
    mov     rcx, rdx
    mov     rdi, text + 24
    sub     rdi, rcx
    mov     r9, rdi
    rep     movsb
    mov     rsi, r9
    mov     rdx, text + 28
    sub     rdx, r9
    mov     edi, STDERR_FILENO
    jmp     write_all
