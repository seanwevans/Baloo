; src/cp.asm -- cp(1): copy files.
; Usage: cp [-RafinpuvT] [-H | -L | -P] SOURCE DEST
;        cp [options] SOURCE... DIRECTORY
;        cp [options] -t DIRECTORY SOURCE...
;   -R, -r  copy directories with everything in them. Links are then copied as
;           links; -H follows those given as SOURCE, -L all of them.
;   -P      copy links as links without -R too
;   -p      keep the mode, times and owner
;   -a      the same as -RPp
;   -f      remove a file that cannot be written to, and try again
;   -i, -n  ask before replacing a file, or never do. The last of -f, -i and
;           -n wins.
;   -u      replace only files older than SOURCE
;   -T      DEST is not a directory to copy into
;   -v      show what is copied
;   --parents  below DIRECTORY, use the whole path of SOURCE
;
; Not kept by -p and -a: extended attributes, and which files are hard links
; to each other.

    %include "include/sysdefs.inc"

    %define PROG "cp"

    %include "include/util.inc"
    %include "include/permute.inc"
    %include "include/walk.inc"

    %define SYS_FCHOWN 93
    %define SYS_LCHOWN 94
    %define SYS_UMASK_ID 95
    %define SYS_MKNOD_ID 133
    %define AT_SYMLINK_NOFOLLOW 0x100
    %define ENOTDIR 20
    %define S_IFREG 0x8000
    %define S_IFLNK 0xA000
    %define ST_UID 28
    %define ST_GID 32
    %define ST_RDEV 40
    %define ST_ATIME 72
    %define ST_MTIME 88
    %define COPY_SIZE 262144

section .bss
    dest        resb WALK_PATH_CAP      ;where walk_path goes
    dest_root   resq 1                  ;length of the part for the operand
    source_root resq 1                  ;length of the operand
    target      resq 1                  ;DIRECTORY, or DEST
    to_dir      resb 1                  ;target is a directory to copy into
    dest_stat   resb 144
    link_stat   resb 144                ;the same, but of a link itself
    dest_exists resb 1                  ;1 if so, 2 for a dangling link
    root_stat   resb 144                ;of the directory made for the operand
    made        resq 1                  ;device and inode of the files made
    made_count  resq 1
    buffer      resq 1
    link_text   resb WALK_PATH_CAP
    link_flags  resd 1                  ;WALK_ flags for -H, -L and -P
    has_links   resb 1                  ;one of these was given
    mask        resd 1
    opt_f       resb 1
    opt_i       resb 1
    opt_n       resb 1
    opt_p       resb 1
    opt_R       resb 1
    opt_T       resb 1
    opt_u       resb 1
    opt_v       resb 1
    opt_parents resb 1
    status      resb 1

section .rodata
    optstring   db "HLPRTafinprt:uv", 0
    o_parents   db "--parents", 0
    dashes      db "--", 0
    prefix      db "cp: ", 0
    m_same      db ": is the same file as the source", 10, 0
    m_omit      db ": is a directory, not copied without -R", 10, 0
    m_itself    db ": not copied into itself", 10, 0
    m_made      db ": was just made, not replaced", 10, 0
    m_dangling  db ": is a link to nothing, not written through", 10, 0
    m_ask       db "cp: replace ", 0
    m_ask_end   db "? ", 0
    arrow       db " -> ", 0

section .text
global _start

_start:
    args_init
    call    long_options
