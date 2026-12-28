; src/stdbuf.asm -- stdbuf(1): run a command with other stdio buffering.
; Usage: stdbuf [-i MODE] [-o MODE] [-e MODE] COMMAND [ARG...]
; MODE is 0 (unbuffered), L (line buffered, not for -i) or a size in bytes with
; an optional K, M or G.
;
; Buffering happens inside the command's C library, so it takes code in that
; process to change it. As coreutils does, the modes are passed in _STDBUF_I,
; _STDBUF_O and _STDBUF_E for coreutils' own libstdbuf.so, which is preloaded
; when it is installed. Without it, the command runs with its usual buffering.

    %include "include/sysdefs.inc"

    %define PROG "stdbuf"

    %include "include/util.inc"

    %define VAR_CAP 48

section .bss
    var_i       resb VAR_CAP            ;"_STDBUF_I=MODE"
    var_o       resb VAR_CAP
    var_e       resb VAR_CAP

section .rodata
    optstring   db "i:o:e:", 0
    preload_1   db "LD_PRELOAD=/usr/libexec/coreutils/libstdbuf.so", 0
    preload_2   db "LD_PRELOAD=/usr/lib/x86_64-linux-gnu/coreutils/libstdbuf.so", 0
    preload_3   db "LD_PRELOAD=/usr/lib/coreutils/libstdbuf.so", 0
    preload_4   db "LD_PRELOAD=/usr/lib64/coreutils/libstdbuf.so", 0
    align 8
    preloads    dq preload_1, preload_2, preload_3, preload_4, 0
    ldp_key     db "LD_PRELOAD=", 0
    ldp_keylen  equ $ - ldp_key - 1

section .text
global _start

_start:
    args_init
.options:
    mov     rdi, optstring
    call    getopt
    test    al, al
    jz      .parsed
    mov     rdi, var_i
    mov     dl, 'I'
    cmp     al, 'i'
    je      .set
    mov     rdi, var_o
    mov     dl, 'O'
    cmp     al, 'o'
    je      .set
    mov     rdi, var_e
    mov     dl, 'E'
    cmp     al, 'e'
    jne     .usage
.set:
    mov     rax, "_STDBUF_"
    mov     [rdi], rax
    mov     [rdi + 8], dl
    mov     byte [rdi + 9], '='
    add     rdi, 10
    mov     rsi, [opt_arg]
    call    mode
    jnc     .options
    die     125, "invalid mode"

.parsed:
    mov     rax, [opt_argc]
    cmp     [opt_idx], rax
    jge     .usage
    mov     al, [var_i]
    or      al, [var_o]
    or      al, [var_e]
    jz      .nomode

; build the environment on the stack: up to four new entries, then the old ones
    mov     rbx, [opt_envp]
    xor     ecx, ecx
.count:
    inc     ecx
    cmp     qword [rbx + rcx*8 - 8], 0
    jne     .count
    lea     rcx, [rcx*8 + 40]
    sub     rsp, rcx
    and     rsp, -16
    mov     r12, rsp
    mov     r13, r12
    mov     rax, var_i
    call    add_var
    mov     rax, var_o
    call    add_var
    mov     rax, var_e
    call    add_var
    mov     r14, preloads
.library:
    mov     r15, [r14]
    add     r14, 8
    test    r15, r15
    jz      .inherit
    mov     eax, SYS_ACCESS
    lea     rdi, [r15 + ldp_keylen]
    mov     esi, R_OK
    syscall
    test    rax, rax
    jnz     .library
    mov     [r13], r15
    add     r13, 8
.inherit:
    mov     rax, [rbx]
    add     rbx, 8
    test    rax, rax
    jz      .built
    test    r15, r15                    ;ours replaces any LD_PRELOAD
    jz      .keep
    mov     rsi, ldp_key
    mov     rdi, rax
    mov     ecx, ldp_keylen
    repe    cmpsb
    je      .inherit
.keep:
    mov     [r13], rax
    add     r13, 8
    jmp     .inherit
.built:
    mov     qword [r13], 0
    mov     [opt_envp], r12
    mov     rcx, [opt_idx]
    mov     rax, [opt_argv]
    lea     rdi, [rax + rcx*8]
    jmp     exec_or_die
.nomode:
    warnx   "you must specify a buffering mode option"
.usage:
    usage   125, "stdbuf [-i MODE] [-o MODE] [-e MODE] COMMAND [ARG...]"

add_var:
    cmp     byte [rax], 0
    je      .out
    mov     [r13], rax
    add     r13, 8
.out:
    ret

; mode: rsi = MODE, dl = stream letter; writes its value at rdi. CF when bad.
mode:
    push    rbx
    push    r12
    mov     rbx, rdi
    mov     al, [rsi]
    cmp     al, 'L'
    jne     .size
    cmp     byte [rsi + 1], 0
    jne     .bad
    cmp     dl, 'I'                     ;meaningless on input
    je      .bad
    mov     word [rbx], 'L'
    jmp     .ok
.size:
    xor     eax, eax
    mov     r8d, 10
    movzx   ecx, byte [rsi]
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .bad
.digit:
    movzx   ecx, byte [rsi]
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .suffix
    mul     r8
    jc      .bad
    add     rax, rcx
    jc      .bad
    inc     rsi
    jmp     .digit
.suffix:
    mov     r12b, [rsi]
    xor     ecx, ecx
    test    r12b, r12b
    jz      .scaled
    cmp     byte [rsi + 1], 0
    jne     .bad
    mov     ecx, 10
    cmp     r12b, 'K'
    je      .scaled
    cmp     r12b, 'k'
    je      .scaled
    mov     ecx, 20
    cmp     r12b, 'M'
    je      .scaled
    mov     ecx, 30
    cmp     r12b, 'G'
    jne     .bad
.scaled:
    mov     rdx, rax
    shl     rdx, cl
    mov     r8, rdx
    shr     r8, cl
    cmp     r8, rax
    jne     .bad
    mov     rax, rdx
    call    fmt_uint
    mov     rdi, rbx
    mov     rcx, rdx
    rep     movsb
    mov     byte [rdi], 0
.ok:
    clc
    jmp     .out
.bad:
    stc
.out:
    pop     r12
    pop     rbx
    ret
