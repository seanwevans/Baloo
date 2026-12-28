; src/pax.asm -- pax(1): write, list and extract archives, and copy files.
; Usage: pax [-cdnv] [-f ARCHIVE] [PATTERN...]
;        pax -r [-cdiknuv] [-f ARCHIVE] [-p STRING] [PATTERN...]
;        pax -w [-dHLv] [-x FORMAT] [-f ARCHIVE] [FILE...]
;        pax -rw [-dHklLuv] [-p STRING] [FILE...] DIRECTORY
;
;   -c  the members that match no pattern
;   -d  do not go into directories, nor let patterns stand for all in them
;   -f  the archive, instead of standard output or input
;   -H  follow links that are operands; -L all links
;   -k  keep the files that exist
;   -l  make links instead of copies where that is possible
;   -n  only the first member for each pattern
;   -p  what to preserve: a and m are not the times, o the owner, p the mode,
;       e everything
;   -r  extract the members; -w write an archive of the files, or of those that
;       standard input names; both: copy those into the directory
;   -u  keep the files that are not older
;   -v  show the names, or when listing more than that
;   -x  ustar, or pax, which has the exact times as well. Without it, only what
;       ustar has no space for is stored in the way of pax.
;
; Reads both formats and that of GNU tar, but not sparse files. In patterns "*"
; matches slashes as well.
;
; Nothing is written outside of the current directory: slashes at the start of
; a name are dropped, a name with ".." is refused, and symbolic links are made
; after all the rest, longer names first, so no member can go through one that
; came from the archive.
;
; A copy is made by a process that writes an archive to a pipe and one that
; extracts it. Out of scope are -a, -i, -o, -s, -t and -X, and cpio.

    %include "include/sysdefs.inc"

    %define PROG "pax"

    %include "include/util.inc"
    %include "include/permute.inc"
    %include "include/lines.inc"
    %include "include/accounts.inc"
    %include "include/walk.inc"
    %include "include/paths.inc"
    %include "include/msort.inc"

    %define SYS_FSTAT 5
    %define SYS_LSTAT 6
    %define SYS_LSEEK 8
    %define SYS_PIPE 22
    %define SYS_FCHDIR 81
    %define SYS_LCHOWN 94
    %define SYS_NEWFSTATAT 262
    %define SYS_LINKAT 265
    %define AT_CWD -100
    %define AT_NOFOLLOW 0x100
    %define AT_FOLLOW 0x400
    %define OPEN_NOFOLLOW 0x20000
    %define TIME_OMIT 0x3FFFFFFE
    %define ENOENT 2
    %define EISDIR 21
    %define ST_NLINK 16
    %define ST_ATIME 72
    %define ST_MTIME 88
    %define S_IFLNK 0xA000
    %define BLOCK 512
    %define IN_CAP 65536
    %define META_CAP (1 << 26)          ;long names and so on of one member
    %define BUCKETS 65536

    %define FORMAT_ANY 0
    %define FORMAT_USTAR 1
    %define FORMAT_PAX 2

; where a header has its fields
    %define H_NAME 0
    %define H_MODE 100
    %define H_UID 108
    %define H_GID 116
    %define H_SIZE 124
    %define H_MTIME 136
    %define H_SUM 148
    %define H_TYPE 156
    %define H_LINK 157
    %define H_MAGIC 257
    %define H_UNAME 265
    %define H_GNAME 297
    %define H_MAJOR 329
    %define H_MINOR 337
    %define H_PREFIX 345

; an entry of the table
    %define N_NEXT 0
    %define N_VALUE 8
    %define N_LEN 16
    %define N_KEY 24

; what a file is to get in the end
    %define M_MODE 0
    %define M_UID 4
    %define M_GID 8
    %define M_FLAGS 12
    %define M_TIMES 16                  ;as for utimensat
    %define M_SIZE 48
    %define MF_LINK 1                   ;a symbolic link
    %define MF_OLD 2                    ;it was there before
    %define MF_CANCELLED 4

; a symbolic link or a directory that has to wait: M_SIZE, and
    %define Q_NEXT 48
    %define Q_PATH 56
    %define Q_LEN 64
    %define Q_TARGET 72                 ;0 for directories
    %define Q_SIZE 80

; which things an extended header has given
    %define X_SIZE 1
    %define X_UID 2
    %define X_GID 4
    %define X_MTIME 8
    %define X_ATIME 16
    %define X_SPARSE 32

section .bss
    reader      resb LR_SIZE
    header      resb BLOCK
    saved_header resb BLOCK
    st_archive  resb 144
    st_old      resb 144
    st_other    resb 144
    archive     resq 1                  ;-f, or 0
    member_stat resq 1
    file_id     resq 2
    ext_len     resq 1
    buckets     resq BUCKETS
    keep_at     resq 1
    keep_left   resq 1
    meta_mem    resq 1
    meta_len    resq 1

    x_have      resd 1                  ;from headers in front of a member
    x_path      resq 2                  ;address and length
    x_link      resq 2
    x_size      resq 1
    x_uid       resq 1
    x_gid       resq 1
    x_mtime     resq 2
    x_atime     resq 2

    m_name      resq 2                  ;the member
    m_link      resq 2
    m_size      resq 1
    m_mtime     resq 2
    m_type      resb 1
    data_left   resq 1                  ;until the next header

    meta        resb M_SIZE
    queue       resq 1
    patterns    resq 1
    pattern_n   resq 1
    pattern_hit resq 1                  ;for each 0, 1, or a name with -n
    source_dir  resq 1                  ;descriptor, for copies
    child       resq 1
    pipe_fds    resd 2
    wait_status resd 1
    umask_now   resd 1
    walk_how    resd 1
    now         resq 2
    opt_c       resb 1
    opt_d       resb 1
    opt_k       resb 1
    opt_l       resb 1
    opt_n       resb 1
    opt_r       resb 1
    opt_u       resb 1
    opt_v       resb 1
    opt_w       resb 1
    keep_atime  resb 1
    keep_mtime  resb 1
    keep_owner  resb 1
    keep_mode   resb 1
    format      resb 1
    status      resb 1
    time_mem    resb 64
    own_name    resb 264
    own_link    resb 104
    account_mem resb 40
    dest        resb WALK_PATH_CAP + 8
    dest_link   resb WALK_PATH_CAP + 8
    ext_mem     resb 2 * WALK_PATH_CAP + IN_CAP + 2 * BLOCK
    in_mem      resb IN_CAP

section .rodata
    optstring   db "cdf:HklLnp:ruvwx:", 0
    s_ustar     db "ustar", 0
    s_pax       db "pax", 0
    s_extended  db "PaxHeaders/x"
    s_extended_len equ $ - s_extended
    prefix      db "pax: ", 0
    w_name      db ": the name does not fit in the archive", 10, 0
    w_number    db ": the owner, the size or the time does not fit in the archive", 10, 0
    w_socket    db ": sockets are not archived", 10, 0
    w_short     db ": the file became shorter", 10, 0
    r_dots      db ": not extracted, because the name has a '..'", 10, 0
    r_sparse    db ": not extracted, because it is a sparse file", 10, 0
    r_same      db ": this is the file itself", 10, 0
    r_missing   db ": not found in the archive", 10, 0
    k_path      db "path", 0
    k_link      db "linkpath", 0
    k_size      db "size", 0
    k_uid       db "uid", 0
    k_gid       db "gid", 0
    k_mtime     db "mtime", 0
    k_atime     db "atime", 0
    k_sparse    db "GNU.sparse.", 0
    s_arrow     db " -> ", 0
    s_equal     db " == ", 0
    s_types     db "-hlcbdp"            ;in the order of the type digits
    s_rwx       db "rwxrwxrwx"
    s_months    db "JanFebMarAprMayJunJulAugSepOctNovDec"

section .text
global _start

_start:
    args_init
    mov     byte [keep_atime], 1
    mov     byte [keep_mtime], 1
.options:
    mov     rdi, optstring
    call    getopt_any
    test    al, al
    jz      .parsed
    mov     rcx, opt_c
    cmp     al, 'c'
    je      .set
    mov     rcx, opt_d
    cmp     al, 'd'
    je      .set
    mov     rcx, opt_k
    cmp     al, 'k'
    je      .set
    mov     rcx, opt_l
    cmp     al, 'l'
    je      .set
    mov     rcx, opt_n
    cmp     al, 'n'
    je      .set
    mov     rcx, opt_r
    cmp     al, 'r'
    je      .set
    mov     rcx, opt_u
    cmp     al, 'u'
    je      .set
    mov     rcx, opt_v
    cmp     al, 'v'
    je      .set
    mov     rcx, opt_w
    cmp     al, 'w'
    je      .set
    cmp     al, 'f'
    je      .f
    cmp     al, 'H'
    je      .h
    cmp     al, 'L'
    je      .l
    cmp     al, 'p'
    je      .p
    cmp     al, 'x'
    jne     .usage
    mov     byte [format], FORMAT_USTAR
    mov     rdi, [opt_arg]
    mov     rsi, s_ustar
    call    streq
    je      .options
    mov     byte [format], FORMAT_PAX
    mov     rdi, [opt_arg]
    mov     rsi, s_pax
    call    streq
    je      .options
    die     1, "the format can be ustar or pax"
.set:
    mov     byte [rcx], 1
    jmp     .options
.f:
    mov     rax, [opt_arg]
    mov     [archive], rax
    jmp     .options
.h:
    mov     dword [walk_how], WALK_OPERAND
    jmp     .options
.l:
    mov     dword [walk_how], WALK_ALL
    jmp     .options
.p:
    mov     rsi, [opt_arg]
.preserve:
    lodsb
    test    al, al
    jz      .options
    cmp     al, 'a'
    je      .p_a
    cmp     al, 'm'
    je      .p_m
    cmp     al, 'o'
    je      .p_o
    cmp     al, 'p'
    je      .p_p
    cmp     al, 'e'
    jne     .usage
    mov     byte [keep_atime], 1
    mov     byte [keep_mtime], 1
    mov     byte [keep_owner], 1