.options:
    mov     rdi, optstring
    call    getopt_any
    test    al, al
    jz      .parsed
    mov     ecx, WALK_OPERAND
    cmp     al, 'H'
    je      .links
    mov     ecx, WALK_ALL
    cmp     al, 'L'
    je      .links
    xor     ecx, ecx
    cmp     al, 'P'
    je      .links
    cmp     al, 'a'
    je      .archive
    cmp     al, 'f'
    je      .force
    cmp     al, 'i'
    je      .ask
    cmp     al, 'n'
    je      .never
    cmp     al, 't'
    je      .target
    mov     rcx, opt_R
    cmp     al, 'R'
    je      .flag
    cmp     al, 'r'
    je      .flag
    mov     rcx, opt_T
    cmp     al, 'T'
    je      .flag
    mov     rcx, opt_p
    cmp     al, 'p'
    je      .flag
    mov     rcx, opt_u
    cmp     al, 'u'
    je      .flag
    mov     rcx, opt_v
    cmp     al, 'v'
    jne     .usage
.flag:
    mov     byte [rcx], 1
    jmp     .options
.archive:
    mov     byte [opt_R], 1
    mov     byte [opt_p], 1
    xor     ecx, ecx
.links:
    mov     byte [has_links], 1
    mov     [link_flags], ecx
    jmp     .options
.force:
    mov     byte [opt_f], 1
    mov     byte [opt_i], 0
    mov     byte [opt_n], 0
    jmp     .options
.ask:
    mov     byte [opt_i], 1
    mov     byte [opt_n], 0
    jmp     .options
.never:
    mov     byte [opt_n], 1
    mov     byte [opt_i], 0
    jmp     .options
.target:
    mov     rax, [opt_arg]
    mov     [target], rax
    jmp     .options

.parsed:
    mov     rbx, [opt_argc]
    sub     rbx, [opt_idx]              ;operands
    cmp     qword [target], 0
    jne     .directory
    cmp     rbx, 2
    jb      .usage
    mov     rcx, [opt_argc]             ;the last one is DEST
    dec     rcx
    mov     [opt_argc], rcx
    mov     rax, [opt_argv]
    mov     rdi, [rax + rcx*8]
    mov     [target], rdi
    cmp     byte [opt_T], 0
    jne     .single
    mov     rsi, dest_stat
    mov     eax, SYS_STAT
    syscall
    test    rax, rax
    js      .no_directory
    mov     eax, [dest_stat + ST_MODE]
    and     eax, S_IFMT
    cmp     eax, S_IFDIR
    jne     .not_directory
    mov     byte [to_dir], 1
    jmp     .start
.no_directory:
    cmp     rbx, 2
    je      .start
    mov     rdi, [target]
    call    warn_errno
    finish  1
.not_directory:
    cmp     rbx, 2
    je      .start
    mov     rax, -ENOTDIR
    mov     rdi, [target]
    call    warn_errno
    finish  1
.single:
    cmp     rbx, 2
    ja      .usage
    jmp     .start
.directory:
    cmp     byte [opt_T], 0
    jne     .usage
    test    rbx, rbx
    jz      .usage
    mov     byte [to_dir], 1
.start:
    mov     al, [opt_parents]           ;needs a directory to copy into
    cmp     al, [to_dir]
    ja      .usage
    mov     rdi, rbx
    shl     rdi, 4
    call    xalloc
    mov     [made], rax
    mov     edi, COPY_SIZE
    call    xalloc
    mov     [buffer], rax
    mov     eax, SYS_UMASK_ID
    xor     edi, edi
    syscall
    mov     [mask], eax
    mov     edi, eax
    mov     eax, SYS_UMASK_ID
    syscall
    cmp     byte [has_links], 0
    jne     .walk
    cmp     byte [opt_R], 0
    jne     .walk
    mov     dword [link_flags], WALK_ALL
.walk:
    cmp     byte [opt_R], 0
    je      .hooks
    or      dword [link_flags], WALK_RECURSE
.hooks:
    mov     qword [walk_pre], copy_one
    mov     qword [walk_post], finish_dir
.operand:
    call    next_arg
    test    rax, rax
    jz      .done
    mov     rbx, rax
    call    set_dest
    jc      .operand
    mov     rdi, rbx
    mov     esi, [link_flags]
    call    walk
    jmp     .operand
