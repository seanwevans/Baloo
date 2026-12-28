; src/tee.asm -- tee(1): copy standard input to standard output and files.
; Usage: tee [-ai] [FILE...]
;   -a  append to the files instead of overwriting them
;   -i  ignore SIGINT
;
; A file that cannot be opened or written is reported and dropped; the copy to
; the others goes on, and the exit status is 1.

    %include "include/sysdefs.inc"

    %define PROG "tee"

    %include "include/util.inc"

    %define BUFFER_SIZE 65536
    %define SIGINT 2

section .bss
    buffer      resb BUFFER_SIZE
    open_flags  resq 1
    sigact      resq 4                  ;struct kernel_sigaction

section .rodata
    optstring   db "ai", 0

section .text
global _start

_start:
    args_init
    mov     qword [open_flags], O_WRONLY | O_CREAT | O_TRUNC
    xor     r14d, r14d                  ;exit status
.options:
    mov     rdi, optstring
    call    getopt
    test    al, al
    jz      .open
    cmp     al, 'a'
    je      .append
    cmp     al, 'i'
    jne     .usage
    mov     qword [sigact], SIG_IGN
    mov     eax, SYS_RT_SIGACTION
    mov     edi, SIGINT
    mov     rsi, sigact
    xor     edx, edx
    mov     r10d, 8
    syscall
    jmp     .options
.append:
    mov     qword [open_flags], O_WRONLY | O_CREAT | O_APPEND
    jmp     .options

; Replace each name with [descriptor], keeping the name for diagnostics: the
; descriptors go in a table on the stack.
.open:
    mov     rax, [opt_argc]
    shl     rax, 3
    sub     rsp, rax
    mov     rbp, rsp                    ;rbp[i] = descriptor for argv[i], or -1
    mov     rbx, [opt_idx]
.open_next:
    cmp     rbx, [opt_argc]
    jge     .read
    mov     rax, [opt_argv]
    mov     rdi, [rax + rbx*8]
    push    rdi
    mov     eax, SYS_OPEN
    mov     rsi, [open_flags]
    mov     edx, 0o666
    syscall
    pop     rdi
    test    rax, rax
    jns     .opened
    call    warn_errno
    mov     r14d, 1
    mov     rax, -1
.opened:
    mov     [rbp + rbx*8], rax
    inc     rbx
    jmp     .open_next

.read:
    xor     eax, eax
    xor     edi, edi
    mov     rsi, buffer
    mov     edx, BUFFER_SIZE
    syscall
    cmp     rax, -EINTR
    je      .read
    test    rax, rax
    jz      .done
    js      .unreadable
    mov     r13, rax
    mov     edi, STDOUT_FILENO
    mov     rsi, buffer
    mov     rdx, r13
    call    write_all
    jc      out_failed
    mov     rbx, [opt_idx]
.write_next:
    cmp     rbx, [opt_argc]
    jge     .read
    mov     rdi, [rbp + rbx*8]
    test    rdi, rdi
    js      .skip
    mov     rsi, buffer
    mov     rdx, r13
    call    write_all
    jnc     .skip
    mov     qword [rbp + rbx*8], -1
    mov     rcx, [opt_argv]
    mov     rdi, [rcx + rbx*8]
    call    warn_errno
    mov     r14d, 1
.skip:
    inc     rbx
    jmp     .write_next
.unreadable:
    xor     edi, edi
    call    warn_errno
    mov     r14d, 1
.done:
    finish  r14

.usage:
    usage   1, "tee [-ai] [FILE...]"
