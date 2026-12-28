; src/mv.asm -- mv(1): rename or move files.
; Usage: mv [-fin] SOURCE DEST
;        mv [-fin] SOURCE... DIRECTORY
;   -f  do not ask before overwriting (default)
;   -i  ask first
;   -n  never overwrite
; The last of these wins. Moves use rename(2), so SOURCE and DEST have to be on
; the same filesystem.

    %include "include/sysdefs.inc"

    %define PROG "mv"

    %include "include/util.inc"

    %define SYS_LSTAT 6
    %define ENOTDIR 20
    %define ENAMETOOLONG 36
    %define PATH_CAP 4096
    %define S_IFMT  0xF000
    %define S_IFDIR 0x4000

section .bss
    stat_src    resb 160
    stat_dst    resb 160
    path        resb PATH_CAP
    answer      resb 1
    mode        resb 1
    into_dir    resb 1
    status      resb 1

section .rodata
    optstring   db "fin", 0
    ask_pre     db "mv: overwrite '", 0
    ask_post    db "'? ", 0
    same_post   db ": source and destination are the same file", 10, 0
    again_post  db ": would overwrite a file moved just now", 10, 0
    prog_colon  db "mv: ", 0

section .text
global _start

_start:
    args_init
.options:
    mov     rdi, optstring
    call    getopt
    test    al, al
    jz      .parsed
    cmp     al, '?'
    je      .usage
    mov     [mode], al
    jmp     .options
.parsed:
    mov     rbx, [opt_argv]
    mov     rcx, [opt_idx]
    lea     r12, [rbx + rcx*8]          ;first source
    mov     rdx, [opt_argc]
    lea     r13, [rbx + rdx*8 - 8]      ;destination, past the last source
    cmp     r12, r13
    jae     .usage
    mov     r14, r12                    ;current source
    mov     eax, SYS_STAT
    mov     rdi, [r13]
    mov     rsi, stat_dst
    syscall
    test    rax, rax
    js      .missing
    mov     eax, [stat_dst + 24]
    and     eax, S_IFMT
    cmp     eax, S_IFDIR
    sete    [into_dir]
    mov     rax, -ENOTDIR
.missing:
    cmp     byte [into_dir], 0
    jne     .source
    lea     rcx, [r12 + 8]              ;several sources need a directory, or
    cmp     rcx, r13                    ;each would replace the one before
    je      .source
    mov     rdi, [r13]
    call    warn_errno
    finish  1

.source:
    mov     r15, [r13]                  ;where this one goes
    cmp     byte [into_dir], 0
    je      .target
    call    join_path
    jc      .failed
    mov     r15, path
.target:
    mov     eax, SYS_LSTAT
    mov     rdi, [r14]
    mov     rsi, stat_src
    syscall
    test    rax, rax
    js      .failed
    mov     eax, SYS_LSTAT
    mov     rdi, r15
    mov     rsi, stat_dst
    syscall
    test    rax, rax
    js      .rename
    cmp     byte [mode], 'n'
    je      .next
    mov     rax, [stat_src]             ;same device and inode?
    cmp     rax, [stat_dst]
    jne     .different
    mov     rax, [stat_src + 8]
    cmp     rax, [stat_dst + 8]
    je      .same
.different:
    call    moved_already
    je      .again
    cmp     byte [mode], 'i'
    jne     .rename
    call    confirm
    jne     .next
.rename:
    mov     eax, SYS_RENAME
    mov     rdi, [r14]
    mov     rsi, r15
    syscall
    test    rax, rax
    jns     .next
.failed:
    mov     rdi, [r14]
    call    warn_errno
    jmp     .bad
.same:
    mov     rbx, same_post
    jmp     .complain
.again:
    mov     rbx, again_post
.complain:
    mov     rsi, prog_colon
    call    err_str
    mov     rsi, [r14]
    call    err_str
    mov     rsi, rbx
    call    err_str
.bad:
    mov     byte [status], 1
.next:
    add     r14, 8
    cmp     r14, r13
    jb      .source
    movzx   edi, byte [status]
    jmp     finish_rdi
.usage:
    usage   1, "mv [-fin] SOURCE... DEST"

; base_name: rdi = path -> rsi, rdx = its last component
base_name:
    xor     edx, edx
.end:
    cmp     byte [rdi + rdx], 0
    je      .trim
    inc     rdx
    jmp     .end
.trim:                                  ;ignore trailing slashes
    cmp     rdx, 1
    jbe     .start
    cmp     byte [rdi + rdx - 1], '/'
    jne     .start
    dec     rdx
    jmp     .trim
.start:
    lea     rsi, [rdi + rdx]
    xor     ecx, ecx
.back:
    cmp     rsi, rdi
    je      .out
    cmp     byte [rsi - 1], '/'
    je      .out
    dec     rsi
    inc     ecx
    jmp     .back
.out:
    mov     edx, ecx
    ret

; join_path: path = [r13] "/" base name of [r14]. CF and rax = -errno when it
; does not fit.
join_path:
    mov     rdi, [r14]
    call    base_name
    mov     r8, [r13]
    xor     ecx, ecx
.dir:
    mov     al, [r8 + rcx]
    test    al, al
    jz      .slash
    mov     [path + rcx], al
    inc     ecx
    cmp     ecx, PATH_CAP - 2
    jb      .dir
    jmp     .long
.slash:
    test    ecx, ecx
    jz      .name
    cmp     byte [path + rcx - 1], '/'
    je      .name
    mov     byte [path + rcx], '/'
    inc     ecx
.name:
    lea     rax, [rcx + rdx]
    cmp     rax, PATH_CAP
    jae     .long
    lea     rdi, [path + rcx]
    mov     rcx, rdx
    rep     movsb
    mov     byte [rdi], 0
    clc
    ret
.long:
    mov     rax, -ENAMETOOLONG
    stc
    ret

; moved_already: ZF set when a source before this one had the same base name,
; so that moving this one too would destroy it
moved_already:
    push    rbx
    mov     rbx, r12
.earlier:
    cmp     rbx, r14
    jae     .none
    mov     rdi, [rbx]
    call    base_name
    mov     r8, rsi
    mov     r9, rdx
    mov     rdi, [r14]
    call    base_name
    add     rbx, 8
    cmp     rdx, r9
    jne     .earlier
    mov     rcx, rdx
    mov     rdi, r8
    cmp     al, al
    repe    cmpsb
    jne     .earlier
    pop     rbx
    ret
.none:
    pop     rbx
    or      eax, 1
    ret

; confirm: ask about replacing r15; ZF set when the answer starts with y or Y
confirm:
    mov     rsi, ask_pre
    call    err_str
    mov     rsi, r15
    call    err_str
    mov     rsi, ask_post
    call    err_str
    push    rbx
    xor     ebx, ebx                    ;first character of the answer
.read:
    xor     eax, eax
    xor     edi, edi
    mov     rsi, answer
    mov     edx, 1
    syscall
    test    rax, rax
    jle     .out
    movzx   eax, byte [answer]
    cmp     al, 10
    je      .out
    test    ebx, ebx
    jnz     .read
    mov     ebx, eax
    jmp     .read
.out:
    or      ebx, 0x20
    cmp     ebx, 'y'
    pop     rbx
    ret