.done:
    movzx   edi, byte [walk_failed]
    or      dil, [status]
    jmp     finish_rdi
.usage:
    usage   1, "cp [-RafinpuvT] [-H | -L | -P] SOURCE... DEST | -t DIRECTORY SOURCE..."

; long_options: take "--parents" out of the arguments
long_options:
    mov     rbx, [opt_argv]
    add     rbx, 8
    mov     r12, rbx
.next:
    mov     r13, [rbx]
    add     rbx, 8
    test    r13, r13
    jz      .rest
    mov     rdi, r13
    mov     rsi, dashes
    call    streq
    je      .rest
    mov     rdi, r13
    mov     rsi, o_parents
    call    streq
    je      .parents
    mov     [r12], r13
    add     r12, 8
    jmp     .next
.parents:
    mov     byte [opt_parents], 1
    dec     qword [opt_argc]
    jmp     .next
.rest:                                  ;"--" and what follows, or the end
    mov     [r12], r13
    add     r12, 8
    test    r13, r13
    jz      .out
    mov     r13, [rbx]
    add     rbx, 8
    jmp     .rest
.out:
    ret

; set_dest: work out where the operand rbx goes. CF set when that fails.
set_dest:
    mov     rdi, rbx
    or      rcx, -1
    xor     eax, eax
    repne   scasb
    not     rcx
    dec     rcx
    mov     [source_root], rcx
    mov     rsi, [target]
    xor     ecx, ecx
.target:
    lodsb
    test    al, al
    jz      .copied
    mov     [dest + rcx], al
    inc     rcx
    cmp     rcx, WALK_PATH_CAP - 1
    jb      .target
    jmp     .long
.copied:
    cmp     byte [to_dir], 0
    je      .end
    test    rcx, rcx
    jz      .slash
    cmp     byte [dest + rcx - 1], '/'
    je      .source
.slash:
    mov     byte [dest + rcx], '/'
    inc     rcx
.source:
    mov     r8, rcx                     ;the operand's own part starts here
    mov     rsi, rbx
    mov     rdx, [source_root]          ;without slashes at the end
.trim:
    cmp     rdx, 1
    jbe     .trimmed
    cmp     byte [rsi + rdx - 1], '/'
    jne     .trimmed
    dec     rdx
    jmp     .trim
.trimmed:
    add     rdx, rsi                    ;end
    cmp     byte [opt_parents], 0
    jne     .name
    mov     rdi, rdx                    ;and just the last name
.back:
    cmp     rdi, rsi
    je      .name
    dec     rdi
    cmp     byte [rdi], '/'
    jne     .back
    lea     rax, [rdi + 1]
    cmp     rax, rdx
    jae     .name                       ;just "/"
    mov     rsi, rax
.name:
    cmp     rsi, rdx
    jae     .end
    mov     al, [rsi]
    inc     rsi
    mov     [dest + rcx], al
    inc     rcx
    cmp     rcx, WALK_PATH_CAP - 1
    jb      .name
    jmp     .long
.end:
    mov     byte [dest + rcx], 0
    mov     [dest_root], rcx
    cmp     byte [opt_parents], 0
    je      .ok
    call    make_parents
.ok:
    clc
    ret
.long:
    mov     byte [status], 1
    mov     rdi, rbx
    mov     rax, -ENAMETOOLONG
    call    warn_errno
    stc
    ret

; make_parents: make the directories dest is in, from offset r8 on
make_parents:
    lea     r12, [dest + r8]
.char:
    inc     r12
    mov     al, [r12]
    test    al, al
    jz      .out
    cmp     al, '/'
    jne     .char
    mov     byte [r12], 0
    mov     eax, SYS_MKDIR
    mov     rdi, dest
    mov     esi, 0o777
    syscall
    mov     byte [r12], '/'
    jmp     .char
.out:
    ret

