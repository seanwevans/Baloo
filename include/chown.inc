; include/chown.inc -- what chown(1) and chgrp(1) have in common.
;
;   chown_files   apply [new_uid] and [new_gid] to the operands left, and exit.
;                 -1 leaves an id alone. Use chown_option for the options.
;   chown_option  al = an option letter from CHOWN_OPTIONS. CF set when it is
;                 not one of them.
;
; Links are followed unless -h is given, or -R without -H or -L. Needs
; util.inc.

    %include "include/walk.inc"

    %define CHOWN_OPTIONS "HLPRfhv"
    %define SYS_LCHOWN 94

section .bss
    new_uid     resd 1
    new_gid     resd 1
    chown_spec  resq 1                  ;as given, for -v
    chown_walk  resd 1                  ;WALK_ flags
    chown_h     resb 1
    chown_f     resb 1
    chown_v     resb 1
    chown_bad   resb 1

section .rodata
    chown_name  db PROG, 0

section .text

chown_option:
    cmp     al, 'R'
    je      .recurse
    cmp     al, 'h'
    je      .link
    cmp     al, 'f'
    je      .quiet
    cmp     al, 'v'
    je      .verbose
    mov     ecx, WALK_OPERAND
    cmp     al, 'H'
    je      .follow
    mov     ecx, WALK_ALL
    cmp     al, 'L'
    je      .follow
    xor     ecx, ecx
    cmp     al, 'P'
    je      .follow
    stc
    ret
.follow:                                ;the last of -H, -L and -P counts
    and     dword [chown_walk], WALK_RECURSE
    or      [chown_walk], ecx
    ret
.recurse:
    or      dword [chown_walk], WALK_RECURSE
    ret
.link:
    mov     byte [chown_h], 1
    clc
    ret
.quiet:
    mov     byte [chown_f], 1
    clc
    ret
.verbose:
    mov     byte [chown_v], 1
    clc
    ret

chown_files:
    mov     esi, [chown_walk]
    test    esi, WALK_RECURSE
    jnz     .set
    xor     esi, esi                    ;the rest is for -R only
    cmp     byte [chown_h], 0
    jne     .set
    mov     esi, WALK_ALL
.set:
    mov     r13d, esi
    mov     qword [walk_pre], chown_one
    mov     qword [walk_post], .nothing
.file:
    call    next_arg
    test    rax, rax
    jz      .done
    mov     rdi, rax
    mov     esi, r13d
    call    walk
    jmp     .file
.done:
    movzx   edi, byte [walk_failed]
    or      dil, [chown_bad]
    jmp     finish_rdi
.nothing:
    ret

; chown_one: change walk_path. rsi = its stat, taken through a link only when
; that is to be followed.
chown_one:
    mov     eax, [rsi + ST_MODE]
    and     eax, S_IFMT
    cmp     eax, 0xA000                 ;a link
    mov     eax, SYS_CHOWN
    jne     .call
    mov     eax, SYS_LCHOWN
.call:
    mov     rdi, walk_path
    mov     esi, [new_uid]
    mov     edx, [new_gid]
    syscall
    test    rax, rax
    js      .failed
    cmp     byte [chown_v], 0
    je      .out
    mov     rsi, chown_name
    call    out_str
    mov     al, ' '
    call    out_byte
    mov     rsi, [chown_spec]
    call    out_str
    mov     al, ' '
    call    out_byte
    mov     rsi, walk_path
    call    out_str
    mov     al, 10
    call    out_byte
.out:
    clc
    ret
.failed:
    mov     byte [chown_bad], 1
    cmp     byte [chown_f], 0
    jne     .out
    mov     rdi, walk_path
    call    warn_errno
    clc
    ret