.p_p:
    mov     byte [keep_mode], 1
    jmp     .preserve
.p_a:
    mov     byte [keep_atime], 0
    jmp     .preserve
.p_m:
    mov     byte [keep_mtime], 0
    jmp     .preserve
.p_o:
    mov     byte [keep_owner], 1
    jmp     .preserve

.parsed:
    cmp     byte [opt_d], 0
    jne     .flat
    or      dword [walk_how], WALK_RECURSE
.flat:
    mov     eax, SYS_UMASK
    xor     edi, edi
    syscall
    mov     [umask_now], eax
    mov     edi, eax
    mov     eax, SYS_UMASK
    syscall
    cmp     byte [opt_w], 0
    je      .read
    cmp     byte [opt_r], 0
    jne     .copy

    mov     rdi, [archive]
    test    rdi, rdi
    jz      .opened
    mov     eax, SYS_OPEN
    mov     esi, O_WRONLY | O_CREAT | O_TRUNC
    mov     edx, 0o666
    syscall
    test    rax, rax
    js      .badarchive
    mov     rdi, rax
    mov     eax, SYS_DUP2
    mov     esi, STDOUT_FILENO
    syscall
.opened:
    mov     eax, SYS_FSTAT              ;it does not go into itself
    mov     edi, STDOUT_FILENO
    mov     rsi, st_archive
    syscall
.write:
    mov     qword [walk_pre], add_member
    mov     qword [walk_post], .nothing
    call    next_arg
    mov     rbx, rax
    test    rax, rax
    jz      .names
.operand:
    call    .add
    call    next_arg
    mov     rbx, rax
    test    rax, rax
    jnz     .operand
    jmp     .finish
.names:
    mov     rdi, reader
    call    lr_next
    jc      .names_end
    mov     byte [rsi + rdx], 0
    mov     rbx, rsi
    call    .add
    jmp     .names
.names_end:
    mov     rax, [reader + LR_ERR]
    test    rax, rax
    jz      .finish
    xor     edi, edi
    call    warn_errno
    mov     byte [status], 1
.finish:                                ;two empty blocks
    call    clear_header
    call    out_header
    call    out_header
    movzx   edi, byte [status]
    or      dil, [walk_failed]
    jmp     finish_rdi
.add:
    mov     rdi, rbx
    mov     esi, [walk_how]
    call    walk
.nothing:
    ret

.read:
    mov     rax, [opt_idx]
    mov     rcx, [opt_argc]
    sub     rcx, rax
    mov     [pattern_n], rcx
    mov     rdx, [opt_argv]
    lea     rax, [rdx + rax*8]
    mov     [patterns], rax
    lea     rdi, [rcx*8 + 8]
    call    xalloc
    mov     [pattern_hit], rax
    mov     rdi, [archive]
    test    rdi, rdi
    jz      read_archive
    mov     eax, SYS_OPEN
    xor     esi, esi
    xor     edx, edx
    syscall
    test    rax, rax
    js      .badarchive
    mov     rdi, rax
    mov     eax, SYS_DUP2
    xor     esi, esi
    syscall
    jmp     read_archive
.badarchive:
    mov     rdi, [archive]
    call    warn_errno
    finish  1

.copy:
    cmp     qword [archive], 0
    jne     .usage
    mov     rax, [opt_argc]
    dec     rax
    cmp     rax, [opt_idx]
    jb      .usage
    mov     [opt_argc], rax
    mov     rcx, [opt_argv]
    mov     rbx, [rcx + rax*8]          ;the directory
    mov     eax, SYS_OPEN
    mov     rdi, rbx
    mov     esi, WALK_DIRECTORY
    syscall
    test    rax, rax
    js      .baddir
    mov     r12, rax
    mov     eax, SYS_FSTAT
    mov     rdi, r12
    mov     rsi, st_archive
    syscall
    mov     rbx, path_dot
    mov     eax, SYS_OPEN
    mov     rdi, rbx
    mov     esi, WALK_DIRECTORY
    syscall
    test    rax, rax
    js      .baddir
    mov     [source_dir], rax
    mov     byte [format], FORMAT_PAX
    xor     ebx, ebx
    mov     eax, SYS_PIPE
    mov     rdi, pipe_fds
    syscall
    test    rax, rax
    js      .baddir
    mov     eax, SYS_FORK
    syscall
    test    rax, rax
    js      .baddir
    jnz     .parent
    mov     byte [opt_v], 0             ;that is for the other one
    mov     eax, SYS_CLOSE
    mov     edi, [pipe_fds]
    syscall
    mov     eax, SYS_DUP2
    mov     edi, [pipe_fds + 4]
    mov     esi, STDOUT_FILENO
    syscall
    mov     eax, SYS_CLOSE
    mov     edi, [pipe_fds + 4]
    syscall
    jmp     .write
.parent:
    mov     [child], rax
    mov     eax, SYS_CLOSE
    mov     edi, [pipe_fds + 4]
    syscall
    mov     eax, SYS_DUP2
    mov     edi, [pipe_fds]
    xor     esi, esi
    syscall
    mov     eax, SYS_CLOSE
    mov     edi, [pipe_fds]
    syscall
    mov     rdi, r12
    mov     eax, SYS_FCHDIR
    syscall
    test    rax, rax
    jns     read_archive
.baddir:
    mov     rdi, rbx
    call    warn_errno
    finish  1
.usage:
    usage   1, "pax [-r | -w | -rw] [-cdHklLnuv] [-p STRING] [-x FORMAT] [-f ARCHIVE] [PATTERN | FILE...] [DIRECTORY]"

; ---------------------------------------------------------------------------
; Memory
; ---------------------------------------------------------------------------

; length: rdx = length of the string rsi
length:
    xor     edx, edx
.byte:
    cmp     byte [rsi + rdx], 0
    je      .out
    inc     rdx
    jmp     .byte
.out:
    ret

; keep: rax = rdi bytes for good
keep:
    add     rdi, 7
    and     rdi, -8
    cmp     rdi, [keep_left]
    jbe     .take
    push    rdi
    add     rdi, 1 << 20
    mov     [keep_left], rdi
    call    xalloc
    mov     [keep_at], rax
    pop     rdi
.take:
    mov     rax, [keep_at]
    add     [keep_at], rdi
    sub     [keep_left], rdi
    ret

; keep_string: rax = a copy of the rdx bytes at rsi, and a 0
keep_string:
    push    rsi
    push    rdx
    lea     rdi, [rdx + 1]
    call    keep
    pop     rcx
    pop     rsi
    mov     rdi, rax
    rep     movsb
    mov     byte [rdi], 0
    ret

; table_find: rax = the entry with the rdx bytes at rsi as its key, or 0;
; r8 = the list that it belongs to
table_find:
    mov     eax, 2166136261
    xor     ecx, ecx
.hash:
    cmp     rcx, rdx
    jae     .hashed
    movzx   r8d, byte [rsi + rcx]
    xor     eax, r8d
    imul    eax, eax, 16777619
    inc     rcx
    jmp     .hash
.hashed:
    mov     r8d, eax
    shr     r8d, 16
    xor     eax, r8d
    movzx   eax, ax
    lea     r8, [buckets + rax*8]
    mov     rax, [r8]
.entry:
    test    rax, rax
    jz      .out
    cmp     [rax + N_LEN], rdx
    jne     .next
    push    rsi
    lea     rdi, [rax + N_KEY]
    mov     rcx, rdx
    cmp     al, al
    repe    cmpsb
    pop     rsi
    je      .out
.next:
    mov     rax, [rax + N_NEXT]
    jmp     .entry
.out:
    ret

; table_add: the same with the value rdi, for a key that is not there
table_add:
    push    rdi
    call    table_find
    push    r8
    push    rsi
    push    rdx
    lea     rdi, [rdx + N_KEY]
    call    keep
    pop     rcx
    pop     rsi
    pop     r8
    pop     qword [rax + N_VALUE]
    mov     [rax + N_LEN], rcx
    mov     rdx, [r8]
    mov     [rax + N_NEXT], rdx
    mov     [r8], rax
    lea     rdi, [rax + N_KEY]
    rep     movsb
    ret

; ---------------------------------------------------------------------------
; Writing
; ---------------------------------------------------------------------------

; add_member: put walk_path, stat rsi, in the archive
add_member:
    push    rbx
    push    r12
    push    r13
    mov     rbx, rsi
    mov     [member_stat], rsi
    mov     r12, -1                     ;descriptor
    xor     r13d, r13d                  ;size
    mov     rax, [rbx + ST_DEV]
    cmp     rax, [st_archive + ST_DEV]
    jne     .other
    mov     rax, [rbx + ST_INO]
    cmp     rax, [st_archive + ST_INO]
    jne     .other
    pop     r13                         ;nor is the directory that is copied to
    pop     r12
    pop     rbx
    stc
    ret
.other:
    call    clear_header
    mov     qword [ext_len], 0
    cmp     byte [opt_v], 0
    je      .quiet
    mov     rsi, walk_path
    call    err_str
    mov     rsi, util_nl
    call    err_str
.quiet:
    mov     eax, [rbx + ST_MODE]
    and     eax, S_IFMT
    shr     eax, 12
    mov     cl, '0'
    cmp     eax, 8
    je      .file
    mov     cl, '5'
    cmp     eax, 4
    je      .typed
    mov     cl, '2'
    cmp     eax, 10
    je      .link
    mov     cl, '6'
    cmp     eax, 1
    je      .typed
    mov     cl, '3'
    cmp     eax, 2
    je      .device
    mov     cl, '4'
    cmp     eax, 6
    je      .device
    mov     rsi, w_socket
    jmp     .complain