; extend_dest: make dest the place for walk_path. CF set when it is too long.
extend_dest:
    mov     rsi, walk_path
    add     rsi, [source_root]
    mov     rcx, [dest_root]
    cmp     byte [rsi], 0               ;the operand itself
    je      .copy
    cmp     byte [rsi], '/'
    je      .copy
    mov     byte [dest + rcx], '/'      ;the operand ended in a slash
    inc     rcx
.copy:
    cmp     rcx, WALK_PATH_CAP
    jae     .long
    lodsb
    mov     [dest + rcx], al
    inc     rcx
    test    al, al
    jnz     .copy
    ret
.long:
    mov     rcx, [dest_root]
    mov     byte [dest + rcx], 0
    stc
    ret

; complain: rsi = a path, rdi = what is wrong with it
complain:
    push    rdi
    push    rsi
    mov     byte [status], 1
    call    out_flush
    mov     rsi, prefix
    call    err_str
    pop     rsi
    call    err_str
    pop     rsi
    jmp     err_str

; failed: report the error rax for the path rdi
failed:
    mov     byte [status], 1
    jmp     warn_errno

; stat_dest: set [dest_exists] and fill dest_stat and link_stat
stat_dest:
    mov     byte [dest_exists], 0
    mov     eax, WALK_LSTAT
    mov     rdi, dest
    mov     rsi, link_stat
    syscall
    test    rax, rax
    js      .out
    mov     byte [dest_exists], 1
    mov     eax, SYS_STAT
    mov     rsi, dest_stat
    syscall
    test    rax, rax
    jns     .out
    mov     byte [dest_exists], 2
.out:
    ret

; same_file: ZF set when the stats rbx and rdi are of the same file
same_file:
    mov     rax, [rbx + ST_INO]
    cmp     rax, [rdi + ST_INO]
    jne     .out
    mov     rax, [rbx + ST_DEV]
    cmp     rax, [rdi + ST_DEV]
.out:
    ret

; copy_one: copy walk_path, which has the stat rsi. CF set to stay out of a
; directory.
copy_one:
    push    rbx
    push    r12
    push    r13
    push    r14
    mov     rbx, rsi
    mov     r12d, edx
    call    extend_dest
    mov     rax, -ENAMETOOLONG
    jc      .error
    call    stat_dest
    mov     r13d, [rbx + ST_MODE]
    mov     r14d, r13d
    and     r14d, S_IFMT
    cmp     r14d, S_IFDIR
    je      .directory

    cmp     byte [dest_exists], 0
    je      .copy
    mov     rdi, link_stat              ;a link itself is replaced, but a file
    cmp     r14d, S_IFLNK               ;is written to through one
    je      .compare
    cmp     byte [dest_exists], 2
    je      .copy
    mov     rdi, dest_stat
.compare:
    call    same_file
    je      .same
    cmp     byte [opt_n], 0
    jne     .stop
    cmp     byte [opt_u], 0
    je      .fresh
    mov     rax, [rdi + ST_MTIME]
    cmp     rax, [rbx + ST_MTIME]
    jg      .stop
    jl      .fresh
    mov     rax, [rdi + ST_MTIME + 8]
    cmp     rax, [rbx + ST_MTIME + 8]
    jae     .stop
.fresh:
    test    r12d, r12d                  ;as in "cp a/f b/f dir"
    jnz     .ask
    call    was_made
    je      .made
.ask:
    cmp     byte [opt_i], 0
    je      .copy
    call    confirm
    jne     .stop
.copy:
    cmp     r14d, S_IFLNK
    je      .link
    cmp     r14d, S_IFREG
    je      .file
    cmp     byte [opt_R], 0             ;without -R, copy what a device holds
    jne     .special
.file:
    call    copy_file
    jmp     .copied
.link:
    call    copy_link
    jmp     .copied
.special:
    call    copy_special
.copied:
    jc      .stop
    test    r12d, r12d
    jnz     .show
    call    remember
