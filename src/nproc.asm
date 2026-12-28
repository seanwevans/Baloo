; src/nproc.asm -- nproc(1): print how many processors this process may use.
; Usage: nproc [--ignore=N]
; --ignore leaves N of them out, but never reports fewer than one.

    %include "include/sysdefs.inc"

    %define PROG "nproc"

    %include "include/util.inc"

    %define SYS_SCHED_GETAFFINITY 204
    %define CPUSET_SIZE 8192            ;65536 processors

section .bss
    cpuset      resb CPUSET_SIZE

section .rodata
    ignore_opt  db "--ignore="
    ignore_len  equ $ - ignore_opt

section .text
global _start

_start:
    args_init
    xor     r12d, r12d                  ;processors to leave out
.args:
    call    next_arg
    test    rax, rax
    jz      .query
    mov     rdi, rax
    mov     rsi, ignore_opt
    mov     ecx, ignore_len
    repe    cmpsb
    jne     .usage
    call    parse_uint
    jc      .usage
    mov     r12, rax
    jmp     .args
.query:
    mov     eax, SYS_SCHED_GETAFFINITY
    xor     edi, edi
    mov     esi, CPUSET_SIZE
    mov     rdx, cpuset
    syscall
    test    rax, rax                    ;bytes the kernel filled in
    js      .fail
    xor     ebx, ebx
    xor     ecx, ecx
.count:
    popcnt  rdx, [cpuset + rcx]
    add     rbx, rdx
    add     rcx, 8
    cmp     rcx, rax
    jb      .count
    mov     eax, 1
    sub     rbx, r12
    cmovbe  rbx, rax
    mov     rax, rbx
    call    out_uint
    mov     al, 10
    call    out_byte
    finish  0
.fail:
    xor     edi, edi
    call    warn_errno
    finish  1
.usage:
    usage   1, "nproc [--ignore=N]"