.file:
    mov     [header + H_TYPE], cl
    mov     eax, SYS_OPEN
    mov     rdi, walk_path
    xor     esi, esi
    xor     edx, edx
    syscall
    test    rax, rax
    js      .fail
    mov     r12, rax
    mov     eax, SYS_FSTAT              ;it may have changed
    mov     rdi, r12
    mov     rsi, rbx
    syscall
    mov     r13, [rbx + 48]
    cmp     qword [rbx + ST_NLINK], 1
    jbe     .named
    mov     rax, [rbx + ST_DEV]         ;is it in the archive already?
    mov     [file_id], rax
    mov     rax, [rbx + ST_INO]
    mov     [file_id + 8], rax
    mov     rsi, file_id
    mov     edx, 16
    call    table_find
    test    rax, rax
    jz      .named
    mov     rsi, [rax + N_VALUE]
    call    length
    cmp     rdx, 100
    jbe     .again
    cmp     byte [format], FORMAT_USTAR
    je      .named                      ;then it is there twice
.again:
    mov     byte [header + H_TYPE], '1'
    xor     r13d, r13d
    call    put_link
    jmp     .named
.link:
    mov     [header + H_TYPE], cl
    mov     eax, SYS_READLINK
    mov     rdi, walk_path
    mov     rsi, in_mem
    mov     edx, IN_CAP
    syscall
    test    rax, rax
    js      .fail
    mov     rdx, rax
    cmp     rax, 100
    jbe     .fits
    cmp     byte [format], FORMAT_USTAR
    je      .badname
.fits:
    mov     rsi, in_mem
    call    put_link
    jmp     .named
.device:
    mov     [header + H_TYPE], cl
    mov     rax, [rbx + 40]             ;st_rdev
    mov     rdx, rax
    shr     rdx, 32
    and     edx, 0xFFFFF000
    mov     ecx, eax
    shr     ecx, 8
    and     ecx, 0xFFF
    or      edx, ecx                    ;major
    mov     rcx, rax
    shr     rcx, 12
    and     ecx, 0xFFFFFF00
    movzx   eax, al
    or      ecx, eax                    ;minor
    push    rcx
    mov     eax, edx
    mov     rdi, header + H_MAJOR
    mov     ecx, 7
    call    put_octal
    pop     rax
    jc      .badnumber
    mov     rdi, header + H_MINOR
    mov     ecx, 7
    call    put_octal
    jc      .badnumber
    jmp     .named
.typed:
    mov     [header + H_TYPE], cl
.named:
    call    put_name
    jc      .badname
    mov     eax, [rbx + ST_MODE]
    and     eax, 0o7777
    mov     rdi, header + H_MODE
    mov     ecx, 7
    call    put_octal
    mov     eax, [rbx + 28]
    mov     rdi, header + H_UID
    mov     ecx, 7
    mov     rsi, k_uid
    call    put_number
    jc      .badnumber
    mov     eax, [rbx + 32]
    mov     rdi, header + H_GID
    mov     ecx, 7
    mov     rsi, k_gid
    call    put_number
    jc      .badnumber
    mov     rax, r13
    mov     rdi, header + H_SIZE
    mov     ecx, 11
    mov     rsi, k_size
    call    put_number
    jc      .badnumber
    call    put_times
    jc      .badnumber
    call    put_magic
    mov     edi, [rbx + 28]
    call    uid_name
    mov     rdi, header + H_UNAME
    call    .account
    mov     edi, [rbx + 32]
    call    gid_name
    mov     rdi, header + H_GNAME
    call    .account
    call    out_extended
    call    out_summed
    test    r12, r12
    js      .out
    cmp     byte [header + H_TYPE], '1'
    je      .out
    cmp     qword [rbx + ST_NLINK], 1
    jbe     .data
    mov     rsi, walk_path              ;further links refer to this one
    mov     rdx, [walk_len]
    call    keep_string
    push    rax
    mov     rsi, file_id
    mov     edx, 16
    call    table_find
    test    rax, rax
    jz      .new
    pop     rdx
    jmp     .data
.new:
    mov     rsi, file_id
    mov     edx, 16
    pop     rdi
    call    table_add
.data:
    call    put_data
    jmp     .out

.account:                               ;31 bytes of rsi, rdx to rdi
    jc      .unknown
    mov     rcx, rdx
    cmp     rcx, 31
    ja      .unknown
    rep     movsb
.unknown:
    ret

.badname:
    mov     rsi, w_name
    jmp     .complain
.badnumber:
    mov     rsi, w_number
.complain:
    call    complain
    jmp     .out
.fail:
    mov     rdi, walk_path
    call    warn_errno
    mov     byte [status], 1
.out:
    test    r12, r12
    js      .closed
    mov     eax, SYS_CLOSE
    mov     rdi, r12
    syscall
.closed:
    pop     r13
    pop     r12
    pop     rbx
    clc
    ret

; complain: "pax: walk_path" and then rsi
complain:
    push    rsi
    mov     rsi, prefix
    call    err_str
    mov     rsi, walk_path
    call    err_str
    pop     rsi
    call    err_str
    mov     byte [status], 1
    ret

; put_name: walk_path to the header, a directory with a slash, or to the
; extended one. CF set when it does not fit.
put_name:
    mov     rdx, [walk_len]
    mov     rsi, walk_path
    cmp     byte [header + H_TYPE], '5'
    jne     .measure
    cmp     byte [rsi + rdx - 1], '/'
    je      .measure
    cmp     rdx, WALK_PATH_CAP - 1
    jae     .bad
    mov     byte [rsi + rdx], '/'       ;for a moment
    inc     rdx
.measure:
    mov     rcx, rdx
    cmp     rdx, 100
    jbe     .short
    sub     rcx, 101                    ;the first slash that leaves 100
.slash:
    cmp     rcx, 155
    ja      .no
    lea     rax, [rcx + 1]
    cmp     rax, rdx
    jae     .no
    cmp     byte [rsi + rcx], '/'
    je      .split
    inc     rcx
    jmp     .slash
.split:
    test    rcx, rcx
    jz      .no
    push    rcx
    mov     rdi, header + H_PREFIX
    rep     movsb
    pop     rax
    inc     rsi
    mov     rcx, rdx
    sub     rcx, rax
    dec     rcx
.short:
    mov     rdi, header + H_NAME
    rep     movsb
    call    .restore
    clc
    ret
.no:
    cmp     byte [format], FORMAT_USTAR
    je      .refused
    push    rsi
    mov     rcx, rdx
    mov     rdx, rsi
    mov     rsi, k_path
    call    ext_add
    pop     rsi
    mov     edx, 99                     ;for programs that ignore that
    mov     ecx, 99
    jmp     .short
.refused:
    call    .restore
.bad:
    stc
    ret
.restore:
    mov     rcx, [walk_len]
    mov     byte [walk_path + rcx], 0
    ret

; put_data: r13 bytes of the descriptor r12, padded to whole blocks
put_data:
    push    r14
    mov     r14, r13
.more:
    test    r14, r14
    jz      .pad
    mov     eax, SYS_READ
    mov     rdi, r12
    mov     rsi, in_mem
    mov     edx, IN_CAP
    cmp     rdx, r14
    jbe     .read
    mov     rdx, r14
.read:
    syscall
    cmp     rax, -EINTR
    je      .more
    test    rax, rax
    js      .fail
    jz      .ended
    sub     r14, rax
    mov     rdx, rax
    mov     rsi, in_mem
    call    out_buf
    jmp     .more
.fail:
    mov     rdi, walk_path
    call    warn_errno
    mov     byte [status], 1
    jmp     .pad
.ended:
    mov     rsi, w_short
    call    complain
.pad:                                   ;also for what could not be read
    lea     rcx, [r13 + BLOCK - 1]
    and     rcx, -BLOCK
    sub     rcx, r13
    add     r14, rcx
.zero:
    test    r14, r14
    jz      .out
    xor     eax, eax
    call    out_byte
    dec     r14
    jmp     .zero
.out:
    pop     r14
    ret

clear_header:
    mov     rdi, header
    xor     eax, eax
    mov     ecx, BLOCK
    rep     stosb
    ret

out_header:
    mov     rsi, header
    mov     edx, BLOCK
    jmp     out_buf

; put_link: rdx bytes at rsi as the target of the link
put_link:
    cmp     rdx, 100
    jbe     .short
    push    rsi
    mov     rcx, rdx
    mov     rdx, rsi
    mov     rsi, k_link
    call    ext_add
    pop     rsi
    mov     edx, 99
.short:
    mov     rcx, rdx
    mov     rdi, header + H_LINK
    rep     movsb
    ret

; put_number: like put_octal, but one that does not fit goes to the extended
; header as rsi, if there can be one
put_number:
    push    rax
    push    rdi
    push    rcx
    call    put_octal
    pop     rcx
    pop     rdi
    pop     rax
    jnc     .out
    cmp     byte [format], FORMAT_USTAR
    je      .bad
    push    rsi
    push    rax
    xor     eax, eax
    call    put_octal
    pop     rax
    mov     rdi, time_mem
    call    decimal
    pop     rsi
    mov     rdx, time_mem
    mov     rcx, rdi
    sub     rcx, rdx
    call    ext_add
    clc
.out:
    ret
.bad:
    stc
    ret

; decimal: the number rax to rdi, which goes past it
decimal:
    mov     ecx, 10
    xor     esi, esi
.digit:
    xor     edx, edx
    div     rcx
    add     edx, '0'
    push    rdx
    inc     esi
    test    rax, rax
    jnz     .digit
.store:
    pop     rax
    stosb
    dec     esi
    jnz     .store
    ret

; put_times: those of the stat rbx. ustar has whole seconds from 1970 on.
; CF set when that is not enough.
put_times:
    mov     rax, [rbx + ST_MTIME]
    test    rax, rax
    js      .odd
    mov     rdi, header + H_MTIME
    mov     ecx, 11
    call    put_octal
    jc      .odd
    cmp     byte [format], FORMAT_PAX
    je      .both
    clc
    ret