.show:
    call    show
    jmp     .stop

.directory:
    cmp     byte [opt_R], 0
    je      .omit
    cmp     byte [dest_exists], 0
    jne     .merge
    test    r12d, r12d
    jz      .make
    mov     rdi, root_stat              ;the directory being made for the
    call    same_file                   ;operand can be inside it
    je      .itself
.make:
    mov     eax, SYS_MKDIR
    mov     rdi, dest
    mov     esi, r13d
    and     esi, 0o777
    or      esi, 0o700                  ;what is missing is set right after
    syscall
    test    rax, rax
    js      .error
    call    show
    test    r12d, r12d
    jnz     .enter
    mov     eax, SYS_STAT
    mov     rdi, dest
    mov     rsi, root_stat
    syscall
.enter:
    clc
    jmp     .out
.merge:
    mov     rdi, root_stat
    test    r12d, r12d
    jz      .existing
    call    same_file
    je      .itself
.existing:
    mov     rax, -ENOTDIR
    cmp     byte [dest_exists], 2
    je      .error
    mov     ecx, [dest_stat + ST_MODE]
    and     ecx, S_IFMT
    cmp     ecx, S_IFDIR
    jne     .error
    mov     rdi, dest_stat
    call    same_file
    je      .same
    test    r12d, r12d
    jnz     .enter
    mov     rsi, dest_stat
    mov     rdi, root_stat
    mov     ecx, 144 / 8
    rep     movsq
    jmp     .enter

.omit:
    mov     rsi, walk_path
    mov     rdi, m_omit
    jmp     .complain
.itself:
    mov     rsi, walk_path
    mov     rdi, m_itself
    jmp     .complain
.same:
    mov     rsi, dest
    mov     rdi, m_same
    jmp     .complain
.made:
    mov     rsi, dest
    mov     rdi, m_made
.complain:
    call    complain
    jmp     .stop
.error:
    mov     rdi, dest
    call    failed
.stop:
    stc
.out:
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; was_made: ZF set when dest_stat is of a file made for an earlier operand
was_made:
    mov     rsi, [made]
    mov     rcx, [made_count]
.next:
    dec     rcx
    js      .no
    mov     rax, [rsi]
    mov     rdx, [rsi + 8]
    add     rsi, 16
    cmp     rax, [dest_stat + ST_INO]
    jne     .next
    cmp     rdx, [dest_stat + ST_DEV]
    jne     .next
    ret
.no:
    or      eax, 1
    ret

; remember: add dest to the files made
remember:
    mov     eax, SYS_STAT
    mov     rdi, dest
    mov     rsi, dest_stat
    syscall
    test    rax, rax
    js      .out
    mov     rcx, [made_count]
    inc     qword [made_count]
    shl     rcx, 4
    add     rcx, [made]
    mov     rax, [dest_stat + ST_INO]
    mov     [rcx], rax
    mov     rax, [dest_stat + ST_DEV]
    mov     [rcx + 8], rax
.out:
    ret

; show: with -v, print what is copied to where
show:
    cmp     byte [opt_v], 0
    je      .out
    mov     al, "'"
    call    out_byte
    mov     rsi, walk_path
    call    out_str
    mov     al, "'"
    call    out_byte
    mov     rsi, arrow
    call    out_str
    mov     al, "'"
    call    out_byte
    mov     rsi, dest
    call    out_str
    mov     al, "'"
    call    out_byte
    mov     al, 10
    call    out_byte
.out:
    ret

; confirm: ask whether to replace dest; ZF set for yes
confirm:
    call    out_flush
    mov     rsi, m_ask
    call    err_str
    mov     rsi, dest
    call    err_str
    mov     rsi, m_ask_end
    call    err_str
    push    0
    push    0                           ;[rsp + 8] = first character
    mov     byte [rsp + 9], 1
