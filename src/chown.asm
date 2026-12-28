; src/chown.asm -- chown(1): change the owner and group of files.
; Usage: chown [-Rfhv] [-H | -L | -P] [OWNER][:[GROUP]] FILE...
;   -R  also everything in directories. Links found there are changed
;       themselves; -H follows those given as FILE, -L all of them.
;   -h  change links themselves instead of what they point to
;   -f  do not report files that cannot be changed, -v show those that are
;
; OWNER and GROUP are names or numbers; one that is left out stays as it is,
; except that "OWNER:" sets the group to the owner's own.

    %include "include/sysdefs.inc"

    %define PROG "chown"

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
    usage   1, "chown [-Rfhv] [-H | -L | -P] [OWNER][:[GROUP]] FILE..."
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
    mov     rbx, rax                    ;find the colon
    xor     ecx, ecx
.char:
    mov     dl, [rax + rcx]
    cmp     dl, ':'
    je      .group
    inc     rcx
    test    dl, dl
    jnz     .char
    mov     rdi, rbx
    cmp     byte [rdi], 0
    je      .change
    call    user_id
    jc      .no_user
    mov     [new_uid], eax
    jmp     .change
.group:
    mov     byte [rbx + rcx], 0         ;put back below
    lea     r12, [rbx + rcx]
    mov     rdi, rbx
    cmp     byte [rdi], 0
    je      .group_name
    call    user_id
    jc      .no_user
    mov     [new_uid], eax
    cmp     byte [r12 + 1], 0
    jne     .group_name
    mov     rdi, rbx                    ;"OWNER:"
    call    name_uid
    jc      .no_login_group
    mov     [new_gid], edx
.group_name:
    lea     rdi, [r12 + 1]
    mov     byte [r12], ':'
    cmp     byte [rdi], 0
    je      .change
    call    group_id
    jc      .no_group
    mov     [new_gid], eax
.change:
    jmp     chown_files
.no_user:
    die     1, "no such user"
.no_group:
    die     1, "no such group"
.no_login_group:
    die     1, "a number followed by a colon needs a group"