.odd:
    xor     eax, eax
    mov     rdi, header + H_MTIME
    mov     ecx, 11
    call    put_octal
    cmp     byte [format], FORMAT_USTAR
    jne     .extended
    bt      qword [rbx + ST_MTIME], 63
    cmc                                 ;before 1970 it is just 1970
    ret
.both:
    mov     rsi, k_atime
    lea     rdi, [rbx + ST_ATIME]
    call    .put
.extended:
    mov     rsi, k_mtime
    lea     rdi, [rbx + ST_MTIME]
.put:
    push    rsi
    mov     rax, [rdi]
    mov     r8, [rdi + 8]
    mov     rdi, time_mem
    test    rax, rax
    jns     .positive
    mov     byte [rdi], '-'
    inc     rdi
    neg     rax
    test    r8, r8
    jz      .positive
    dec     rax
    neg     r8
    add     r8, 1000000000
.positive:
    call    decimal
    mov     byte [rdi], '.'
    lea     rsi, [rdi + 9]
    lea     rdx, [rdi + 10]
    push    rdx
    mov     rax, r8
    mov     ecx, 10
.fraction:
    xor     edx, edx
    div     rcx
    add     dl, '0'
    mov     [rsi], dl
    dec     rsi
    cmp     rsi, rdi
    ja      .fraction
    pop     rcx
    pop     rsi
    mov     rdx, time_mem
    sub     rcx, rdx
    call    ext_add
    clc
    ret

put_magic:
    mov     dword [header + H_MAGIC], 'usta'
    mov     dword [header + H_MAGIC + 4], 0x30300072 ;"r", 0, "00"
    ret

; ext_add: a record for the extended header, rsi = key, the value is the rcx
; bytes at rdx
ext_add:
    push    rbx
    push    r12
    push    r13
    mov     rbx, rsi
    mov     r12, rdx
    mov     r13, rcx
    call    length
    lea     r8, [rdx + r13 + 3]         ;" ", "=" and a newline
    mov     ecx, 1                      ;the length counts its own digits
    mov     eax, 10
.digits:
    lea     r9, [r8 + rcx]
    cmp     r9, rax
    jb      .counted
    inc     ecx
    lea     rax, [rax + rax*4]
    add     rax, rax
    jmp     .digits
.counted:
    mov     r10, rdx
    mov     rax, r9
    mov     rdi, [ext_len]
    add     rdi, ext_mem
    add     [ext_len], r9
    call    decimal
    mov     al, ' '
    stosb
    mov     rsi, rbx
    mov     rcx, r10
    rep     movsb
    mov     al, '='
    stosb
    mov     rsi, r12
    mov     rcx, r13
    rep     movsb
    mov     al, 10
    stosb
    pop     r13
    pop     r12
    pop     rbx
    ret

; out_extended: the extended header, when there are records for it
out_extended:
    cmp     qword [ext_len], 0
    je      .out
    mov     rsi, header
    mov     rdi, saved_header
    mov     ecx, BLOCK
    rep     movsb
    call    clear_header
    mov     rsi, s_extended
    mov     rdi, header + H_NAME
    mov     ecx, s_extended_len
    rep     movsb
    mov     byte [header + H_TYPE], 'x'
    mov     eax, 0o644
    mov     rdi, header + H_MODE
    mov     ecx, 7
    call    put_octal
    xor     eax, eax
    mov     rdi, header + H_UID
    mov     ecx, 7
    call    put_octal
    xor     eax, eax
    mov     rdi, header + H_GID
    mov     ecx, 7
    call    put_octal
    mov     rax, [ext_len]
    mov     rdi, header + H_SIZE
    mov     ecx, 11
    call    put_octal
    xor     eax, eax
    mov     rdi, header + H_MTIME
    mov     ecx, 11
    call    put_octal
    call    put_magic
    call    out_summed
    mov     rcx, [ext_len]              ;zeros up to the end of the block
    lea     rdi, [ext_mem + rcx]
    neg     rcx
    and     ecx, BLOCK - 1
    lea     rdx, [rcx + rdi]
    sub     rdx, ext_mem
    xor     eax, eax
    rep     stosb
    mov     rsi, ext_mem
    call    out_buf
    mov     rsi, saved_header
    mov     rdi, header
    mov     ecx, BLOCK
    rep     movsb
.out:
    ret

; out_summed: the header, with its checksum
out_summed:
    call    checksum
    mov     rdi, header + H_SUM
    mov     ecx, 6
    call    put_octal
    mov     word [header + H_SUM + 6], 0x2000 ;0, " "
    jmp     out_header

; put_octal: rcx digits of rax at rdi; CF set when that is not enough
put_octal:
    mov     edx, eax
    and     edx, 7
    add     dl, '0'
    mov     [rdi + rcx - 1], dl
    shr     rax, 3
    dec     rcx
    jnz     put_octal
    neg     rax                         ;CF = is there anything left?
    ret

; checksum: eax = that of the header, where its own field counts as spaces
checksum:
    xor     eax, eax
    xor     ecx, ecx
.byte:
    movzx   edx, byte [header + rcx]
    lea     esi, [rcx - H_SUM]
    cmp     esi, 8
    jae     .add
    mov     edx, ' '
.add:
    add     eax, edx
    inc     ecx
    cmp     ecx, BLOCK
    jb      .byte
    ret

; ---------------------------------------------------------------------------
; Reading
; ---------------------------------------------------------------------------
read_archive:
    mov     edi, META_CAP
    call    xalloc
    mov     [meta_mem], rax
    mov     eax, 201                    ;time, for lists
    xor     edi, edi
    syscall
    mov     [now], rax
.fresh:                                 ;forget the headers of the last member
    xor     eax, eax
    mov     [x_have], eax
    mov     [x_path], rax
    mov     [x_link], rax
    mov     [meta_len], rax
.next:
    call    read_header
    jc      .end                        ;nothing at all is fine as well
    cmp     byte [header], 0
    je      .end
    call    checksum
    mov     ebx, eax
    mov     rsi, header + H_SUM
    mov     ecx, 8
    call    get_octal
    cmp     rax, rbx
    jne     .bad
    mov     rsi, header + H_SIZE
    mov     ecx, 12
    call    get_octal
    mov     r12, rax
    mov     bl, [header + H_TYPE]
    cmp     bl, 'x'
    je      .extended
    cmp     bl, 'L'
    je      .longname
    cmp     bl, 'K'
    je      .longlink
    cmp     bl, 'g'
    je      .ignored
    call    describe
    mov     rax, [m_size]
    call    set_left
    call    selected
    jc      .skip
    cmp     byte [opt_r], 0
    jne     .extract
    call    list_member
    jmp     .skip
.extract:
    call    extract
.skip:
    call    skip_data
    jmp     .fresh
.ignored:
    mov     rax, r12
    call    set_left
    call    skip_data
    jmp     .next
.end:
    call    finish_queue
    mov     eax, SYS_LSEEK              ;let the writer of a pipe finish
    xor     edi, edi
    xor     esi, esi
    mov     edx, 1
    syscall
    test    rax, rax
    jns     .drained
.drain:
    xor     eax, eax
    xor     edi, edi
    mov     rsi, in_mem
    mov     edx, IN_CAP
    syscall
    cmp     rax, -EINTR
    je      .drain
    test    rax, rax
    jg      .drain
.drained:
    call    check_patterns
    cmp     qword [child], 0
    je      .done
.wait:
    mov     eax, SYS_WAIT4
    mov     rdi, [child]
    mov     rsi, wait_status
    xor     edx, edx
    xor     r10d, r10d
    syscall
    cmp     rax, -EINTR
    je      .wait
    cmp     dword [wait_status], 0
    je      .done
    mov     byte [status], 1
.done:
    movzx   edi, byte [status]
    jmp     finish_rdi
.bad:
    call    finish_queue
    die     1, "this is not a tar archive, or it is damaged"
.short:
    call    finish_queue
    die     1, "the archive is incomplete"

; a header with the name of the next member: just that in GNU's format...
.longname:
    mov     rbp, x_path
    jmp     .long
.longlink:
    mov     rbp, x_link
.long:
    call    load
    mov     rsi, rax
    call    length
    mov     [rbp], rsi
    mov     [rbp + 8], rdx
    jmp     .next
; ...and in that of POSIX records "LENGTH KEY=VALUE" with a newline
.extended:
    call    load
    mov     rbx, rax                    ;record
    lea     r12, [rax + r13]            ;end of all
.record:
    cmp     rbx, r12
    jae     .next
    xor     eax, eax
    mov     rsi, rbx
.length:
    movzx   ecx, byte [rsi]
    inc     rsi
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .lengthened
    lea     rax, [rax + rax*4]
    lea     rax, [rcx + rax*2]
    cmp     rax, r13
    ja      .bad
    jmp     .length
.lengthened:
    lea     rbp, [rbx + rax]            ;end of this one
    cmp     rbp, r12
    ja      .bad
    cmp     rsi, rbp
    jae     .bad
    mov     byte [rbp - 1], 0
    call    record
    mov     rbx, rbp
    jmp     .record

; record: rsi = "KEY=VALUE", which ends at rbp - 1
record:
    mov     rdi, k_path
    mov     rax, x_path
    call    .key
    je      .string
    mov     rdi, k_link
    mov     rax, x_link
    call    .key
    je      .string
    mov     ecx, X_SIZE
    mov     rdi, k_size
    mov     rax, x_size
    call    .key
    je      .number
    mov     ecx, X_UID
    mov     rdi, k_uid
    mov     rax, x_uid
    call    .key
    je      .number
    mov     ecx, X_GID
    mov     rdi, k_gid
    mov     rax, x_gid
    call    .key
    je      .number
    mov     ecx, X_MTIME
    mov     rdi, k_mtime
    mov     rax, x_mtime
    call    .key
    je      .time
    mov     ecx, X_ATIME
    mov     rdi, k_atime
    mov     rax, x_atime
    call    .key
    je      .time
    mov     rdi, k_sparse
    mov     ecx, 11
    repe    cmpsb
    jne     .out
    or      dword [x_have], X_SPARSE