.read:
    xor     eax, eax
    xor     edi, edi
    mov     rsi, rsp
    mov     edx, 1
    syscall
    cmp     rax, 1
    jne     .end
    mov     al, [rsp]
    cmp     al, 10
    je      .end
    cmp     byte [rsp + 9], 0
    je      .read
    mov     byte [rsp + 9], 0
    mov     [rsp + 8], al
    jmp     .read
.end:
    mov     al, [rsp + 8]
    add     rsp, 16
    or      al, 0x20
    cmp     al, 'y'
    ret

; copy_file: copy the contents of walk_path, stat rbx, to dest. CF set when it
; fails, which is reported.
copy_file:
    push    r12
    push    r13
    push    r14
    cmp     byte [dest_exists], 2
    jne     .open
    mov     rsi, dest
    mov     rdi, m_dangling
    call    complain
    jmp     .fail
.open:
    mov     eax, SYS_OPEN
    mov     rdi, walk_path
    xor     esi, esi
    syscall
    mov     r12, rax
    test    rax, rax
    js      .bad_source
    call    .create
    test    rax, rax
    jns     .created
    cmp     byte [opt_f], 0
    je      .bad_dest
    cmp     byte [dest_exists], 0
    je      .bad_dest
    mov     eax, SYS_UNLINK
    mov     rdi, dest
    syscall
    call    .create
    test    rax, rax
    js      .bad_dest
.created:
    mov     r13, rax
    xor     r14d, r14d
.read:
    xor     eax, eax
    mov     rdi, r12
    mov     rsi, [buffer]
    mov     edx, COPY_SIZE
    syscall
    cmp     rax, -EINTR
    je      .read
    test    rax, rax
    jz      .end
    js      .unreadable
    mov     rdi, r13
    mov     rsi, [buffer]
    mov     rdx, rax
    call    write_all
    jnc     .read
    mov     rdi, dest
    jmp     .incomplete
.unreadable:
    mov     rdi, walk_path
.incomplete:
    call    failed
    inc     r14d
.end:
    cmp     byte [opt_p], 0
    je      .close
    mov     rdi, r13
    call    keep_attributes
.close:
    mov     eax, SYS_CLOSE
    mov     rdi, r13
    syscall
    test    rax, rax                    ;where a network file system reports
    jns     .close_source               ;that it is full
    mov     rdi, dest
    call    failed
    inc     r14d
.close_source:
    mov     eax, SYS_CLOSE
    mov     rdi, r12
    syscall
    neg     r14                         ;CF set when there was an error
    jmp     .out
.bad_source:
    mov     rdi, walk_path
    call    failed
    jmp     .fail
.bad_dest:
    mov     rdi, dest
    call    failed
    mov     eax, SYS_CLOSE
    mov     rdi, r12
    syscall
.fail:
    stc
.out:
    pop     r14
    pop     r13
    pop     r12
    ret
.create:
    mov     eax, SYS_OPEN
    mov     rdi, dest
    mov     esi, O_WRONLY | O_CREAT | O_TRUNC
    mov     edx, [rbx + ST_MODE]
    and     edx, 0o777
    cmp     byte [opt_p], 0             ;-p sets the mode once the owner is
    je      .mode                       ;right; until then keep others out
    and     edx, 0o700
.mode:
    syscall
    ret

; keep_attributes: give the open file rdi the owner, mode and times in the stat
; rbx
keep_attributes:
    push    r12
    mov     r12, rdi
    mov     eax, SYS_FCHOWN
    mov     esi, [rbx + ST_UID]
    mov     edx, [rbx + ST_GID]
    syscall
    mov     esi, [rbx + ST_MODE]
    and     esi, 0o7777
    test    rax, rax
    jns     .mode                       ;someone else's file: no set-id bits
    and     esi, 0o1777
.mode:
    mov     eax, 91                     ;fchmod
    mov     rdi, r12
    syscall
    test    rax, rax
    jns     .times
    mov     rdi, dest
    call    failed
