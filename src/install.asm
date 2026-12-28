; src/install.asm -- install(1): copy files and set their attributes.
; Usage: install [-cDpsTv] [-m MODE] [-o USER] [-g GROUP] SOURCE... DEST
;        install [...] -t DIR SOURCE...
;        install -d [-v] [-m MODE] [-o USER] [-g GROUP] DIR...
;
;   -c  ignored, for old makefiles
;   -d  create the directories DIR, along with those that lead to them
;   -D  create the directories that lead to DEST, or DIR with -t
;   -m  octal or symbolic mode, 755 by default
;   -p  keep the times of the file
;   -s  run strip(1) on the copy
;   -T  take DEST for the name of the copy, whatever it is
;   -v  say what is done
;
; What is at the destination is removed first rather than overwritten, so that
; a program that is running, or another link to the file, keeps the old text.

    %include "include/sysdefs.inc"

    %define PROG "install"

    %include "include/util.inc"
    %include "include/permute.inc"
    %include "include/paths.inc"
    %include "include/mode.inc"
    %include "include/accounts.inc"

    %define SYS_FSTAT 5
    %define SYS_LSTAT 6
    %define AT_FDCWD -100
    %define S_IFMT 0xF000
    %define S_IFDIR 0x4000
    %define ENOTDIR 20
    %define EISDIR 21
    %define COPY_CAP 131072

section .bss
    st_source   resb 144
    st_dest     resb 144
    dir         resq 1
    mode        resd 1
    owner       resd 1
    group       resd 1
    opt_d       resb 1
    opt_D       resb 1
    opt_p       resb 1
    opt_s       resb 1
    opt_T       resb 1
    opt_v       resb 1
    status      resb 1
    strip_args  resq 3
    strip_status resd 1
    copy_mem    resb COPY_CAP

section .rodata
    optstring   db "cdDg:m:o:pst:Tv", 0
    flags       db "dDpsTv"
    flag_count  equ $ - flags
    flag_at     dq opt_d, opt_D, opt_p, opt_s, opt_T, opt_v
    m_default    db "755", 0
    strip       db "strip", 0
    prefix      db "install: ", 0
    m_dir       db ": omitting directory", 10, 0
    m_same      db ": source and destination are the same file", 10, 0
    m_strip     db ": strip failed", 10, 0
    v_dir       db "install: creating directory '", 0
    v_mid       db "' -> '", 0
    v_end       db "'", 10, 0

section .text
global _start

_start:
    args_init
    mov     qword [mode_text], m_default
    mov     dword [owner], -1
    mov     dword [group], -1
.options:
    mov     rdi, optstring
    call    getopt_any
    test    al, al
    jz      .parsed
    cmp     al, '?'
    je      .usage
    mov     rdi, [opt_arg]
    cmp     al, 'm'
    je      .m
    cmp     al, 'o'
    je      .o
    cmp     al, 'g'
    je      .g
    cmp     al, 't'
    je      .t
    xor     ecx, ecx
.flag:
    cmp     al, [flags + rcx]
    je      .set
    inc     ecx
    cmp     ecx, flag_count
    jne     .flag
    jmp     .options
.set:
    mov     rcx, [flag_at + rcx*8]
    mov     byte [rcx], 1
    jmp     .options
.m:
    mov     [mode_text], rdi
    jmp     .options
.t:
    mov     [dir], rdi
    jmp     .options
.o:
    call    user_id
    jc      .baduser
    mov     [owner], eax
    jmp     .options
.g:
    call    group_id
    jc      .badgroup
    mov     [group], eax
    jmp     .options

.parsed:
    xor     edi, edi
    cmp     byte [opt_d], 0
    je      .mode
    mov     edi, S_IFDIR
.mode:
    call    new_mode
    jc      .badmode
    mov     [mode], eax
    mov     qword [above_mode], 0o755
    mov     rbx, [opt_argv]
    mov     rcx, [opt_idx]
    lea     r12, [rbx + rcx*8]          ;the next source
    mov     rdx, [opt_argc]
    lea     r13, [rbx + rdx*8]          ;the end of the sources
    cmp     r12, r13
    jae     .usage
    cmp     byte [opt_d], 0
    jne     .directories
    mov     rdi, [dir]
    test    rdi, rdi
    jz      .last
    cmp     byte [opt_D], 0
    je      .each
    call    make_dir
    jmp     .each
