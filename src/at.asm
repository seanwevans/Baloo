; src/at.asm -- at(1): run commands from standard input after a delay.
; Usage: at SECONDS
;
; There is no spool or daemon behind this: it waits in the foreground and then
; becomes the shell that runs the commands.

    %include "include/sysdefs.inc"

    %define PROG "at"

    %include "include/util.inc"
    %include "include/shellcmd.inc"

    %define SYS_NANOSLEEP 35

section .bss
    timespec    resq 2

section .text
global _start

_start:
    args_init
    cmp     qword [opt_argc], 2
    jne     .usage
    call    next_arg
    mov     rdi, rax
    call    parse_int
    jc      .usage
    test    rax, rax
    js      .usage
    mov     [timespec], rax
    call    read_commands
.sleep:
    mov     eax, SYS_NANOSLEEP
    mov     rdi, timespec
    mov     rsi, timespec               ;resume where a signal cut it short
    syscall
    cmp     rax, -EINTR
    je      .sleep
    jmp     run_commands
.usage:
    usage   1, "at SECONDS"