.times:
    mov     eax, SYS_UTIMENSAT
    mov     rdi, r12
    xor     esi, esi
    lea     rdx, [rbx + ST_ATIME]
    xor     r10d, r10d
    syscall
    test    rax, rax
    jns     .out
    mov     rdi, dest
    call    failed
.out:
    pop     r12
    ret

; clear_way: remove what is at dest, to put a link or special file there
clear_way:
    cmp     byte [dest_exists], 0
    je      .out
    mov     eax, SYS_UNLINK
    mov     rdi, dest
    syscall
.out:
    ret

; copy_link, copy_special: make dest a link or special file like walk_path,
; stat rbx. CF set when that fails, which is reported.
copy_link:
    mov     eax, SYS_READLINK
    mov     rdi, walk_path
    mov     rsi, link_text
    mov     edx, WALK_PATH_CAP - 1
    syscall
    test    rax, rax
    js      .unreadable
    mov     byte [link_text + rax], 0
    call    clear_way
    mov     eax, SYS_SYMLINK
    mov     rdi, link_text
    mov     rsi, dest
    jmp     copy_special.make
.unreadable:
    mov     rdi, walk_path
    call    failed
    stc
    ret

copy_special:
    call    clear_way
    mov     eax, SYS_MKNOD_ID
    mov     rdi, dest
    mov     esi, [rbx + ST_MODE]
    mov     rdx, [rbx + ST_RDEV]
.make:
    syscall
    test    rax, rax
    js      .error
    cmp     byte [opt_p], 0
    je      .ok
    mov     eax, SYS_LCHOWN
    mov     rdi, dest
    mov     esi, [rbx + ST_UID]
    mov     edx, [rbx + ST_GID]
    syscall
    mov     esi, [rbx + ST_MODE]
    mov     eax, esi
    and     eax, S_IFMT
    cmp     eax, S_IFLNK                ;links have no mode
    je      .times
    and     esi, 0o777
    mov     eax, SYS_CHMOD
    mov     rdi, dest
    syscall
.times:
    mov     eax, SYS_UTIMENSAT
    mov     edi, AT_FDCWD
    mov     rsi, dest
    lea     rdx, [rbx + ST_ATIME]
    mov     r10d, AT_SYMLINK_NOFOLLOW
    syscall
.ok:
    clc
    ret
.error:
    mov     rdi, dest
    call    failed
    stc
    ret

; finish_dir: the directory walk_path, stat rsi, is copied; now its times and
; mode can be set
finish_dir:
    push    rbx
    push    r12
    mov     rbx, rsi
    call    extend_dest
    cmp     byte [opt_p], 0
    je      .plain
    mov     eax, SYS_OPEN
    mov     rdi, dest
    mov     esi, WALK_DIRECTORY
    syscall
    test    rax, rax
    js      .error
    mov     r12, rax
    mov     rdi, rax
    call    keep_attributes
    mov     eax, SYS_CLOSE
    mov     rdi, r12
    syscall
    jmp     .out
.plain:
    mov     esi, [rbx + ST_MODE]        ;take back what .make added
    mov     eax, esi
    and     eax, 0o700
    cmp     eax, 0o700
    je      .out
    call    stat_dest
    mov     eax, [mask]
    not     eax
    and     eax, 0o777
    mov     esi, [rbx + ST_MODE]
    and     esi, eax
    mov     ecx, [rbx + ST_MODE]        ;but not from one that was there
    or      ecx, 0o700
    and     ecx, eax
    mov     edx, [dest_stat + ST_MODE]
    and     edx, 0o777
    cmp     ecx, edx
    jne     .out
    mov     eax, SYS_CHMOD
    mov     rdi, dest
    syscall
    test    rax, rax
    jns     .out
.error:
    mov     rdi, dest
    call    failed
.out:
    pop     r12
    pop     rbx
    ret
