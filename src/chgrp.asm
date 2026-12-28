; src/chgrp.asm -- chgrp(1): change the group of files.
; Usage: chgrp [-Rfhv] [-H | -L | -P] GROUP FILE...
;   -R  also everything in directories. Links found there are changed
;       themselves; -H follows those given as FILE, -L all of them.
;   -h  change links themselves instead of what they point to
;   -f  do not report files that cannot be changed, -v show those that are
;
; GROUP is a name or a number.

    %include "include/sysdefs.inc"

    %define PROG "chgrp"

    %include "include/util.inc"
    %include "include/accounts.inc"
    %include "include/chown.inc"

section .rodata
    optstring   db CHOWN_OPTIONS, 0

section .text
global _start

_start:
    args_init
.options:
    mov     rdi, optstring
    call    getopt
    test    al, al
    jz      .parsed
    call    chown_option
    jnc     .options
.usage:
    usage   1, "chgrp [-Rfhv] [-H | -L | -P] GROUP FILE..."
.parsed:
    call    next_arg
    test    rax, rax
    jz      .usage
    mov     [chown_spec], rax
    mov     rcx, [opt_idx]
    cmp     rcx, [opt_argc]
    jae     .usage
    or      dword [new_uid], -1
    or      dword [new_gid], -1
    mov     rdi, rax
    cmp     byte [rdi], 0
    je      .change
    call    group_id
    jc      .no_group
    mov     [new_gid], eax
.change:
    jmp     chown_files
.no_group:
    die     1, "no such group"
