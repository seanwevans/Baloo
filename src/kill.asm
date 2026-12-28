; src/kill.asm -- kill(1): send signals to processes.
; Usage: kill [-s SIGNAL | -SIGNAL] PID...
;        kill -l [NUMBER | EXIT_STATUS | NAME]...
;   -s  the signal, by name with or without SIG, or by number; TERM by default.
;       0 only checks whether the process can be signalled
;   -l  list the names of signals, or translate one
;
; PID can be negative for a process group, after a signal or "--".

    %include "include/sysdefs.inc"

    %define PROG "kill"

    %include "include/util.inc"

    %define NSIG 31

section .bss
    signal      resq 1
    status      resb 1

section .rodata
names:
    db "HUP", 0, "INT", 0, "QUIT", 0, "ILL", 0, "TRAP", 0, "ABRT", 0, "BUS", 0
    db "FPE", 0, "KILL", 0, "USR1", 0, "SEGV", 0, "USR2", 0, "PIPE", 0
    db "ALRM", 0, "TERM", 0, "STKFLT", 0, "CHLD", 0, "CONT", 0, "STOP", 0
    db "TSTP", 0, "TTIN", 0, "TTOU", 0, "URG", 0, "XCPU", 0, "XFSZ", 0
    db "VTALRM", 0, "PROF", 0, "WINCH", 0, "IO", 0, "PWR", 0, "SYS", 0

section .text
global _start

; rbx = next argument
_start:
    args_init
    mov     qword [signal], 15
    mov     rbx, [opt_argv]
    add     rbx, 8
    mov     rdi, [rbx]
    test    rdi, rdi
    jz      .usage
    cmp     byte [rdi], '-'
    jne     .pids
    add     rbx, 8
    inc     rdi
    cmp     word [rdi], 's'             ;and the end of the string
    je      .separate
    cmp     word [rdi], 'l'
    je      list
    cmp     word [rdi], '-'
    je      .pids
    cmp     byte [rdi], 's'             ;-sTERM; names are in upper case
    jne     .signal
    inc     rdi
    jmp     .signal
.separate:
    mov     rdi, [rbx]
    test    rdi, rdi
    jz      .usage
    add     rbx, 8
.signal:
    call    signal_number
    jc      .badsignal
    mov     [signal], rax
    mov     rdi, [rbx]
    test    rdi, rdi
    jz      .usage
    cmp     word [rdi], "--"
    jne     .pids
    cmp     byte [rdi + 2], 0
    jne     .pids
    add     rbx, 8
.pids:
    cmp     qword [rbx], 0
    je      .usage
.pid:
    mov     rdi, [rbx]
    call    parse_int
    jc      .badpid
    movsxd  rcx, eax
    cmp     rcx, rax
    jne     .badpid
    mov     rdi, rax
    mov     rsi, [signal]
    mov     eax, SYS_KILL
    syscall
    test    rax, rax
    jns     .next
    mov     rdi, [rbx]
    call    warn_errno
    jmp     .failed
.badpid:
    mov     rsi, .program
    call    err_str
    mov     rsi, [rbx]
    call    err_str
    mov     rsi, .notpid
    call    err_str
.failed:
    mov     byte [status], 1
.next:
    add     rbx, 8
    cmp     qword [rbx], 0
    jne     .pid
    movzx   edi, byte [status]
    jmp     finish_rdi
.badsignal:
    die     1, "invalid signal"
.usage:
    usage   1, "kill [-s SIGNAL | -SIGNAL] PID... | -l [SIGNAL]..."
.program:
    db PROG, ": ", 0
.notpid:
    db ": invalid process id", 10, 0

; signal_number: the signal that the string rdi names -> rax. CF set for none.
signal_number:
    movzx   eax, byte [rdi]
    sub     eax, '0'
    cmp     eax, 9
    ja      .name
    call    parse_uint
    jc      .out
    cmp     rax, 65                     ;real-time ones have no names here
    cmc
.out:
    ret
.name:
    mov     eax, [rdi]
    and     eax, 0xDFDFDF
    cmp     eax, "SIG"
    jne     .search
    add     rdi, 3
.search:
    mov     rsi, names
    mov     eax, 1
.next:
    xor     ecx, ecx
.char:
    mov     dl, [rdi + rcx]
    cmp     dl, 'a'
    jb      .compare
    cmp     dl, 'z'
    ja      .compare
    sub     dl, 32
.compare:
    cmp     dl, [rsi + rcx]
    jne     .skip
    inc     ecx
    test    dl, dl
    jnz     .char
    clc
    ret
.skip:
    inc     rsi
    cmp     byte [rsi - 1], 0
    jne     .skip
    inc     eax
    cmp     eax, NSIG
    jbe     .next
    stc
    ret

; list: the rest of the program for -l
list:
    cmp     qword [rbx], 0
    jne     .translate
    mov     r12d, 1
.all:
    mov     eax, r12d
    call    .print
    inc     r12d
    cmp     r12d, NSIG
    jbe     .all
    finish  0
.translate:
    mov     rdi, [rbx]
    test    rdi, rdi
    jz      .done
    add     rbx, 8
    movzx   eax, byte [rdi]
    sub     eax, '0'
    cmp     eax, 9
    ja      .byname
    call    parse_uint
    jc      .bad
    cmp     rax, 128                    ;the exit status after a signal
    jbe     .number
    sub     rax, 128
.number:
    lea     rcx, [rax - 1]
    cmp     rcx, NSIG
    jae     .bad
    call    .print
    jmp     .translate
.byname:
    call    signal_number
    jc      .bad
    call    out_uint
    mov     al, 10
    call    out_byte
    jmp     .translate
.done:
    movzx   edi, byte [status]
    jmp     finish_rdi
.bad:
    call    out_flush
    mov     rsi, .badsignal
    call    err_str
    mov     byte [status], 1
    jmp     .translate
.badsignal:
    db PROG, ": invalid signal", 10, 0
.print:                                 ;the name of signal eax
    mov     rsi, names
.skip:
    dec     eax
    jz      .found
.byte:
    inc     rsi
    cmp     byte [rsi - 1], 0
    jne     .byte
    jmp     .skip
.found:
    call    out_str
    mov     al, 10
    jmp     out_byte