.last:
    sub     r13, 8
    cmp     r12, r13
    jae     .usage
    mov     r14, [r13]                  ;the destination
    cmp     byte [opt_T], 0
    jne     .single
    mov     eax, SYS_STAT
    mov     rdi, r14
    mov     rsi, st_dest
    syscall
    test    rax, rax
    js      .single
    mov     eax, [st_dest + 24]
    and     eax, S_IFMT
    cmp     eax, S_IFDIR
    jne     .single
    mov     [dir], r14
    jmp     .each
.single:                                ;then there can be one source only
    lea     rax, [r12 + 8]
    cmp     rax, r13
    jne     .many
    cmp     byte [opt_D], 0
    je      .each
    mov     rdi, r14
    call    make_above

.each:
    mov     rbx, [r12]
    mov     rdi, [dir]
    test    rdi, rdi
    jz      .copy
    mov     rsi, rbx
    call    path_join
    mov     r14, rax
.copy:
    call    install_file
    add     r12, 8
    cmp     r12, r13
    jb      .each
.done:
    movzx   edi, byte [status]
    jmp     finish_rdi

.directories:
    mov     r14, [r12]
    mov     rdi, r14
    call    make_dir
    test    rax, rax
    js      .dirfail
    call    attributes
    jnc     .nextdir
.dirfail:
    mov     rdi, r14
    call    warn_errno
    mov     byte [status], 1
.nextdir:
    add     r12, 8
    cmp     r12, r13
    jb      .directories
    jmp     .done

.many:
    mov     rdi, r14
    mov     rax, -ENOTDIR
    call    warn_errno
    finish  1
.badmode:
    die     1, "invalid mode"
.baduser:
    die     1, "invalid user"
.badgroup:
    die     1, "invalid group"
.usage:
    usage   1, "install [-cdDpsTv] [-m MODE] [-o USER] [-g GROUP] [-t DIR] SOURCE... [DEST]"

; make_dir: create the directory rdi and those above; rax < 0 when there is none
make_dir:
    push    rbx
    push    r12
    mov     rbx, rdi
    call    make_above
    mov     eax, SYS_MKDIR
    mov     rdi, rbx
    mov     esi, 0o755
    syscall
    mov     r12, rax
    test    rax, rax
    js      .there
    cmp     byte [opt_v], 0
    je      .out
    mov     rsi, v_dir
    call    out_str
    mov     rsi, rbx
    call    out_str
    mov     rsi, v_end
    call    out_str
    jmp     .out
.there:
    mov     eax, SYS_STAT
    mov     rdi, rbx
    mov     rsi, st_dest
    syscall
    test    rax, rax
    js      .out
    mov     eax, [st_dest + 24]
    and     eax, S_IFMT
    cmp     eax, S_IFDIR
    jne     .out
    xor     r12d, r12d
.out:
    mov     rax, r12
    pop     r12
    pop     rbx
    ret

; install_file: copy rbx to r14
install_file:
    push    r12
    push    r13
    push    r15
    mov     eax, SYS_OPEN
    mov     rdi, rbx
    xor     esi, esi
    xor     edx, edx
    syscall
    test    rax, rax
    js      .source
    mov     r12, rax
    mov     eax, SYS_FSTAT
    mov     rdi, r12
    mov     rsi, st_source
    syscall
    mov     eax, [st_source + 24]
    and     eax, S_IFMT
    cmp     eax, S_IFDIR
    mov     rsi, m_dir
    mov     rdi, rbx
    je      .say

    mov     eax, SYS_LSTAT
    mov     rdi, r14
    mov     rsi, st_dest
    syscall
    test    rax, rax
    js      .create
    mov     rax, [st_source]
    cmp     rax, [st_dest]
    jne     .remove
    mov     rax, [st_source + 8]
    cmp     rax, [st_dest + 8]
    mov     rsi, m_same
    mov     rdi, r14
    je      .say