.out:
    ret
.key:                                   ;ZF set and rdx = value if it is rdi
    xor     edx, edx
.char:
    mov     r8b, [rdi + rdx]
    test    r8b, r8b
    jz      .equal
    cmp     r8b, [rsi + rdx]
    jne     .no
    inc     edx
    jmp     .char
.equal:
    cmp     byte [rsi + rdx], '='
    lea     rdx, [rsi + rdx + 1]
.no:
    ret
.string:
    mov     [rax], rdx
    mov     rcx, rbp
    sub     rcx, rdx
    dec     rcx
    mov     [rax + 8], rcx
    cmp     rcx, 0                      ;an empty one is as if it were not there
    jne     .out
    mov     qword [rax], 0
    ret
.number:
    or      [x_have], ecx
    xor     r8d, r8d
.digit:
    movzx   ecx, byte [rdx]
    inc     rdx
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .numbered
    imul    r8, r8, 10
    jo      read_archive.bad
    add     r8, rcx
    jo      read_archive.bad
    jmp     .digit
.numbered:
    mov     [rax], r8
    ret
.time:
    or      [x_have], ecx
    xor     r8d, r8d                    ;seconds
    xor     r9d, r9d                    ;1 when it is negative
    cmp     byte [rdx], '-'
    jne     .second
    inc     r9d
    inc     rdx
.second:
    movzx   ecx, byte [rdx]
    inc     rdx
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .point
    lea     r8, [r8 + r8*4]
    lea     r8, [rcx + r8*2]
    jmp     .second
.point:
    xor     r10d, r10d                  ;nanoseconds
    mov     r11d, 100000000             ;what the next digit is worth
    cmp     ecx, '.' - '0'
    jne     .sign
.fraction:
    movzx   ecx, byte [rdx]
    inc     rdx
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .sign
    imul    ecx, r11d
    add     r10d, ecx
    push    rax
    push    rdx
    mov     eax, r11d
    xor     edx, edx
    mov     ecx, 10
    div     ecx
    mov     r11d, eax
    pop     rdx
    pop     rax
    jmp     .fraction
.sign:
    test    r9d, r9d
    jz      .timed
    neg     r8
    test    r10d, r10d
    jz      .timed
    dec     r8
    neg     r10d
    add     r10d, 1000000000
.timed:
    mov     [rax], r8
    mov     [rax + 8], r10
    ret

; load: the r12 bytes of a member -> rax, r13 = their number, and a 0 after them
load:
    mov     r13, r12
    cmp     r12, 1 << 24                ;no name is that long
    ja      read_archive.bad
    add     r12, BLOCK - 1
    and     r12, -BLOCK
    mov     rax, [meta_len]
    lea     rcx, [rax + r12 + 1]
    cmp     rcx, META_CAP
    ja      read_archive.bad
    mov     [meta_len], rcx
    add     rax, [meta_mem]
    push    rax
    mov     rsi, rax
    mov     rdx, r12
    call    read_full
    pop     rax
    jc      read_archive.short
    mov     byte [rax + r13], 0
    ret

; set_left: rax bytes and what fills their last block are to be read
set_left:
    test    rax, rax
    js      read_archive.bad
    add     rax, BLOCK - 1
    js      read_archive.bad
    and     rax, -BLOCK
    mov     [data_left], rax
    ret

; read_data: up to IN_CAP of that to in_mem, rax = their number
read_data:
    mov     edx, IN_CAP
    cmp     rdx, [data_left]
    jbe     .read
    mov     rdx, [data_left]
.read:
    mov     rsi, in_mem
    call    read_full
    jc      read_archive.short
    sub     [data_left], rax
    ret

skip_data:
    cmp     qword [data_left], 0
    je      .out
    call    read_data
    jmp     skip_data
.out:
    ret

; read_header: the next one; CF set at the end
read_header:
    mov     rsi, header
    mov     edx, BLOCK
    call    read_full
    jnc     .out
    test    rax, rax
    jnz     read_archive.short
    stc
.out:
    ret

; describe: fill in the member from its header, whose size is r12, and those
; that were in front of it
describe:
    mov     al, [header + H_TYPE]
    test    al, al
    jz      .file
    cmp     al, '7'
    jne     .typed
.file:
    mov     al, '0'
.typed:
    mov     [m_type], al
    mov     rsi, [x_path]
    mov     rdx, [x_path + 8]
    test    rsi, rsi
    jnz     .named
    mov     rdi, own_name
    cmp     dword [header + H_MAGIC], 'usta'
    jne     .name
    cmp     word [header + H_MAGIC + 4], 'r' ;GNU's own has other things there
    jne     .name
    cmp     byte [header + H_PREFIX], 0
    je      .name
    mov     rsi, header + H_PREFIX
    mov     ecx, 155
    call    .field
    mov     byte [rdi], '/'
    inc     rdi
.name:
    mov     rsi, header + H_NAME
    mov     ecx, 100
    call    .field
    mov     rsi, own_name
    mov     rdx, rdi
    sub     rdx, rsi
.named:
    mov     [m_name], rsi
    mov     [m_name + 8], rdx
    cmp     byte [m_type], '0'          ;old archives have directories like this
    jne     .link
    cmp     byte [rsi + rdx - 1], '/'
    jne     .link
    mov     byte [m_type], '5'
.link:
    mov     rsi, [x_link]
    mov     rdx, [x_link + 8]
    test    rsi, rsi
    jnz     .linked
    mov     rdi, own_link
    mov     rsi, header + H_LINK
    mov     ecx, 100
    call    .field
    mov     rsi, own_link
    mov     rdx, rdi
    sub     rdx, rsi
.linked:
    mov     [m_link], rsi
    mov     [m_link + 8], rdx
    mov     rax, r12
    test    dword [x_have], X_SIZE
    jz      .size
    mov     rax, [x_size]
.size:
    movzx   ecx, byte [m_type]          ;links, directories and so on have no
    sub     ecx, '1'                    ;data, whatever the size is
    cmp     ecx, 5
    ja      .sized
    xor     eax, eax
.sized:
    mov     [m_size], rax
    mov     rsi, header + H_MODE
    mov     ecx, 8
    call    get_octal
    and     eax, 0o7777
    mov     [meta + M_MODE], eax
    mov     dword [meta + M_FLAGS], 0
    mov     rsi, header + H_UID
    mov     ecx, 8
    call    get_octal
    test    dword [x_have], X_UID
    cmovnz  rax, [x_uid]
    mov     [meta + M_UID], eax
    mov     rsi, header + H_GID
    mov     ecx, 8
    call    get_octal
    test    dword [x_have], X_GID
    cmovnz  rax, [x_gid]
    mov     [meta + M_GID], eax
    mov     rsi, header + H_MTIME
    mov     ecx, 12
    call    get_octal
    xor     edx, edx
    test    dword [x_have], X_MTIME
    cmovnz  rax, [x_mtime]
    cmovnz  rdx, [x_mtime + 8]
    mov     [m_mtime], rax
    mov     [m_mtime + 8], rdx
    mov     ecx, TIME_OMIT
    cmp     byte [keep_mtime], 0
    cmove   rdx, rcx
    mov     [meta + M_TIMES + 16], rax
    mov     [meta + M_TIMES + 24], rdx
    mov     qword [meta + M_TIMES + 8], TIME_OMIT
    test    dword [x_have], X_ATIME
    jz      .owner
    cmp     byte [keep_atime], 0
    je      .owner
    mov     rax, [x_atime]
    mov     rdx, [x_atime + 8]
    mov     [meta + M_TIMES], rax
    mov     [meta + M_TIMES + 8], rdx
.owner:
    cmp     byte [opt_r], 0             ;names mean more than numbers, unless
    je      .out                        ;this is the same system
    cmp     byte [keep_owner], 0
    je      .out
    cmp     qword [child], 0
    jne     .out
    mov     rsi, header + H_UNAME
    call    .account
    jz      .group
    mov     rdi, account_mem
    call    name_uid
    jc      .group
    mov     [meta + M_UID], eax
.group:
    mov     rsi, header + H_GNAME
    call    .account
    jz      .out
    mov     rdi, account_mem
    call    name_gid
    jc      .out
    mov     [meta + M_GID], eax
.out:
    ret
.account:
    mov     rdi, account_mem
    mov     ecx, 32
    call    .field
    cmp     byte [account_mem], 0
    ret
.field:                                 ;up to ecx bytes of a string to rdi
    mov     al, [rsi]
    test    al, al
    jz      .ended
    mov     [rdi], al
    inc     rsi
    inc     rdi
    dec     ecx
    jnz     .field
.ended:
    mov     byte [rdi], 0
    ret

; get_octal: the number in the rcx bytes at rsi -> rax; also as GNU tar stores
; it when it is too large for that
get_octal:
    xor     eax, eax
    test    byte [rsi], 0x80
    jnz     .binary
.blank:
    cmp     byte [rsi], ' '
    jne     .digit
    inc     rsi
    dec     ecx
    jnz     .blank
    ret
.digit:
    movzx   edx, byte [rsi]
    inc     rsi
    sub     edx, '0'
    cmp     edx, 7
    ja      .out
    lea     rax, [rdx + rax*8]
    dec     ecx
    jnz     .digit
.out:
    ret
.binary:
    mov     rax, [rsi + rcx - 8]
    bswap   rax
    cmp     ecx, 8
    jne     .out
    btr     rax, 63                     ;the mark is in there
    ret

; ---------------------------------------------------------------------------
; Patterns
; ---------------------------------------------------------------------------

