; src/logname.asm -- logname(1): print the name the user logged in under.
;
; That is not the effective user, which su and sudo change. The kernel keeps
; the login uid in /proc/self/loginuid; without one (no audit support, or no
; login at all) the terminal on standard input is looked up in utmp.

    %include "include/sysdefs.inc"

    %define PROG "logname"

    %include "include/util.inc"
    %include "include/accounts.inc"

section .bss
    text        resb 32
    line        resb 64
    record      resb UTMP_SIZE

section .rodata
    loginuid    db "/proc/self/loginuid", 0
    fd_path     db "/proc/self/fd/0", 0
    utmp_path   db "/var/run/utmp", 0

section .text
global _start

_start:
    args_init
    call    next_arg
    test    rax, rax
    jnz     .usage
    mov     eax, SYS_OPEN
    mov     rdi, loginuid
    xor     esi, esi
    xor     edx, edx
    syscall
    test    rax, rax
    js      .terminal
    mov     rdi, rax
    xor     eax, eax
    mov     rsi, text
    mov     edx, 31
    syscall
    test    rax, rax
    jle     .terminal
    mov     rdi, text
    call    parse_uint
    jc      .terminal
    mov     ecx, 0xffffffff             ;"not set"
    cmp     rax, rcx
    je      .terminal
    mov     edi, eax
    call    uid_name
    jc      .terminal
    jmp     .print

.terminal:
    mov     eax, SYS_READLINK
    mov     rdi, fd_path
    mov     rsi, line
    mov     edx, 63
    syscall
    test    rax, rax
    js      .none
    mov     byte [line + rax], 0
    cmp     dword [line], "/dev"
    jne     .none
    mov     eax, SYS_OPEN
    mov     rdi, utmp_path
    xor     esi, esi
    xor     edx, edx
    syscall
    test    rax, rax
    js      .none
    mov     rbx, rax
.next:
    xor     eax, eax
    mov     rdi, rbx
    mov     rsi, record
    mov     edx, UTMP_SIZE
    syscall
    cmp     rax, UTMP_SIZE
    jne     .none
    cmp     word [record + UT_TYPE_OFF], USER_PROCESS
    jne     .next
    mov     byte [record + UT_LINE_OFF + UT_LINESIZE], 0
    mov     rdi, record + UT_LINE_OFF
    mov     rsi, line + 5               ;past "/dev/"
    call    streq
    jne     .next
    mov     rsi, record + UT_USER_OFF
    xor     edx, edx
.len:
    cmp     byte [rsi + rdx], 0
    je      .print
    inc     edx
    cmp     edx, UT_NAMESIZE
    jb      .len
.print:
    call    out_buf
    mov     al, 10
    call    out_byte
    finish  0
.none:
    die     1, "no login name"
.usage:
    usage   1, "logname"