.remove:
    mov     eax, [st_dest + 24]
    and     eax, S_IFMT
    cmp     eax, S_IFDIR
    mov     rax, -EISDIR
    je      .dest
    mov     eax, SYS_UNLINK
    mov     rdi, r14
    syscall
.create:
    mov     eax, SYS_OPEN
    mov     rdi, r14
    mov     esi, O_WRONLY | O_CREAT | O_EXCL
    mov     edx, 0o600
    syscall
    test    rax, rax
    js      .dest
    mov     r13, rax
.block:
    mov     eax, SYS_READ
    mov     rdi, r12
    mov     rsi, copy_mem
    mov     edx, COPY_CAP
    syscall
    test    rax, rax
    jz      .copied
    mov     r15, rbx
    js      .partial
    mov     rdi, r13
    mov     rsi, copy_mem
    mov     rdx, rax
    call    write_all
    jnc     .block
    mov     r15, r14
.partial:                               ;do not leave a part of it there
    push    rax
    mov     eax, SYS_CLOSE
    mov     rdi, r13
    syscall
    mov     eax, SYS_UNLINK
    mov     rdi, r14
    syscall
    pop     rax
    mov     rdi, r15
    jmp     .fail
.copied:
    mov     eax, SYS_CLOSE
    mov     rdi, r13
    syscall
    test    rax, rax
    js      .dest
    cmp     byte [opt_s], 0
    je      .attributes
    call    run_strip
    jne     .strip
.attributes:
    call    attributes
    jc      .dest
    cmp     byte [opt_p], 0
    je      .show
    mov     eax, SYS_UTIMENSAT
    mov     rdi, AT_FDCWD
    mov     rsi, r14
    lea     rdx, [st_source + 72]       ;access and modification time
    xor     r10d, r10d
    syscall
    test    rax, rax
    js      .dest
.show:
    cmp     byte [opt_v], 0
    je      .close
    mov     al, "'"
    call    out_byte
    mov     rsi, rbx
    call    out_str
    mov     rsi, v_mid
    call    out_str
    mov     rsi, r14
    call    out_str
    mov     rsi, v_end
    call    out_str
.close:
    mov     eax, SYS_CLOSE
    mov     rdi, r12
    syscall
.out:
    pop     r15
    pop     r13
    pop     r12
    ret
.strip:
    mov     eax, SYS_UNLINK
    mov     rdi, r14
    syscall
    mov     rsi, m_strip
    mov     rdi, r14
.say:                                   ;"install: rdi" and the rest rsi
    push    rsi
    push    rdi
    mov     rsi, prefix
    call    err_str
    pop     rsi
    call    err_str
    pop     rsi
    call    err_str
    mov     byte [status], 1
    jmp     .close
.dest:
    mov     rdi, r14
.fail:
    call    warn_errno
    mov     byte [status], 1
    jmp     .close
.source:
    mov     rdi, rbx
    call    warn_errno
    mov     byte [status], 1
    jmp     .out

; attributes: give r14 its owner and its mode; CF set and rax < 0 on failure
attributes:
    mov     esi, [owner]
    mov     edx, [group]
    mov     eax, esi
    and     eax, edx
    cmp     eax, -1
    je      .mode
    mov     eax, SYS_CHOWN
    mov     rdi, r14
    syscall
    test    rax, rax
    js      .bad
.mode:                                  ;after the owner, which clears set-id
    mov     eax, SYS_CHMOD
    mov     rdi, r14
    mov     esi, [mode]
    syscall
    test    rax, rax
    js      .bad
    clc
    ret
.bad:
    stc
    ret

; run_strip: strip r14 -> ZF set when that worked
run_strip:
    push    r12
    call    out_flush
    mov     qword [strip_args], strip
    mov     [strip_args + 8], r14
    mov     eax, SYS_FORK
    syscall
    test    rax, rax
    js      .bad
    jnz     .wait
    mov     rdi, strip_args
    call    exec_or_die
.wait:
    mov     r12, rax
.again:
    mov     eax, SYS_WAIT4
    mov     rdi, r12
    mov     rsi, strip_status
    xor     edx, edx
    xor     r10d, r10d
    syscall
    cmp     rax, -EINTR
    je      .again
    cmp     dword [strip_status], 0
    pop     r12
    ret
.bad:
    pop     r12
    ret