; selected: CF clear when the member is wanted
selected:
    cmp     qword [pattern_n], 0
    jne     .patterns
    clc
    ret
.patterns:
    push    rbx
    push    r12
    push    r13
    xor     ebx, ebx
    xor     r12d, r12d                  ;1 when one matches
.each:
    mov     r13, [pattern_hit]
    lea     r13, [r13 + rbx*8]
    cmp     byte [opt_n], 0
    je      .match
    mov     rdi, [r13]
    test    rdi, rdi
    jz      .match
    mov     rsi, [m_name]               ;only what is in the first one
.under:
    mov     al, [rdi]
    test    al, al
    jz      .below
    cmp     al, [rsi]
    jne     .next
    inc     rdi
    inc     rsi
    jmp     .under
.below:
    cmp     byte [rsi - 1], '/'
    je      .hit
    cmp     byte [rsi], '/'
    jne     .next
    jmp     .hit
.match:
    mov     rax, [patterns]
    mov     rdi, [rax + rbx*8]
    mov     rsi, [m_name]
    call    glob
    jc      .next
    cmp     qword [r13], 0
    jne     .hit
    mov     rsi, [m_name]
    mov     rdx, [m_name + 8]
    call    keep_string
    mov     [r13], rax
.hit:
    mov     r12d, 1
.next:
    inc     rbx
    cmp     rbx, [pattern_n]
    jb      .each
    xor     r12b, [opt_c]
    cmp     r12b, 1                     ;CF when it is 0
    pop     r13
    pop     r12
    pop     rbx
    ret

; check_patterns: complain about those that nothing has matched
check_patterns:
    push    rbx
    xor     ebx, ebx
    cmp     byte [opt_c], 0
    jne     .out
.each:
    cmp     rbx, [pattern_n]
    jae     .out
    mov     rax, [pattern_hit]
    cmp     qword [rax + rbx*8], 0
    jne     .next
    mov     rax, [patterns]
    mov     rdi, [rax + rbx*8]
    mov     rsi, r_missing
    call    complain_of
.next:
    inc     rbx
    jmp     .each
.out:
    pop     rbx
    ret

; glob: CF clear when the pattern rdi matches the name rsi, or a directory that
; it is in
glob:
    xor     r8d, r8d                    ;after the last "*"
    xor     r9d, r9d                    ;the text that it has got so far
.next:
    movzx   eax, byte [rdi]
    inc     rdi
    test    eax, eax
    jz      .end
    cmp     eax, '*'
    je      .star
    movzx   edx, byte [rsi]
    test    edx, edx
    jz      .no                         ;more of the text for "*" cannot help
    inc     rsi
    cmp     eax, '?'
    je      .next
    cmp     eax, '['
    je      .bracket
    cmp     eax, '\'
    jne     .char
    cmp     byte [rdi], 0
    je      .char
    movzx   eax, byte [rdi]
    inc     rdi
.char:
    cmp     eax, edx
    je      .next
.back:
    test    r8, r8
    jz      .no
    inc     r9
    mov     rdi, r8
    mov     rsi, r9
    cmp     byte [rsi - 1], 0
    jne     .next
.no:
    stc
    ret
.star:
    mov     r8, rdi
    mov     r9, rsi
    jmp     .next
.end:
    mov     al, [rsi]
    test    al, al
    jz      .yes
    cmp     al, '/'
    jne     .back
    cmp     byte [rsi + 1], 0
    je      .yes
    cmp     byte [opt_d], 0
    jne     .back
.yes:
    clc
    ret

.bracket:                               ;dl = the character
    mov     r10, rdi
    xor     r11d, r11d                  ;1 for "!", 2 = found
    mov     al, [rdi]
    cmp     al, '!'
    je      .negated
    cmp     al, '^'
    jne     .first
.negated:
    inc     rdi
    or      r11d, 1
.first:
    mov     rcx, rdi
.member:
    mov     al, [rdi]
    test    al, al
    jz      .literal                    ;it is not closed
    cmp     al, ']'
    jne     .inside
    cmp     rdi, rcx
    jne     .closed
.inside:
    inc     rdi
    cmp     al, '\'
    jne     .plain
    cmp     byte [rdi], 0
    je      .plain
    mov     al, [rdi]
    inc     rdi
.plain:
    mov     ah, al                      ;the end of the range
    cmp     byte [rdi], '-'
    jne     .range
    cmp     byte [rdi + 1], ']'
    je      .range
    cmp     byte [rdi + 1], 0
    je      .range
    mov     ah, [rdi + 1]
    add     rdi, 2
.range:
    cmp     dl, al
    jb      .member
    cmp     dl, ah
    ja      .member
    or      r11d, 2
    jmp     .member
.closed:
    inc     rdi
    cmp     r11d, 1
    je      .next
    cmp     r11d, 2
    je      .next
    jmp     .back
.literal:
    mov     rdi, r10
    mov     eax, '['
    jmp     .char

; ---------------------------------------------------------------------------
; Listing
; ---------------------------------------------------------------------------
list_member:
    cmp     byte [opt_v], 0
    jne     .long
    mov     rsi, [m_name]
    mov     rdx, [m_name + 8]
    call    out_buf
    mov     al, 10
    jmp     out_byte
.long:
    push    rbx
    push    r12
    push    r13
    movzx   eax, byte [m_type]
    sub     eax, '0'
    cmp     eax, 6
    jbe     .known
    xor     eax, eax
.known:
    mov     al, [s_types + rax]
    cmp     al, 'h'
    jne     .type
    mov     al, '-'
.type:
    call    out_byte
    xor     ebx, ebx
.bit:
    mov     eax, [meta + M_MODE]
    mov     ecx, ebx
    shl     eax, cl
    bt      eax, 8
    mov     al, '-'
    jnc     .shown
    mov     al, [s_rwx + rbx]
.shown:
    mov     ecx, ebx                    ;s, S, t and T are in the place of x
    cmp     ecx, 2
    mov     edx, 0o4000
    je      .special
    cmp     ecx, 5
    mov     edx, 0o2000
    je      .special
    cmp     ecx, 8
    mov     edx, 0o1000
    jne     .put
.special:
    test    [meta + M_MODE], edx
    jz      .put
    cmp     al, 'x'
    mov     al, 's'
    mov     dl, 't'
    je      .lower
    mov     al, 'S'
    mov     dl, 'T'
.lower:
    cmp     ecx, 8
    jne     .put
    mov     al, dl
.put:
    call    out_byte
    inc     ebx
    cmp     ebx, 9
    jb      .bit
    mov     eax, 1                      ;links are not counted
    mov     r8d, 3
    mov     r9b, ' '
    call    out_uint_pad
    mov     rsi, header + H_UNAME
    mov     r12d, [meta + M_UID]
    call    .account
    mov     rsi, header + H_GNAME
    mov     r12d, [meta + M_GID]
    call    .account
    mov     al, ' '
    call    out_byte
    movzx   eax, byte [m_type]
    sub     eax, '3'
    cmp     eax, 1
    jbe     .device
    mov     rax, [m_size]
    mov     r8d, 8
    mov     r9b, ' '
    call    out_uint_pad
    jmp     .date
.device:
    mov     rsi, header + H_MAJOR
    mov     ecx, 8
    call    get_octal
    mov     r8d, 3
    mov     r9b, ' '
    call    out_uint_pad
    mov     al, ','
    call    out_byte
    mov     rsi, header + H_MINOR
    mov     ecx, 8
    call    get_octal
    mov     r8d, 4
    mov     r9b, ' '
    call    out_uint_pad
.date:
    mov     al, ' '
    call    out_byte
    call    out_date
    mov     al, ' '
    call    out_byte
    mov     rsi, [m_name]
    mov     rdx, [m_name + 8]
    call    out_buf
    mov     rsi, s_arrow
    cmp     byte [m_type], '2'
    je      .link
    mov     rsi, s_equal
    cmp     byte [m_type], '1'
    jne     .end
.link:
    call    out_str
    mov     rsi, [m_link]
    mov     rdx, [m_link + 8]
    call    out_buf
.end:
    mov     al, 10
    call    out_byte
    pop     r13
    pop     r12
    pop     rbx
    ret

.account:                               ;a blank and the name, or r12d
    push    rsi
    mov     al, ' '
    call    out_byte
    pop     rsi
    mov     rdi, account_mem
    mov     ecx, 32
    call    describe.field
    mov     r13, rdi
    sub     r13, account_mem
    jnz     .name
    mov     eax, r12d
    mov     rdi, account_mem
    call    decimal
    mov     byte [rdi], 0
    mov     r13, rdi
    sub     r13, account_mem
.name:
    mov     rsi, account_mem
    call    out_str
.pad:
    cmp     r13, 8
    jae     .out
    mov     al, ' '
    call    out_byte
    inc     r13
    jmp     .pad
.out:
    ret

; out_date: the time of the member as ls does it, in UTC
out_date:
    push    rbx
    push    r12
    push    r13
    mov     rax, [m_mtime]
    cqo
    mov     ecx, 86400
    idiv    rcx
    test    rdx, rdx
    jns     .day
    add     rdx, 86400
    dec     rax
.day:
    mov     r13, rdx                    ;second of the day
    add     rax, 719468                 ;days since March 1st of the year 0
    cqo
    mov     ecx, 146097
    idiv    rcx
    test    rdx, rdx
    jns     .era
    add     rdx, 146097
    dec     rax
