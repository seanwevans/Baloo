; src/nohup.asm -- nohup(1): run a command that survives a hangup.
; Usage: nohup COMMAND [ARG...]
;
; Only descriptors that are terminals are touched: standard input is replaced
; by an unreadable /dev/null, standard output is appended to nohup.out (or
; $HOME/nohup.out when that cannot be opened), and standard error follows
; standard output. Exits 127 when the command is not found, 126 when it cannot
; be run, and 125 when nohup itself fails.

    %include "include/sysdefs.inc"

    %define PROG "nohup"

    %include "include/util.inc"

    %define TCGETS 0x5401
    %define PATH_CAP 4096

section .bss
    termios     resb 64
    sigact      resq 4                  ;struct kernel_sigaction
    path        resb PATH_CAP

section .rodata
    dev_null    db "/dev/null", 0
    out_name    db "nohup.out", 0
    home_key    db "HOME=", 0

section .text
global _start

_start:
    args_init
    cmp     qword [opt_argc], 2
    jl      .usage
    xor     edi, edi
    call    is_terminal
    jc      .output
    mov     eax, SYS_CLOSE
    xor     edi, edi
    syscall
    mov     eax, SYS_OPEN               ;takes the lowest free descriptor, 0
    mov     rdi, dev_null
    mov     esi, O_WRONLY
    xor     edx, edx
    syscall
.output:
    mov     edi, STDOUT_FILENO
    call    is_terminal
    jc      .errors
    mov     rbx, out_name
    call    open_output
    jns     .opened
    mov     r12, rax
    call    home_name
    jc      .fail
    call    open_output
    js      .fail
.opened:
    push    rax
    warnx   "appending output to nohup.out"
    pop     rbx
    mov     eax, SYS_DUP2
    mov     rdi, rbx
    mov     esi, STDOUT_FILENO
    syscall
    mov     eax, SYS_CLOSE
    mov     rdi, rbx
    syscall
.errors:
    mov     edi, STDERR_FILENO
    call    is_terminal
    jc      .ignore
    mov     eax, SYS_DUP2
    mov     edi, STDOUT_FILENO
    mov     esi, STDERR_FILENO
    syscall
.ignore:
    mov     qword [sigact], SIG_IGN
    mov     eax, SYS_RT_SIGACTION
    mov     edi, SIGHUP
    mov     rsi, sigact
    xor     edx, edx
    mov     r10d, 8
    syscall
    mov     rdi, [opt_argv]
    add     rdi, 8
    jmp     exec_or_die
.fail:
    mov     rax, r12
    mov     rdi, out_name
    call    warn_errno
    finish  125
.usage:
    usage   125, "nohup COMMAND [ARG...]"

is_terminal:                            ;edi = fd -> CF clear when it is one
    mov     eax, SYS_IOCTL
    mov     esi, TCGETS
    mov     rdx, termios
    syscall
    neg     rax                         ;CF set unless it was 0
    ret

open_output:                            ;rbx = path -> rax, SF set on failure
    mov     eax, SYS_OPEN
    mov     rdi, rbx
    mov     esi, O_WRONLY | O_CREAT | O_APPEND
    mov     edx, 0o600
    syscall
    test    rax, rax
    ret

home_name:                              ;-> rbx = "$HOME/nohup.out", CF when not
    mov     rdi, home_key
    mov     rsi, [opt_envp]
    call    __find_env
    test    rax, rax
    jz      .none
    mov     rsi, rax
    mov     rdi, path
.copy:
    cmp     rdi, path + PATH_CAP - 16
    jae     .none
    lodsb
    stosb
    test    al, al
    jnz     .copy
    mov     byte [rdi - 1], '/'
    mov     rsi, out_name
    mov     ecx, 10
    rep     movsb
    mov     rbx, path
    clc
    ret
.none:
    stc
    ret
