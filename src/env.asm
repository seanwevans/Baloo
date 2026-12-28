; src/env.asm -- env(1): run a program in a modified environment, or print it.
; Usage: env [-i0] [-u NAME]... [-C DIR] [-] [NAME=VALUE...] [COMMAND [ARG...]]
;   -i, -    start from an empty environment
;   -u NAME  leave NAME out
;   -C DIR   change to DIR first
;   -0       end each printed entry with a NUL instead of a newline
;
; Exits 127 when COMMAND is not found, 126 when it cannot be run, and 125 when
; env itself fails.

    %include "include/sysdefs.inc"

    %define PROG "env"

    %include "include/util.inc"

section .rodata
    optstring   db "iu:C:0", 0

section .text
global _start

; The new environment is built on the stack: every inherited entry, then every
; NAME=VALUE, can never need more slots than there are entries and arguments.
; r12 = that array, r13 = entries in it.
_start:
    args_init
    mov     rbx, [opt_envp]
    xor     ecx, ecx
.count:
    inc     ecx
    cmp     qword [rbx + rcx*8 - 8], 0
    jne     .count
    add     rcx, [opt_argc]
    shl     rcx, 3
    sub     rsp, rcx
    and     rsp, -16
    mov     r12, rsp
    xor     r13d, r13d
.inherit:
    mov     rax, [rbx + r13*8]
    test    rax, rax
    jz      .options
    mov     [r12 + r13*8], rax
    inc     r13
    jmp     .inherit

.options:
    xor     r14d, r14d                  ;what ends a line
    mov     r14b, 10
    xor     r15d, r15d                  ;directory
.option:
    mov     rdi, optstring
    call    getopt
    test    al, al
    jz      .parsed
    cmp     al, 'i'
    je      .empty
    cmp     al, 'u'
    je      .unset
    cmp     al, 'C'
    je      .dir
    cmp     al, '0'
    jne     .usage
    xor     r14d, r14d
    jmp     .option
.empty:
    xor     r13d, r13d
    jmp     .option
.dir:
    mov     r15, [opt_arg]
    jmp     .option
.unset:
    mov     rbx, [opt_arg]
    call    remove
    jmp     .option

.parsed:
    mov     rcx, [opt_idx]
    cmp     rcx, [opt_argc]
    jge     .assigned
    mov     rax, [opt_argv]
    mov     rbx, [rax + rcx*8]
    cmp     word [rbx], '-'             ;a bare "-" is -i
    jne     .assignments
    xor     r13d, r13d
    inc     qword [opt_idx]
.assignments:
    call    next_arg
    test    rax, rax
    jz      .assigned
    mov     rbx, rax
.equals:
    mov     cl, [rax]
    inc     rax
    cmp     cl, '='
    je      .assign
    test    cl, cl
    jnz     .equals
    dec     qword [opt_idx]             ;no "=": this is the command
    jmp     .assigned
.assign:
    call    remove
    mov     [r12 + r13*8], rbx
    inc     r13
    jmp     .assignments

.assigned:
    mov     qword [r12 + r13*8], 0
    mov     [opt_envp], r12
    test    r15, r15
    jz      .run
    mov     eax, SYS_CHDIR
    mov     rdi, r15
    syscall
    test    rax, rax
    jns     .run
    mov     rdi, r15
    call    warn_errno
    finish  125
.run:
    mov     rcx, [opt_idx]
    cmp     rcx, [opt_argc]
    jge     .print
    test    r14d, r14d
    jz      .nul_command
    mov     rax, [opt_argv]
    lea     rdi, [rax + rcx*8]
    jmp     exec_or_die
.print:
    mov     rsi, [r12]
    test    rsi, rsi
    jz      .done
    add     r12, 8
    call    out_str
    mov     al, r14b
    call    out_byte
    jmp     .print
.done:
    finish  0
.nul_command:
    die     125, "-0 cannot be used with a command"
.usage:
    usage   125, "env [-i0] [-u NAME] [-C DIR] [NAME=VALUE...] [COMMAND [ARG...]]"

; remove: drop the entries of [r12], r13 whose name is rbx (up to its '=')
remove:
    xor     r8d, r8d                    ;reading
    xor     r9d, r9d                    ;writing
.next:
    cmp     r8, r13
    jae     .out
    mov     rdi, [r12 + r8*8]
    inc     r8
    xor     ecx, ecx
.cmp:
    mov     al, [rbx + rcx]
    mov     dl, [rdi + rcx]
    test    al, al
    jz      .end
    cmp     rcx, 0
    je      .in                         ;a name may start with '='
    cmp     al, '='
    je      .end
.in:
    cmp     al, dl
    jne     .keep
    inc     rcx
    jmp     .cmp
.end:
    cmp     dl, '='
    je      .next
.keep:
    mov     [r12 + r9*8], rdi
    inc     r9
    jmp     .next
.out:
    mov     r13, r9
    ret