.era:
    imul    r12, rax, 400               ;year
    mov     rsi, rdx                    ;day of the era
    mov     rax, rdx
    mov     ecx, 1460
    xor     edx, edx
    div     rcx
    mov     rdi, rsi
    sub     rdi, rax
    mov     rax, rsi
    mov     ecx, 36524
    xor     edx, edx
    div     rcx
    add     rdi, rax
    mov     rax, rsi
    mov     ecx, 146096
    xor     edx, edx
    div     rcx
    sub     rdi, rax
    mov     rax, rdi
    mov     ecx, 365
    xor     edx, edx
    div     rcx                         ;year of the era
    add     r12, rax
    imul    rdi, rax, 365
    mov     rcx, rax
    shr     rcx, 2
    add     rdi, rcx
    mov     ecx, 100
    xor     edx, edx
    div     rcx
    sub     rdi, rax
    sub     rsi, rdi                    ;day of the year
    lea     rax, [rsi + rsi*4 + 2]
    mov     ecx, 153
    xor     edx, edx
    div     rcx
    mov     rbx, rax                    ;month from March
    imul    rax, rax, 153
    add     rax, 2
    mov     ecx, 5
    xor     edx, edx
    div     rcx
    sub     rsi, rax
    inc     rsi                         ;day of the month
    push    rsi
    add     ebx, 2
    cmp     ebx, 12
    jb      .month
    sub     ebx, 12
    inc     r12
.month:
    lea     rsi, [rbx + rbx*2]
    add     rsi, s_months
    mov     edx, 3
    call    out_buf
    pop     rax
    mov     r8d, 3
    mov     r9b, ' '
    call    out_uint_pad
    mov     al, ' '
    call    out_byte
    mov     rax, [now]
    sub     rax, [m_mtime]
    cmp     rax, 15778476               ;half a year
    ja      .year
    mov     rax, r13
    xor     edx, edx
    mov     ecx, 3600
    div     rcx
    mov     rbx, rdx
    mov     r8d, 2
    mov     r9b, '0'
    call    out_uint_pad
    mov     al, ':'
    call    out_byte
    mov     rax, rbx
    xor     edx, edx
    mov     ecx, 60
    div     rcx
    mov     r8d, 2
    mov     r9b, '0'
    call    out_uint_pad
    jmp     .out
.year:
    mov     rax, r12
    test    rax, rax
    jns     .positive
    neg     rax
.positive:
    mov     r8d, 5
    mov     r9b, ' '
    call    out_uint_pad
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret

; ---------------------------------------------------------------------------
; Extracting
; ---------------------------------------------------------------------------

; complain_of: "pax: rdi" and then rsi
complain_of:
    push    rsi
    push    rdi
    mov     rsi, prefix
    call    err_str
    pop     rsi
    call    err_str
    pop     rsi
    call    err_str
    mov     byte [status], 1
    ret

; clean_name: the name rsi to rdi without "//", "." and slashes at the ends;
; rdx = its length. CF set after a message when it has "..", or is too long.
clean_name:
    push    rbx
    push    r12
    mov     rbx, rsi
    mov     r12, rdi
    mov     r8, rdi
    lea     r9, [rdi + WALK_PATH_CAP - 1]
.component:
    cmp     byte [rsi], '/'
    jne     .start
    inc     rsi
    jmp     .component
.start:
    mov     al, [rsi]
    test    al, al
    jz      .end
    cmp     al, '.'
    jne     .slash
    mov     al, [rsi + 1]
    test    al, al
    jz      .end
    cmp     al, '/'
    je      .dot
    cmp     al, '.'
    jne     .slash
    mov     al, [rsi + 2]
    test    al, al
    jz      .dots
    cmp     al, '/'
    je      .dots
.slash:
    cmp     r8, r12
    je      .copy
    mov     byte [r8], '/'
    inc     r8
.copy:
    mov     al, [rsi]
    test    al, al
    jz      .end
    cmp     al, '/'
    je      .component
    cmp     r8, r9
    jae     .long
    mov     [r8], al
    inc     r8
    inc     rsi
    jmp     .copy
.dot:
    inc     rsi
    jmp     .component
.end:
    mov     byte [r8], 0
    mov     rdx, r8
    sub     rdx, r12
    clc
.out:
    pop     r12
    pop     rbx
    ret
.dots:
    mov     rdi, rbx
    mov     rsi, r_dots
    call    complain_of
    stc
    jmp     .out
.long:
    mov     rdi, rbx
    mov     rax, -ENAMETOOLONG
    call    warn_errno
    mov     byte [status], 1
    stc
    jmp     .out

; extract: make the file that the member describes
extract:
    push    rbx
    push    r12
    push    r13
    mov     rsi, [m_name]
    mov     rdi, dest
    call    clean_name
    jc      .out
    mov     r12, rdx                    ;length of the name
    test    rdx, rdx
    jnz     .named
    cmp     byte [m_type], '5'          ;"./" is the current directory
    jne     .out
    mov     word [dest], '.'
    inc     r12
.named:
    mov     rdi, dest
    mov     rsi, r_sparse
    cmp     byte [m_type], 'S'
    je      .refuse
    test    dword [x_have], X_SPARSE
    jnz     .refuse
    movzx   eax, byte [m_type]          ;a volume, or for an older GNU tar
    cmp     al, 'V'
    je      .out
    cmp     al, 'M'
    je      .out
    cmp     al, 'D'
    je      .out

    xor     r13d, r13d                  ;type of the file that is there
    mov     eax, SYS_LSTAT
    mov     rdi, dest
    mov     rsi, st_old
    syscall
    test    rax, rax
    js      .examined
    mov     r13d, [st_old + ST_MODE]
    and     r13d, S_IFMT
    cmp     byte [opt_k], 0
    jne     .out
    cmp     byte [m_type], '5'
    je      .examined
    cmp     byte [opt_u], 0
    je      .same
    mov     rax, [st_old + ST_MTIME]
    cmp     rax, [m_mtime]
    jg      .out
    jl      .same
    mov     rax, [st_old + ST_MTIME + 8]
    cmp     rax, [m_mtime + 8]
    jge     .out
.same:
    cmp     qword [child], 0
    je      .examined
    mov     eax, SYS_NEWFSTATAT
    mov     rdi, [source_dir]
    mov     rsi, [m_name]
    mov     rdx, st_other
    mov     r10d, AT_NOFOLLOW
    syscall
    test    rax, rax
    js      .examined
    call    same_file
    mov     rdi, dest
    mov     rsi, r_same
    jne     .examined
    cmp     byte [opt_l], 0             ;then it is a link already
    jne     .out
    jmp     .refuse
.examined:
    cmp     byte [opt_v], 0
    je      .quiet
    mov     rsi, [m_name]
    call    err_str
    mov     rsi, util_nl
    call    err_str
.quiet:
    mov     rsi, dest                   ;a link that waits is not wanted now
    mov     rdx, r12
    call    table_find
    test    rax, rax
    jz      .kind
    mov     rcx, [rax + N_VALUE]
    or      dword [rcx + M_FLAGS], MF_CANCELLED
.kind:
    movzx   eax, byte [m_type]
    cmp     al, '5'
    je      .directory
    cmp     al, '2'
    je      .symlink
    cmp     al, '1'
    je      .hardlink
    cmp     al, '3'
    je      .device
    cmp     al, '4'
    je      .device
    cmp     al, '6'
    je      .device

    call    .make_link
    jc      .out
    call    .remove
    jc      .fail
    mov     rdi, .open_file
    call    create
    js      .fail
    mov     rbx, rax
    mov     r13, [m_size]
.data:
    test    r13, r13
    jz      .written
    call    read_data
    mov     rdx, rax
    cmp     rdx, r13
    jbe     .write
    mov     rdx, r13                    ;the rest fills the block
.write:
    sub     r13, rdx
    mov     rdi, rbx
    mov     rsi, in_mem
    call    write_all
    jnc     .data
    push    rax
    mov     eax, SYS_CLOSE
    mov     rdi, rbx
    syscall
    pop     rax
    jmp     .fail
.written:
    mov     eax, SYS_CLOSE
    mov     rdi, rbx
    syscall
    test    rax, rax
    js      .fail
    jmp     .finish

.open_file:
    mov     eax, SYS_OPEN
    mov     rdi, dest
    mov     esi, O_WRONLY | O_CREAT | O_EXCL | OPEN_NOFOLLOW
    mov     edx, 0o600
    syscall
    ret

.device:
    call    .remove
    jc      .fail
    mov     rsi, header + H_MAJOR
    mov     ecx, 8
    call    get_octal
    mov     ebx, eax
    mov     rsi, header + H_MINOR
    mov     ecx, 8
    call    get_octal
    mov     ecx, ebx                    ;put them together as the kernel does
    and     ecx, 0xFFF
    shl     ecx, 8
    movzx   edx, al
    or      ecx, edx
    and     eax, 0xFFFFFF00
    shl     rax, 12
    or      rcx, rax
    and     ebx, 0xFFFFF000
    shl     rbx, 32
    or      rbx, rcx
    mov     rdi, .make_node
    call    create
    js      .fail
.finish:
    mov     rdi, dest
    mov     rsi, meta
    call    set_meta
    jmp     .out
.make_node:
    mov     eax, SYS_MKNOD
    mov     rdi, dest
    movzx   ecx, byte [m_type]
    mov     esi, 0x2000 | 0o600
    cmp     cl, '3'
    je      .node
    mov     esi, 0x6000 | 0o600
    cmp     cl, '4'
    je      .node
    mov     esi, 0x1000 | 0o600
.node:
    mov     rdx, rbx
    syscall
    ret

.directory:
    test    r13d, r13d
    jz      .new
    mov     eax, SYS_STAT               ;a link to one is as good
    mov     rdi, dest
    mov     rsi, st_other
    syscall
    test    rax, rax
    js      .replace
    mov     eax, [st_other + ST_MODE]
    and     eax, S_IFMT
    cmp     eax, S_IFDIR
    jne     .replace
    or      dword [meta + M_FLAGS], MF_OLD
    jmp     .queued
.replace:
    call    .remove
    jc      .fail
.new:
    mov     rdi, .make_dir
    call    create
    js      .fail
.queued:
    xor     edi, edi
    call    enqueue
    jmp     .out
.make_dir:
    mov     eax, SYS_MKDIR
    mov     rdi, dest
    mov     esi, 0o700
    syscall
    ret

