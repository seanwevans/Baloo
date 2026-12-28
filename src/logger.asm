; src/logger.asm -- logger(1): make an entry in the system log.
; Usage: logger [-s] [-t TAG] [MESSAGE...]
;   -s      write the message to standard error as well
;   -t TAG  label the entry TAG instead of the user name
;
; The words of MESSAGE are joined with spaces; without any, each line of
; standard input is logged. An entry goes to the syslog socket /dev/log, or
; the kernel log when nothing listens there, or as a last resort to standard
; output, so a message is never lost silently.

    %include "include/sysdefs.inc"

    %define PROG "logger"

    %include "include/util.inc"
    %include "include/lines.inc"
    %include "include/accounts.inc"

    %define AF_UNIX 1
    %define SOCK_DGRAM 2
    %define SYS_CONNECT 42
    %define ENTRY_CAP 8192

section .bss
    entry       resb ENTRY_CAP
    entry_len   resq 1
    tag         resq 1
    tag_len     resq 1
    log_fd      resq 1
    reader      resb LR_SIZE

section .rodata
    optstring   db "st:", 0
    kmsg        db "/dev/kmsg", 0
    priority    db "<13>"               ;user.notice
    log_addr    dw AF_UNIX
    db "/dev/log", 0
    log_addrlen equ $ - log_addr

section .text
global _start

_start:
    args_init
    xor     r14d, r14d                  ;-s
.options:
    mov     rdi, optstring
    call    getopt
    test    al, al
    jz      .parsed
    cmp     al, 's'
    je      .echo
    cmp     al, 't'
    jne     .usage
    mov     rsi, [opt_arg]
    mov     [tag], rsi
    call    strlen
    mov     [tag_len], rbx
    jmp     .options
.echo:
    inc     r14d
    jmp     .options
.parsed:
    cmp     qword [tag], 0
    jne     .tagged
    mov     eax, SYS_GETUID
    syscall
    mov     edi, eax
    call    uid_name
    jnc     .named
    mov     rsi, util_prog
    mov     edx, 6
.named:
    mov     [tag], rsi
    mov     [tag_len], rdx
.tagged:
    call    open_log
    call    next_arg
    test    rax, rax
    jz      .stdin

    call    start_entry
.word:
    mov     rsi, rax
    call    strlen
    mov     rdx, rbx
    call    add_entry
    call    next_arg
    test    rax, rax
    jz      .joined
    push    rax
    mov     byte [num_buf], ' '
    mov     rsi, num_buf
    mov     edx, 1
    call    add_entry
    pop     rax
    jmp     .word
.joined:
    call    send_entry
    finish  0

.stdin:
    mov     rdi, reader
    call    lr_next
    jc      .done
    mov     r12, rsi
    mov     r13, rdx
    call    start_entry
    mov     rsi, r12
    mov     rdx, r13
    call    add_entry
    call    send_entry
    jmp     .stdin
.done:
    finish  0
.usage:
    usage   1, "logger [-s] [-t TAG] [MESSAGE...]"

open_log:
    push    rbx
    mov     eax, SYS_SOCKET
    mov     edi, AF_UNIX
    mov     esi, SOCK_DGRAM
    xor     edx, edx
    syscall
    test    rax, rax
    js      .kmsg
    mov     rbx, rax
    mov     eax, SYS_CONNECT
    mov     rdi, rbx
    mov     rsi, log_addr
    mov     edx, log_addrlen
    syscall
    test    rax, rax
    jz      .have
    mov     eax, SYS_CLOSE
    mov     rdi, rbx
    syscall
.kmsg:
    mov     eax, SYS_OPEN
    mov     rdi, kmsg
    mov     esi, O_WRONLY
    xor     edx, edx
    syscall
    mov     rbx, rax
    test    rax, rax
    jns     .have
    mov     ebx, STDOUT_FILENO
.have:
    mov     [log_fd], rbx
    pop     rbx
    ret

start_entry:                            ;"<13>TAG: "; preserves rax
    push    rax
    mov     qword [entry_len], 0
    mov     rsi, priority
    mov     edx, 4
    call    add_entry
    mov     rsi, [tag]
    mov     rdx, [tag_len]
    call    add_entry
    mov     rsi, util_colon
    mov     edx, 2
    call    add_entry
    pop     rax
    ret

add_entry:                              ;rsi, rdx; what does not fit is cut off
    mov     rdi, [entry_len]
    mov     ecx, ENTRY_CAP - 1          ;room for a newline
    sub     rcx, rdi
    cmp     rcx, rdx
    cmova   rcx, rdx
    add     [entry_len], rcx
    add     rdi, entry
    rep     movsb
    ret

send_entry:
    mov     rdx, [entry_len]
    mov     byte [entry + rdx], 10
    test    r14d, r14d
    jz      .log
    sub     edx, 3                      ;no "<13>", but with the newline
    mov     edi, STDERR_FILENO
    mov     rsi, entry + 4
    call    write_all
.log:
    mov     rsi, entry
    mov     rdx, [entry_len]
    mov     rdi, [log_fd]
    cmp     rdi, STDOUT_FILENO
    jne     .send
    add     rsi, 4
    sub     rdx, 3
.send:
    call    write_all
    jnc     .out
    xor     edi, edi
    call    warn_errno
    finish  1
.out:
    ret