.symlink:
    mov     rsi, [m_link]
    mov     rdx, [m_link + 8]
    call    keep_string
    mov     rdi, rax
.later:
    or      dword [meta + M_FLAGS], MF_LINK
    call    enqueue
    jmp     .out

.hardlink:
    call    .make_link
    jc      .out
    mov     rsi, [m_link]
    mov     rdi, dest_link
    call    clean_name
    jc      .out
    mov     rsi, dest_link              ;to a symbolic link: make another one
    call    table_find
    test    rax, rax
    jz      .real
    mov     rax, [rax + N_VALUE]
    mov     rdi, [rax + Q_TARGET]
    test    rdi, rdi
    jz      .real
    test    dword [rax + M_FLAGS], MF_CANCELLED
    jz      .later
.real:
    test    r13d, r13d
    jz      .link
    mov     eax, SYS_LSTAT
    mov     rdi, dest_link
    mov     rsi, st_other
    syscall
    test    rax, rax
    js      .fail_link                  ;before anything is removed
    call    same_file
    je      .out
    call    .remove
    jc      .fail
.link:
    mov     rdi, .link_file
    call    create
    jns     .out
.fail_link:
    mov     rdi, dest_link
    cmp     rax, -ENOENT
    je      .report
.fail:
    mov     rdi, dest
.report:
    call    warn_errno
    mov     byte [status], 1
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret
.refuse:
    call    complain_of
    jmp     .out
.link_file:
    mov     eax, SYS_LINK
    mov     rdi, dest_link
    mov     rsi, dest
    syscall
    ret

; .make_link: -l; CF set when there is a link to the source now
.make_link:
    cmp     byte [opt_l], 0
    je      .none
    cmp     qword [child], 0
    je      .none
    call    .remove
    jc      .none
    mov     rdi, .link_source
    call    create
    js      .gone
    stc
    ret
.gone:
    xor     r13d, r13d
.none:
    clc
    ret
.link_source:
    mov     eax, SYS_LINKAT
    mov     rdi, [source_dir]
    mov     rsi, [m_name]
    mov     edx, AT_CWD
    mov     r10, dest
    xor     r8d, r8d
    test    dword [walk_how], WALK_ALL
    jz      .linkat
    mov     r8d, AT_FOLLOW
.linkat:
    movsxd  rdx, edx
    syscall
    ret

; .remove: what is there now, if r13d says there is; CF set and rax on failure
.remove:
    test    r13d, r13d
    jz      .none
    mov     rax, -EISDIR
    cmp     r13d, S_IFDIR
    je      .failed
    mov     eax, SYS_UNLINK
    mov     rdi, dest
    syscall
    xor     r13d, r13d
    test    rax, rax
    jns     .none
.failed:
    stc
    ret

; same_file: ZF set when st_old and st_other are the same
same_file:
    mov     rax, [st_old + ST_INO]
    cmp     rax, [st_other + ST_INO]
    jne     .out
    mov     rax, [st_old + ST_DEV]
    cmp     rax, [st_other + ST_DEV]
.out:
    ret

; create: call rdi, and if there is no directory for the file make that and
; call it again; SF set and rax = -errno on failure
create:
    push    rdi
    call    rdi
    pop     rdi
    cmp     rax, -ENOENT
    jne     .out
    push    rdi
    mov     rdi, dest
    call    make_above
    pop     rdi
    call    rdi
.out:
    test    rax, rax
    ret

; set_meta: owner, mode and times from rsi for the file rdi
set_meta:
    push    rbx
    push    r12
    push    r13
    mov     rbx, rdi
    mov     r12, rsi
    mov     r13d, 0o777                 ;the bits of the mode that count
    cmp     byte [keep_owner], 0
    je      .mode
    mov     eax, SYS_LCHOWN
    mov     esi, [r12 + M_UID]
    mov     edx, [r12 + M_GID]
    syscall
    test    rax, rax
    js      .not_owned
    cmp     byte [keep_mode], 0
    je      .mode
    mov     r13d, 0o6777
    jmp     .mode
.not_owned:
    call    .fail
.mode:
    test    dword [r12 + M_FLAGS], MF_LINK
    jnz     .times
    cmp     byte [keep_mode], 0
    jne     .exact
    test    dword [r12 + M_FLAGS], MF_OLD
    jnz     .times
    mov     eax, [umask_now]
    not     eax
    and     r13d, eax
    jmp     .change
.exact:
    or      r13d, 0o1000
.change:
    mov     esi, [r12 + M_MODE]
    and     esi, r13d
    mov     rdi, rbx
    mov     eax, SYS_CHMOD
    syscall
    test    rax, rax
    jns     .times
    call    .fail
.times:
    mov     rax, [r12 + M_TIMES + 8]
    and     rax, [r12 + M_TIMES + 24]
    cmp     rax, TIME_OMIT
    je      .out
    mov     eax, SYS_UTIMENSAT
    mov     rdi, AT_CWD
    mov     rsi, rbx
    lea     rdx, [r12 + M_TIMES]
    mov     r10d, AT_NOFOLLOW
    test    dword [r12 + M_FLAGS], MF_OLD
    jz      .utimes
    xor     r10d, r10d
.utimes:
    syscall
    test    rax, rax
    jns     .out
    call    .fail
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret
.fail:
    mov     rdi, rbx
    mov     byte [status], 1
    jmp     warn_errno

; enqueue: finish dest, with r12 bytes, in the end. It is a link to rdi, or
; when that is 0 a directory.
enqueue:
    push    rbx
    push    rdi
    mov     edi, Q_SIZE
    call    keep
    mov     rbx, rax
    pop     qword [rbx + Q_TARGET]
    mov     rdi, rbx
    mov     rsi, meta
    mov     ecx, M_SIZE
    rep     movsb
    mov     rsi, dest
    mov     rdx, r12
    call    keep_string
    mov     [rbx + Q_PATH], rax
    mov     [rbx + Q_LEN], r12
    mov     rax, [queue]
    mov     [rbx + Q_NEXT], rax
    mov     [queue], rbx
    cmp     qword [rbx + Q_TARGET], 0
    je      .out
    mov     rsi, dest
    mov     rdx, r12
    call    table_find
    test    rax, rax
    jz      .new
    mov     [rax + N_VALUE], rbx
    jmp     .out
.new:
    mov     rdi, rbx
    call    table_add
.out:
    pop     rbx
    ret

; finish_queue: make the symbolic links, and then set the times of directories,
; which change as long as files are made in them. A path is always longer than
; those of the directories it is in.
finish_queue:
    push    rbx
    push    r12
    push    r13
    xor     r12d, r12d
    mov     rax, [queue]
    test    rax, rax
    jz      .out
.count:
    inc     r12
    mov     rax, [rax + Q_NEXT]
    test    rax, rax
    jnz     .count
    lea     rdi, [r12*8]
    call    xalloc
    mov     rdi, rax
    lea     rcx, [rax + r12*8]          ;in the order that they came in
    mov     rax, [queue]
    mov     qword [queue], 0
.store:
    sub     rcx, 8
    mov     [rcx], rax
    mov     rax, [rax + Q_NEXT]
    test    rax, rax
    jnz     .store
    mov     rsi, r12
    mov     rdx, .compare
    call    msort
    mov     r13, rax
    xor     ebx, ebx
.link:
    mov     rdi, [r13 + rbx*8]
    cmp     qword [rdi + Q_TARGET], 0
    je      .next_link
    test    dword [rdi + M_FLAGS], MF_CANCELLED
    jnz     .next_link
    call    make_symlink
.next_link:
    inc     rbx
    cmp     rbx, r12
    jb      .link
    xor     ebx, ebx
.dir:
    mov     rsi, [r13 + rbx*8]
    cmp     qword [rsi + Q_TARGET], 0
    jne     .next_dir
    mov     rdi, [rsi + Q_PATH]
    call    set_meta
.next_dir:
    inc     rbx
    cmp     rbx, r12
    jb      .dir
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret
.compare:
    mov     rax, [rsi + Q_LEN]
    cmp     rax, [rdi + Q_LEN]
    ret

; make_symlink: the one that rdi describes
make_symlink:
    push    rbx
    push    r12
    mov     rbx, rdi
    mov     rsi, [rbx + Q_PATH]
    mov     rdi, dest
    mov     rcx, [rbx + Q_LEN]
    inc     rcx
    rep     movsb
    mov     r12, [rbx + Q_TARGET]
    mov     eax, SYS_UNLINK
    mov     rdi, dest
    syscall
    cmp     rax, -EISDIR
    je      .fail
    mov     rdi, .make
    call    create
    js      .fail
    mov     rdi, dest
    mov     rsi, rbx
    call    set_meta
.out:
    pop     r12
    pop     rbx
    ret
.fail:
    mov     rdi, dest
    call    warn_errno
    mov     byte [status], 1
    jmp     .out
.make:
    mov     eax, SYS_SYMLINK
    mov     rdi, r12
    mov     rsi, dest
    syscall
    ret

; read_full: rdx bytes to rsi; CF set and rax = their number if there are less
read_full:
    push    rbx
    push    r12
    push    r13
    xor     ebx, ebx
    mov     r12, rsi
    mov     r13, rdx
.more:
    cmp     rbx, r13
    jae     .full
    mov     eax, SYS_READ
    xor     edi, edi
    lea     rsi, [r12 + rbx]
    mov     rdx, r13
    sub     rdx, rbx
    syscall
    cmp     rax, -EINTR
    je      .more
    test    rax, rax
    js      .fail
    jz      .ended
    add     rbx, rax
    jmp     .more
.ended:
    stc
    jmp     .out
.full:
    clc
.out:
    mov     rax, rbx
    pop     r13
    pop     r12
    pop     rbx
    ret
.fail:
    mov     rdi, [archive]              ;0 for a pipe
    call    warn_errno
    finish  1
