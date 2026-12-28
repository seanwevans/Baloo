; src/pax.asm -- pax(1): write, list and extract archives, and copy files.
; Usage: pax [-cdinv] [-f ARCHIVE] [-o OPTIONS] [-s /OLD/NEW/] [PATTERN...]
;        pax -r [-cdiknuv] [-f ARCHIVE] [-o OPTIONS] [-p STRING] [-s /OLD/NEW/]
;            [PATTERN...]
;        pax -w [-adHiLtuvX] [-b SIZE] [-f ARCHIVE] [-o OPTIONS] [-s /OLD/NEW/]
;            [-x FORMAT] [FILE...]
;        pax -rw [-dHiklLtuvX] [-p STRING] [-s /OLD/NEW/] [FILE...] DIRECTORY
;
;   -a  add the files to the end of an archive; with -u only those that are newer
;       than in there
;   -b  the size of the archive is a multiple of this, 10240, or 5120 for cpio
;   -c  the members that match no pattern
;   -d  do not go into directories, nor let patterns stand for all in them
;   -f  the archive, instead of standard output or input
;   -H  follow links that are operands; -L all links
;   -i  ask on the terminal for the name of each file: nothing leaves it out, and
;       "." keeps its name
;   -k  keep the files that exist
;   -l  make links instead of copies where that is possible
;   -n  only the first member for each pattern
;   -o  "KEY=VALUE" and "KEY:=VALUE" records for the extended headers, or
;       instead of what these have; delete=PATTERN, exthdr.name=,
;       globexthdr.name=, linkdata, times, and listopt=FORMAT for lists.
;       invalid= is accepted, but names stay as they are in any case.
;   -p  what to preserve: a and m are not the times, o the owner, p the mode,
;       e everything
;   -r  extract the members; -w write an archive of the files, or of those that
;       standard input names; both: copy those into the directory
;   -s  change names as the command s of ed does, with the flags g, and p to
;       show it; a name that becomes empty is left out. The first -s that finds
;       something counts.
;   -t  set the times of access back to what they were before reading
;   -u  keep the files that are not older
;   -v  show the names, or when listing more than that
;   -X  do not go into directories on other devices
;   -x  ustar, or pax, which has the exact times as well, or cpio, or sv4cpio.
;       Without it, only what ustar has no space for is stored in the way of pax.
;
; Reads all of these, the format of GNU tar, and that of cpio with binary
; headers. Sparse files are read, but not written as such. In patterns "*"
; matches slashes as well.
;
; Nothing is written outside of the current directory: slashes at the start of
; a name are dropped, a name with ".." is refused, and symbolic links are made
; after all the rest, longer names first, so no member can go through one that
; came from the archive.
;
; A copy is made by a process that writes an archive to a pipe and one that
; extracts it, and changes names.

    %include "include/sysdefs.inc"

    %define PROG "pax"

    %include "include/util.inc"
    %include "include/permute.inc"
    %include "include/lines.inc"
    %include "include/accounts.inc"
    %include "include/walk.inc"
    %include "include/paths.inc"
    %include "include/msort.inc"
    %include "include/regex.inc"
    %include "include/timezone.inc"
    %include "include/datefmt.inc"
    %include "include/numformat.inc"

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
    %define FORMAT_CPIO 3               ;from here on
    %define FORMAT_NEW 4                ;sv4cpio
    %define FORMAT_BINARY 5             ;only for reading
    %define NAME_CAP (2 * WALK_PATH_CAP)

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

; -s and -o
    %define S_NEXT 0
    %define S_PROG 8
    %define S_NEW 16                    ;what is put in, up to a 0
    %define S_FLAGS 24                  ;1 = g, 2 = p
    %define S_SIZE 32
    %define L_NEXT 0
    %define L_KEY 8
    %define L_VALUE 16
    %define L_TEXT 24                   ;"KEY=VALUE"
    %define L_LEN 32
    %define L_SIZE 40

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
    x_uname     resq 2
    x_gname     resq 2
    x_spname    resq 2                  ;of a sparse file
    x_real      resq 1                  ;and its size
    x_mapped    resq 1                  ;1: its map comes before the data
    link_body   resb 1                  ;a link can have data
    sp_vals     resq 1                  ;offset and length of its parts
    sp_n        resq 1
    sp_cap      resq 1
    sp_block    resb BLOCK
    sp_left     resq 1                  ;of that block

    kind        resb 1                  ;FORMAT_... of what is read
    in_fd       resq 1
    in_total    resq 1                  ;bytes read
    header_at   resq 1                  ;where the first header of a member is
    written     resq 1
    block_size  resq 1                  ;-b
    top_dev     resq 1                  ;-X
    cf          resq 16                 ;the fields of a cpio header
    cf_raw      resb 112
    link_key    resq 2
    link_new    resb 1
    scanning    resb 1                  ;-a: only look for the end
    no_rename   resb 1
    id_next     resq 1                  ;numbers for cpio
    subs        resq 1                  ;-s, in order
    subs_end    resq 1
global_o    resq 2                  ;-o KEY=VALUE: first, and last
    each_o      resq 2                  ;-o KEY:=VALUE
    deletes     resq 2                  ;-o delete=
globals     resq 2                  ;from the archive
    listopt     resq 1
    ext_name    resq 1
    glob_name   resq 1
    ext_type    resb 1
    linkdata    resb 1
    opt_a       resb 1
    opt_i       resb 1
    opt_t       resb 1
    opt_X       resb 1
    tty         resb LR_SIZE
    new_len     resq 1
    m_source    resq 1                  ;the name before -s and -i
    m_stored    resq 1                  ;size in the archive
    sub_at      resq 1
    sub_mem     resb NAME_CAP + 8
    out_name    resb NAME_CAP + 8
    key_mem     resb NAME_CAP + 8
    mode_mem    resb 16
    mode_at     resq 1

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
    account_mem resb 264
    one         resb 8
    time_text   resq 1
    dest        resb WALK_PATH_CAP + 8
    dest_link   resb WALK_PATH_CAP + 8
    ext_mem     resb 2 * WALK_PATH_CAP + IN_CAP + 2 * BLOCK
    in_mem      resb IN_CAP

section .rodata
    optstring   db "ab:cdf:HiklLno:p:rs:tuvwXx:", 0
    s_ustar     db "ustar", 0
    s_pax       db "pax", 0
    s_cpio      db "cpio", 0
    s_new       db "sv4cpio", 0
    s_tty       db "/dev/tty", 0
    s_ask       db ": new name, or . to keep it, or nothing to leave it out? ", 0
    s_changed   db " >> ", 0
    s_trailer   db "TRAILER!!!", 0
    s_global    db "PaxHeaders/g", 0
    s_cpio_old  db "070707"
    s_cpio_new  db "070701"
    hex_digits  db "0123456789abcdef"
; the fields of cpio headers: numbers of digits, and then 0
    f_old       db 6, 6, 6, 6, 6, 6, 6, 11, 6, 11, 0
    s_recent    db "%b %e %H:%M", 0
    s_ago       db "%b %e  %Y", 0
    k_delete    db "delete", 0
    k_exthdr    db "exthdr.name", 0
    k_globhdr   db "globexthdr.name", 0
    k_invalid   db "invalid", 0
    k_linkdata  db "linkdata", 0
    k_listopt   db "listopt", 0
    k_times     db "times", 0
    invalids    db "bypass", 0, "rename", 0, "UTF-8", 0, "write", 0, "binary", 0, 0
    s_extended  db "PaxHeaders/x"
    s_extended_len equ $ - s_extended
    s_prog      db "pax: ", 0
    w_name      db ": the name does not fit in the archive", 10, 0
    w_number    db ": the owner, the size or the time does not fit in the archive", 10, 0
    w_socket    db ": sockets are not archived", 10, 0
    w_short     db ": the file became shorter", 10, 0
    r_dots      db ": not extracted, because the name has a '..'", 10, 0
    r_same      db ": this is the file itself", 10, 0
    r_missing   db ": not found in the archive", 10, 0
    k_path      db "path", 0
    k_link      db "linkpath", 0
    k_size      db "size", 0
    k_uid       db "uid", 0
    k_gid       db "gid", 0
    k_mtime     db "mtime", 0
    k_atime     db "atime", 0
    k_uname     db "uname", 0
    k_gname     db "gname", 0
    k_sp_name   db "GNU.sparse.name", 0
    k_sp_size   db "GNU.sparse.size", 0
    k_sp_real   db "GNU.sparse.realsize", 0
    k_sp_map    db "GNU.sparse.map", 0
    k_sp_offset db "GNU.sparse.offset", 0
    k_sp_bytes  db "GNU.sparse.numbytes", 0
    k_sp_major  db "GNU.sparse.major", 0
; for listopt
    k_name      db "name", 0
    k_linkname  db "linkname", 0
    k_mode      db "mode", 0
    k_typeflag  db "typeflag", 0
    k_devmajor  db "devmajor", 0
    k_devminor  db "devminor", 0
    k_chksum    db "chksum", 0
    s_arrow     db " -> ", 0
    s_equal     db " == ", 0
    s_types     db "-hlcbdp"            ;in the order of the type digits
    s_rwx       db "rwxrwxrwx"

section .text
global _start

_start:
    args_init
    mov     byte [keep_atime], 1
    mov     byte [keep_mtime], 1
    mov     qword [id_next], 1
    mov     rdi, [opt_envp]
    call    tz_init
.options:
    mov     rdi, optstring
    call    getopt_any
    test    al, al
    jz      .parsed
    mov     rcx, opt_a
    cmp     al, 'a'
    je      .set
    mov     rcx, opt_i
    cmp     al, 'i'
    je      .set
    mov     rcx, opt_t
    cmp     al, 't'
    je      .set
    mov     rcx, opt_X
    cmp     al, 'X'
    je      .set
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
    cmp     al, 'b'
    je      .b
    cmp     al, 'o'
    je      .o
    cmp     al, 's'
    je      .s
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
    mov     byte [format], FORMAT_CPIO
    mov     rdi, [opt_arg]
    mov     rsi, s_cpio
    call    streq
    je      .options
    mov     byte [format], FORMAT_NEW
    mov     rdi, [opt_arg]
    mov     rsi, s_new
    call    streq
    je      .options
    die     1, "the format can be ustar, pax, cpio or sv4cpio"
.b:
    call    block_option
    jmp     .options
.o:
    call    header_options
    jmp     .options
.s:
    call    substitution
    jmp     .options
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

    cmp     byte [format], FORMAT_ANY   ;-o is for the headers of pax
    jne     .has_format
    mov     rax, [global_o]
    or      rax, [each_o]
    jz      .has_format
    mov     byte [format], FORMAT_PAX
.has_format:
    mov     rdi, [archive]
    cmp     byte [opt_a], 0
    jne     .append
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
    mov     qword [walk_post], reset_atime
    cmp     byte [no_rename], 0
    jne     .no_global
    call    out_global
.no_global:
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

.append:                                ;find the end of what is there
    test    rdi, rdi
    jz      .usage
    mov     eax, SYS_OPEN
    mov     esi, O_RDWR | O_CREAT
    mov     edx, 0o666
    syscall
    test    rax, rax
    js      .badarchive
    mov     [in_fd], rax
    mov     byte [scanning], 1
    call    read_archive
    mov     al, [kind]
    test    al, al
    jz      .appended                   ;it is empty
    cmp     al, FORMAT_BINARY
    je      .other_format
    cmp     al, FORMAT_CPIO
    jae     .cpio_there
    cmp     byte [format], FORMAT_CPIO
    jae     .other_format
    jmp     .appended
.cpio_there:
    cmp     byte [format], FORMAT_ANY
    je      .as_there
    cmp     byte [format], al
    jne     .other_format
.as_there:
    mov     [format], al
.appended:
    mov     eax, SYS_LSEEK
    mov     rdi, [in_fd]
    mov     rsi, [header_at]
    mov     [written], rsi
    xor     edx, edx
    syscall
    test    rax, rax
    js      .badarchive
    mov     eax, SYS_FTRUNCATE
    mov     rdi, [in_fd]
    mov     rsi, [header_at]
    syscall
    mov     eax, SYS_DUP2
    mov     rdi, [in_fd]
    mov     esi, STDOUT_FILENO
    syscall
    jmp     .opened
.other_format:
    die     1, "the archive has another format"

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
.finish:
    call    out_end
    movzx   edi, byte [status]
    or      dil, [walk_failed]
    jmp     finish_rdi
.add:
    mov     rdi, rbx
    mov     esi, [walk_how]
    jmp     walk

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
    cmp     byte [opt_a], 0
    jne     .usage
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
    mov     byte [no_rename], 1
    mov     byte [opt_u], 0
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
    usage   1, "pax [-r | -w [-a] | -rw] [-cdHiklLntuvX] [-b SIZE] [-o OPTIONS] [-p STRING] [-s /OLD/NEW/[gp]] [-x FORMAT] [-f ARCHIVE] [PATTERN | FILE...] [DIRECTORY]"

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
; -b, -o and -s
; ---------------------------------------------------------------------------
block_option:
    mov     rsi, [opt_arg]
    xor     eax, eax
.digit:
    movzx   ecx, byte [rsi]
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .unit
    imul    rax, rax, 10
    add     rax, rcx
    inc     rsi
    cmp     rax, 1 << 30
    jbe     .digit
    jmp     .bad
.unit:
    mov     cl, [rsi]
    test    cl, cl
    jz      .check
    cmp     byte [rsi + 1], 0
    jne     .bad
    mov     edx, 512
    cmp     cl, 'b'
    je      .times
    mov     edx, 1024
    cmp     cl, 'k'
    je      .times
    mov     edx, 1 << 20
    cmp     cl, 'm'
    jne     .bad
.times:
    imul    rax, rdx
.check:
    test    rax, rax
    jz      .bad
    test    eax, BLOCK - 1
    jnz     .bad
    mov     rcx, 1 << 30
    cmp     rax, rcx
    ja      .bad
    mov     [block_size], rax
    ret
.bad:
    die     1, "the size for -b has to be a multiple of 512"

; add_node: a node of rdi bytes, zeroed, at the end of the list rbx -> rax
add_node:
    call    xalloc
    mov     rcx, [rbx + 8]
    test    rcx, rcx
    jnz     .link
    mov     rcx, rbx
.link:
    mov     [rcx], rax                  ;the first field is the next node
    mov     [rbx + 8], rax
    ret

; substitution: the argument of -s
substitution:
    push    rbx
    push    r12
    push    r13
    push    r14
    mov     r12, [opt_arg]
    mov     r13b, [r12]                 ;what is between the parts
    test    r13b, r13b
    jz      .bad
    inc     r12
    mov     rbx, subs
    mov     edi, S_SIZE
    call    add_node
    mov     r14, rax
    call    .part
    push    rsi
    mov     rdx, rdi
    sub     rdx, rsi
    xor     edi, edi
    call    rx_compile
    jc      .expression
    mov     [r14 + S_PROG], rax
    pop     rsi
    call    .part
    mov     [r14 + S_NEW], rsi
.flag:
    mov     al, [r12]
    inc     r12
    mov     ecx, 1
    cmp     al, 'g'
    je      .set
    mov     ecx, 2
    cmp     al, 'p'
    je      .set
    test    al, al
    jnz     .bad
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret
.set:
    or      [r14 + S_FLAGS], rcx
    jmp     .flag
.bad:
    die     1, "-s needs /OLD/NEW/, with g or p after it"
.expression:
    mov     rbx, rsi
    mov     rsi, s_prog
    call    err_str
    mov     rsi, rbx
    call    err_str
    mov     rsi, util_nl
    call    err_str
    finish  1
.part:                                  ;rsi to rdi = a copy of the next part
    mov     rsi, r12
    call    length
    lea     rdi, [rdx + 1]
    call    xalloc
    mov     rsi, rax
    mov     rdi, rax
.byte:
    mov     al, [r12]
    test    al, al
    jz      .bad
    inc     r12
    cmp     al, r13b
    je      .ended
    cmp     al, 92
    jne     .store
    mov     dl, [r12]
    test    dl, dl
    jz      .bad
    inc     r12
    cmp     dl, r13b
    je      .second
    stosb
.second:
    mov     al, dl
.store:
    stosb
    jmp     .byte
.ended:
    mov     byte [rdi], 0
    ret

; header_options: the argument of -o
header_options:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    mov     r12, [opt_arg]
.next:
    mov     al, [r12]                   ;blanks and commas in front
    cmp     al, ' '
    je      .skip
    cmp     al, 9
    je      .skip
    cmp     al, 10
    je      .skip
    cmp     al, ','
    je      .skip
    test    al, al
    jz      .out
    mov     rsi, r12
    call    length
    push    rdx
    lea     rdi, [rdx*2 + 8]
    call    xalloc
    pop     rdx
    mov     r13, rax                    ;the key, and after that "KEY=VALUE"
    lea     r14, [rax + rdx + 2]
    mov     rdi, rax
    xor     r15d, r15d                  ;0 without "=", 2 for ":="
.key:
    mov     al, [r12]
    test    al, al
    jz      .keyed
    cmp     al, ','
    je      .keyed
    inc     r12
    cmp     al, '='
    je      .equal
    cmp     al, ':'
    jne     .letter
    cmp     byte [r12], '='
    jne     .letter
    inc     r12
    mov     r15d, 2
    jmp     .keyed
.letter:
    stosb
    jmp     .key
.skip:
    inc     r12
    jmp     .next
.equal:
    mov     r15d, 1
.keyed:
    mov     byte [rdi], 0
    mov     rsi, r13                    ;"KEY="
    mov     rdi, r14
.copy:
    lodsb
    stosb
    test    al, al
    jnz     .copy
    mov     byte [rdi - 1], '='
    mov     rbx, rdi                    ;value
    push    rdi
    mov     rdi, r13
    mov     rsi, k_listopt
    call    streq
    pop     rdi
    je      .listopt
    test    r15d, r15d
    jz      .valued
.value:
    mov     al, [r12]
    test    al, al
    jz      .valued
    cmp     al, ','
    je      .valued
    inc     r12
    cmp     al, 92
    jne     .store
    cmp     byte [r12], ','
    jne     .store
    mov     al, ','
    inc     r12
.store:
    stosb
    jmp     .value
.valued:
    mov     byte [rdi], 0
    mov     [time_mem], rdi             ;its end
    mov     rsi, k_linkdata
    call    .is
    je      .linkdata
    mov     rsi, k_times
    call    .is
    je      .pax
    test    r15d, r15d
    jz      .bad
    mov     rcx, deletes
    mov     rsi, k_delete
    call    .is
    je      .node
    mov     rsi, k_exthdr
    call    .is
    mov     rcx, ext_name
    je      .set
    mov     rsi, k_globhdr
    call    .is
    mov     rcx, glob_name
    je      .set
    mov     rsi, k_invalid
    call    .is
    je      .invalid
    mov     rcx, global_o
    cmp     r15d, 2
    jne     .node
    mov     rcx, each_o
.node:
    push    rbx
    mov     rbx, rcx
    mov     edi, L_SIZE
    call    add_node
    pop     rbx
    mov     [rax + L_KEY], r13
    mov     [rax + L_VALUE], rbx
    mov     [rax + L_TEXT], r14
    mov     rcx, [time_mem]
    sub     rcx, r14
    mov     [rax + L_LEN], rcx
    jmp     .next
.set:
    mov     [rcx], rbx
    jmp     .next
.linkdata:
    mov     byte [linkdata], 1
.pax:
    cmp     byte [format], FORMAT_ANY
    jne     .next
    mov     byte [format], FORMAT_PAX
    jmp     .next
.invalid:
    mov     r15, invalids
.action:
    cmp     byte [r15], 0
    je      .bad
    mov     rdi, rbx
    mov     rsi, r15
    call    streq
    je      .next
    mov     rsi, r15
    call    length
    lea     r15, [r15 + rdx + 1]
    jmp     .action
.listopt:                               ;all that follows, after what was there
    mov     rsi, r12
    call    length
    push    rdx
    mov     rsi, [listopt]
    xor     edx, edx
    test    rsi, rsi
    jz      .none
    call    length
.none:
    push    rdx
    lea     rdi, [rdx + 1]
    add     rdi, [rsp + 8]
    call    xalloc
    pop     rcx
    mov     rsi, [listopt]
    mov     rdi, rax
    rep     movsb
    pop     rcx
    mov     rsi, r12
    rep     movsb
    mov     [listopt], rax
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret
.is:                                    ;ZF set when the key is rsi
    push    rcx
    mov     rdi, r13
    call    streq
    pop     rcx
    ret
.bad:
    mov     rdi, r13
    mov     rsi, .unknown
    call    complain_of
    finish  1
section .rodata
.unknown:
    db      ": unknown or wrong keyword for -o", 10, 0
section .text

; deleted: CF set when -o delete= has a pattern for the key rdi
deleted:
    push    rbx
    push    r12
    mov     r12, rdi
    mov     rbx, [deletes]
.next:
    test    rbx, rbx                    ;CF is clear
    jz      .out
    mov     rdi, [rbx + L_VALUE]
    mov     rsi, r12
    call    glob
    mov     rbx, [rbx + L_NEXT]
    jc      .next
    stc
.out:
    pop     r12
    pop     rbx
    ret

; rename: rsi, rdx = a name -> as -s and -i change it, with a 0 after it; rdx = 0
; when it is to be left out
rename:
    push    rbx
    push    r12
    push    r13
    mov     r12, rsi
    mov     r13, rdx
    mov     rbx, [subs]
.sub:
    test    rbx, rbx
    jz      .ask
    call    substitute
    mov     rbx, [rbx + S_NEXT]
    jc      .sub
    mov     r12, sub_mem
    mov     r13, [sub_at]
    sub     r13, r12
.ask:
    test    r13, r13
    jz      .out
    cmp     byte [opt_i], 0
    je      .out
    cmp     qword [tty + LR_FD], 0
    jne     .prompt
    mov     eax, SYS_OPEN
    mov     rdi, s_tty
    mov     esi, O_RDWR
    syscall
    test    rax, rax
    js      .no_tty
    mov     [tty + LR_FD], rax
.prompt:
    mov     rsi, r12
    mov     rdx, r13
    call    .say
    mov     rsi, s_ask
    call    length
    call    .say
    mov     rdi, tty
    call    lr_next
    jc      .ended
    test    rdx, rdx
    jz      .nothing
    mov     byte [rsi + rdx], 0
    cmp     rdx, NAME_CAP / 2
    ja      too_long
    cmp     word [rsi], '.'
    je      .out
    mov     r12, rsi
.nothing:
    mov     r13, rdx
.out:
    mov     rsi, r12
    mov     rdx, r13
    pop     r13
    pop     r12
    pop     rbx
    ret
.say:
    mov     rdi, [tty + LR_FD]
    jmp     write_all
.ended:
    call    out_flush
    call    finish_queue
    finish  1
.no_tty:
    mov     rdi, s_tty
    call    warn_errno
    finish  1

too_long:
    die     1, "a new name is too long"

; substitute: do the -s rbx to the r13 bytes at r12 -> sub_mem up to [sub_at]; CF
; set when it finds nothing
substitute:
    push    r14
    push    r15
    mov     qword [sub_at], sub_mem
    xor     r14d, r14d                  ;how far it is done
    mov     r15, -1                     ;end of the last match
.next:
    mov     rdi, [rbx + S_PROG]
    mov     rsi, r12
    mov     rdx, r13
    mov     rcx, r14
    call    rx_search
    jc      .rest
    lea     rsi, [r12 + r14]
    mov     rdx, [rx_caps]
    sub     rdx, r14
    call    .add
    mov     rax, [rx_caps]
    cmp     rax, [rx_caps + 8]
    jne     .replace
    cmp     rax, r15                    ;nothing, right after a match
    je      .step
.replace:
    push    qword [rx_caps + 8]
    call    .new
    pop     r15
.step:
    mov     r14, [rx_caps + 8]
    cmp     r14, [rx_caps]
    jne     .again
    cmp     r14, r13
    jae     .rest
    test    qword [rbx + S_FLAGS], 1
    jz      .rest
    lea     rsi, [r12 + r14]
    mov     edx, 1
    call    .add
    inc     r14
.again:
    test    qword [rbx + S_FLAGS], 1
    jz      .rest
    cmp     r14, r13
    jbe     .next
.rest:
    cmp     r15, -1
    je      .nothing
    lea     rsi, [r12 + r14]
    mov     rdx, r13
    sub     rdx, r14
    call    .add
    mov     rdi, [sub_at]
    mov     byte [rdi], 0
    test    qword [rbx + S_FLAGS], 2
    jz      .done
    mov     rsi, r12
    call    err_str
    mov     rsi, s_changed
    call    err_str
    mov     rsi, sub_mem
    call    err_str
    mov     rsi, util_nl
    call    err_str
.done:
    clc
    jmp     .out
.nothing:
    stc
.out:
    pop     r15
    pop     r14
    ret
.add:                                   ;rdx bytes at rsi
    mov     rdi, [sub_at]
    lea     rax, [rdi + rdx]
    cmp     rax, sub_mem + NAME_CAP / 2
    ja      too_long
    mov     rcx, rdx
    rep     movsb
    mov     [sub_at], rdi
    ret
.new:                                   ;the replacement
    push    r14
    mov     r14, [rbx + S_NEW]
.byte:
    mov     al, [r14]
    inc     r14
    test    al, al
    jz      .replaced
    xor     ecx, ecx
    cmp     al, '&'
    je      .group
    cmp     al, 92
    jne     .literal
    mov     al, [r14]
    test    al, al
    jz      .replaced
    inc     r14
    movzx   ecx, al
    sub     ecx, '0'
    cmp     ecx, 9
    jbe     .group
.literal:
    mov     [one], al
    mov     rsi, one
    mov     edx, 1
    call    .add
    jmp     .byte
.group:
    shl     ecx, 4
    mov     rsi, [rx_caps + rcx]
    mov     rdx, [rx_caps + rcx + 8]
    test    rsi, rsi
    js      .byte
    sub     rdx, rsi
    add     rsi, r12
    call    .add
    jmp     .byte
.replaced:
    pop     r14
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
    test    edx, edx
    jnz     .below
    mov     rax, [rbx + ST_DEV]
    mov     [top_dev], rax
.below:
    call    clear_header
    mov     qword [ext_len], 0
    call    new_name
    jc      .out                        ;it is not wanted
    cmp     byte [opt_v], 0
    je      .quiet
    mov     rsi, out_name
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
    mov     byte [link_new], 0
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
    cmp     byte [format], FORMAT_CPIO  ;that only has the numbers
    jae     .named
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
    cmp     byte [linkdata], 0
    jne     .with_data
    xor     r13d, r13d
.with_data:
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
    cmp     byte [format], FORMAT_CPIO
    jae     .target
    cmp     rax, 100
    jbe     .fits
    cmp     byte [format], FORMAT_USTAR
    je      .badname
.fits:
    mov     rsi, in_mem
    call    put_link
    jmp     .named
.target:                                ;is the data for cpio
    mov     r13, rax
    jmp     .named
.device:
    mov     [header + H_TYPE], cl
    cmp     byte [format], FORMAT_CPIO
    jae     .named
    mov     rax, [rbx + 40]             ;st_rdev
    call    split_device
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
    cmp     byte [format], FORMAT_CPIO
    jb      .tar
    call    out_cpio
    jc      .badnumber
    movzx   eax, byte [header + H_TYPE]
    cmp     al, '0'
    je      .data
    cmp     al, '2'
    jne     .out
    mov     rsi, in_mem
    mov     rdx, r13
    call    out_buf
    call    out_pad
    jmp     .out
.tar:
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
    mov     r8, k_uname
    call    .account
    mov     edi, [rbx + 32]
    call    gid_name
    mov     rdi, header + H_GNAME
    mov     r8, k_gname
    call    .account
    cmp     byte [format], FORMAT_USTAR
    je      .extended
    cmp     byte [no_rename], 0
    jne     .extended
    mov     rdi, each_o
    call    add_records
    test    r13, r13
    jz      .extended
    cmp     byte [header + H_TYPE], '1' ;only with such a header do links have
    jne     .extended                   ;data
    cmp     qword [ext_len], 0
    jne     .extended
    mov     rsi, k_link
    mov     rdx, header + H_LINK
    xor     ecx, ecx
.link_length:
    cmp     byte [rdx + rcx], 0
    je      .link_record
    inc     ecx
    cmp     ecx, 100
    jb      .link_length
.link_record:
    call    ext_add
.extended:
    mov     byte [ext_type], 'x'
    call    out_extended
    call    out_summed
    test    r12, r12
    js      .out
    cmp     byte [header + H_TYPE], '1'
    je      .data
    cmp     qword [rbx + ST_NLINK], 1
    jbe     .data
    mov     rsi, out_name               ;further links refer to this one
    mov     rdx, [new_len]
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

.account:                               ;31 bytes of rsi, rdx to rdi, or all
    jc      .unknown                    ;for the key r8
    mov     rcx, rdx
    cmp     rcx, 31
    ja      .long_account
    rep     movsb
.unknown:
    ret
.long_account:
    cmp     byte [format], FORMAT_USTAR
    je      .unknown
    cmp     rcx, 255
    ja      .unknown
    mov     rdx, rsi
    mov     rsi, r8
    jmp     ext_add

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
    cmp     byte [opt_t], 0
    je      .close
    mov     rsi, rbx
    call    reset_atime
.close:
    mov     eax, SYS_CLOSE
    mov     rdi, r12
    syscall
.closed:
    mov     rax, [rbx + ST_DEV]
    cmp     byte [opt_X], 0
    pop     r13
    pop     r12
    pop     rbx
    je      .enter
    cmp     rax, [top_dev]
    jne     .stay
.enter:
    clc
    ret
.stay:
    stc
    ret

; reset_atime: with -t, the time of access of walk_path from its struct stat rsi
reset_atime:
    cmp     byte [opt_t], 0
    je      .out
    mov     rax, [rsi + ST_ATIME]
    mov     [time_mem], rax
    mov     rax, [rsi + ST_ATIME + 8]
    mov     [time_mem + 8], rax
    mov     qword [time_mem + 24], TIME_OMIT
    mov     eax, SYS_UTIMENSAT
    mov     rdi, AT_CWD
    mov     rsi, walk_path
    mov     rdx, time_mem
    xor     r10d, r10d
    syscall
.out:
    ret

; new_name: [out_name] = walk_path as -s and -i change it; CF set when the file
; is not wanted, for that or, with -u, as the archive has it already
new_name:
    mov     rsi, walk_path
    mov     rdx, [walk_len]
    cmp     byte [no_rename], 0
    jne     .renamed
    call    rename
    test    rdx, rdx
    jz      .no
.renamed:
    mov     [new_len], rdx
    mov     rcx, rdx
    mov     rdi, out_name
    rep     movsb
    mov     byte [rdi], 0
    cmp     byte [opt_u], 0
    je      .yes
    cmp     byte [opt_a], 0
    je      .yes
    mov     rsi, out_name
    mov     al, 'U'
    call    find_name
    test    rax, rax
    jz      .yes
    mov     rcx, [rax + N_VALUE]
    mov     rax, [rcx]
    cmp     [rbx + ST_MTIME], rax
    jg      .yes
    jl      .no
    mov     rax, [rcx + 8]
    cmp     [rbx + ST_MTIME + 8], rax
    jbe     .no
.yes:
    clc
    ret
.no:
    stc
    ret

; find_name: rax = the entry for the rdx bytes at rsi in the names of kind al, or 0;
; with slashes at the end left out. Leaves the key in rsi, rdx for table_add.
find_name:
    mov     [key_mem], al
.slash:
    test    rdx, rdx
    jz      .stripped
    cmp     byte [rsi + rdx - 1], '/'
    jne     .stripped
    dec     rdx
    jmp     .slash
.stripped:
    xor     eax, eax
    cmp     rdx, NAME_CAP
    ja      .out
    mov     rdi, key_mem + 1
    mov     rcx, rdx
    rep     movsb
    mov     rsi, key_mem
    inc     rdx
    jmp     table_find
.out:
    ret

; complain: "pax: walk_path" and then rsi
complain:
    push    rsi
    mov     rsi, s_prog
    call    err_str
    mov     rsi, walk_path
    call    err_str
    pop     rsi
    call    err_str
    mov     byte [status], 1
    ret

; put_name: out_name to the header, a directory with a slash, or to the extended
; one. CF set when it does not fit.
put_name:
    mov     rdx, [new_len]
    mov     rsi, out_name
    cmp     byte [header + H_TYPE], '5'
    jne     .measure
    cmp     byte [rsi + rdx - 1], '/'
    je      .measure
    mov     byte [rsi + rdx], '/'
    inc     rdx
    mov     [new_len], rdx
    mov     byte [rsi + rdx], 0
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
    clc
    ret
.no:
    cmp     byte [format], FORMAT_USTAR
    je      .bad
    push    rsi
    mov     rcx, rdx
    mov     rdx, rsi
    mov     rsi, k_path
    call    ext_add
    pop     rsi
    mov     edx, 99                     ;for programs that ignore that
    mov     ecx, 99
    jmp     .short
.bad:
    stc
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
    call    pad_mask
    mov     rcx, r13
    neg     rcx
    and     rcx, rax
    add     r14, rcx
    add     rcx, r13
    add     [written], rcx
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

; pad_mask: rax = 1 less than what the size of data in the archive is a multiple of
pad_mask:
    mov     eax, BLOCK - 1
    cmp     byte [format], FORMAT_CPIO
    jb      .out
    mov     eax, 0
    je      .out
    mov     eax, 3
.out:
    ret

; out_pad: zeros after data of r13 bytes, which are counted here
out_pad:
    push    rbx
    call    pad_mask
    mov     rbx, r13
    neg     rbx
    and     rbx, rax
    lea     rax, [rbx + r13]
    add     [written], rax
.zero:
    dec     rbx
    js      .out
    xor     eax, eax
    call    out_byte
    jmp     .zero
.out:
    pop     rbx
    ret

; split_device: the st_rdev rax -> edx = major, ecx = minor number
split_device:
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
    ret

; add_records: those of the list rdi, for the extended header
add_records:
    push    rbx
    mov     rbx, [rdi]
.next:
    test    rbx, rbx
    jz      .out
    mov     rsi, [rbx + L_VALUE]
    call    length
    mov     rcx, rdx
    mov     rdx, rsi
    mov     rsi, [rbx + L_KEY]
    call    ext_add
    mov     rbx, [rbx + L_NEXT]
    jmp     .next
.out:
    pop     rbx
    ret

; out_global: the global header with what -o has for it
out_global:
    cmp     byte [format], FORMAT_PAX
    jne     .out
    mov     qword [ext_len], 0
    mov     rdi, global_o
    call    add_records
    mov     byte [ext_type], 'g'
    call    out_extended
.out:
    ret

; header_name: that of the extended header, as -o has it
header_name:
    push    rbx
    push    r12
    mov     r12, header + H_NAME
    mov     rbx, [ext_name]
    cmp     byte [ext_type], 'g'
    jne     .which
    mov     rbx, [glob_name]
    test    rbx, rbx
    jnz     .next
    mov     rbx, s_global
    jmp     .next
.which:
    test    rbx, rbx
    jnz     .next
    mov     rsi, s_extended
    mov     rdi, r12
    mov     ecx, s_extended_len
    rep     movsb
    jmp     .out
.next:
    mov     al, [rbx]
    inc     rbx
    test    al, al
    jz      .out
    cmp     al, '%'
    jne     .char
    mov     al, [rbx]
    inc     rbx
    test    al, al
    jz      .out
    cmp     al, 'd'
    je      .directory
    cmp     al, 'f'
    je      .base
    cmp     al, 'p'
    je      .process
    cmp     al, 'n'
    jne     .char
    mov     eax, 1
    jmp     .number
.char:
    mov     [one], al
    mov     rsi, one
    mov     edx, 1
.add:                                   ;as much as there is room for
    mov     rcx, header + H_NAME + 100
    sub     rcx, r12
    cmp     rdx, rcx
    cmova   rdx, rcx
    mov     rcx, rdx
    mov     rdi, r12
    rep     movsb
    mov     r12, rdi
    jmp     .next
.process:
    mov     eax, SYS_GETPID
    syscall
.number:
    mov     rdi, time_mem
    call    to_digits
    mov     rsi, time_mem
    mov     rdx, rdi
    sub     rdx, rsi
    jmp     .add
.base:
    call    .split
    jmp     .add
.directory:
    call    .split
    mov     rdx, rsi
    mov     rsi, out_name
    sub     rdx, rsi
    jz      .here
    cmp     rdx, 1
    je      .add
    dec     rdx                         ;without the slash
    jmp     .add
.here:
    mov     al, '.'
    jmp     .char
.split:                                 ;rsi, rdx = the last part of out_name
    mov     rdx, [new_len]
.slash:
    cmp     rdx, 1
    jbe     .stripped
    cmp     byte [out_name + rdx - 1], '/'
    jne     .stripped
    dec     rdx
    jmp     .slash
.stripped:
    mov     rcx, rdx
.look:
    test    rcx, rcx
    jz      .found
    cmp     byte [out_name + rcx - 1], '/'
    je      .found
    dec     rcx
    jmp     .look
.found:
    lea     rsi, [out_name + rcx]
    sub     rdx, rcx
    ret
.out:
    pop     r12
    pop     rbx
    ret

; out_end: the end of the archive, and zeros until its size is right
out_end:
    push    rbx
    cmp     byte [format], FORMAT_CPIO
    jae     .cpio
    call    clear_header                ;two empty blocks
    call    out_header
    call    out_header
    mov     ebx, 10240
    jmp     .fill
.cpio:
    mov     rsi, s_trailer
    mov     rdi, out_name
    mov     ecx, 11
    rep     movsb
    mov     qword [new_len], 10
    mov     rdi, cf
    mov     ecx, 13
    xor     eax, eax
    rep     stosq
    mov     qword [cf + 5 * 8], 1
    call    out_fields
    mov     ebx, 5120
.fill:
    cmp     byte [no_rename], 0
    jne     .out
    mov     rcx, [block_size]
    test    rcx, rcx
    cmovnz  rbx, rcx
    mov     rax, [written]
    xor     edx, edx
    div     rbx
    test    rdx, rdx
    jz      .out
    sub     rbx, rdx
.zero:
    xor     eax, eax
    call    out_byte
    dec     rbx
    jnz     .zero
.out:
    pop     rbx
    ret

; out_cpio: the header for the file rbx with r13 bytes; CF set when a number does
; not fit. [cf] has them in the order of the old format: device, inode, mode,
; uid, gid, links, special device, mtime, length of the name, size; and then
; the major and the minor number of the special device.
out_cpio:
    push    r12
    mov     eax, [rbx + ST_MODE]
    mov     [cf + 2 * 8], rax
    mov     eax, [rbx + 28]
    mov     [cf + 3 * 8], rax
    mov     eax, [rbx + 32]
    mov     [cf + 4 * 8], rax
    mov     rax, [rbx + ST_NLINK]
    mov     [cf + 5 * 8], rax
    mov     rax, [rbx + ST_MTIME]
    xor     ecx, ecx
    test    rax, rax
    cmovs   rax, rcx
    mov     [cf + 7 * 8], rax
    mov     [cf + 9 * 8], r13
    mov     [cf + 6 * 8], rcx
    mov     [cf + 10 * 8], rcx
    mov     [cf + 11 * 8], rcx
    movzx   eax, byte [header + H_TYPE]
    sub     al, '3'
    cmp     al, 1
    ja      .number
    mov     rax, [rbx + 40]
    call    split_device
    mov     [cf + 10 * 8], rdx
    mov     [cf + 11 * 8], rcx
    mov     rax, rdx
    shl     rax, 8
    or      rax, rcx
    cmp     rcx, 256
    jb      .special
    or      rax, 1 << 30                ;more than there is room for
.special:
    mov     [cf + 6 * 8], rax
.number:                                ;links have to have the same number
    mov     r12, [id_next]
    cmp     byte [header + H_TYPE], '0'
    jne     .new
    cmp     qword [rbx + ST_NLINK], 1
    jbe     .new
    mov     rax, [rbx + ST_DEV]
    mov     [link_key], rax
    mov     rax, [rbx + ST_INO]
    mov     [link_key + 8], rax
    call    find_link
    test    rax, rax
    jz      .first
    mov     r12, [rax + N_VALUE]
    jmp     .known
.first:
    mov     rdi, r12
    call    table_add
.new:
    inc     qword [id_next]
.known:
    mov     rax, r12
    shr     rax, 18
    mov     [cf], rax
    and     r12d, (1 << 18) - 1
    mov     [cf + 8], r12
    pop     r12
; out_fields: write [cf] and out_name
out_fields:
    push    rbx
    push    r12
    push    r13
    mov     rax, [new_len]
    inc     rax
    mov     [cf + 8 * 8], rax
    mov     r12, cf_raw
    xor     ebx, ebx
    cmp     byte [format], FORMAT_NEW
    je      .hex
    mov     rsi, s_cpio_old
    call    .magic
.old:
    movzx   ecx, byte [f_old + rbx]
    test    ecx, ecx
    jz      .put
    mov     rax, [cf + rbx*8]
    mov     rdi, r12
    add     r12, rcx
    inc     ebx
    call    put_octal
    jnc     .old
.bad:
    stc
    jmp     .out
.hex:
    mov     rsi, s_cpio_new
    call    .magic
.each:
    mov     al, [.order + rbx]
    movzx   eax, al
    mov     rax, [cf + rax*8]
    test    ebx, ebx
    jnz     .digits
    mov     rcx, [cf]                   ;the whole number
    shl     rcx, 18
    or      rax, rcx
.digits:
    mov     rcx, rax
    shr     rcx, 32
    jnz     .bad
    mov     ecx, 8
.digit:
    rol     eax, 4
    mov     edx, eax
    and     edx, 15
    mov     dl, [hex_digits + rdx]
    mov     [r12], dl
    inc     r12
    dec     ecx
    jnz     .digit
    inc     ebx
    cmp     ebx, 13
    jb      .each
.put:
    mov     rsi, cf_raw
    mov     rdx, r12
    sub     rdx, rsi
    mov     r12, rdx
    call    out_buf
    mov     rsi, out_name
    mov     rdx, [new_len]
    inc     rdx
    lea     r13, [r12 + rdx]
    call    out_buf
    call    out_pad
    clc
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret
.magic:
    mov     rdi, r12
    mov     ecx, 6
    rep     movsb
    mov     r12, rdi
    ret
section .rodata
.order:                                 ;of the numbers in the new format; 12 is 0
    db      1, 2, 3, 4, 5, 7, 9, 12, 12, 10, 11, 8, 12
section .text

; find_link: rax = the entry for the file with the numbers [link_key], or 0
find_link:
    mov     byte [key_mem], 'H'
    mov     rax, [link_key]
    mov     [key_mem + 1], rax
    mov     rax, [link_key + 8]
    mov     [key_mem + 9], rax
    mov     rsi, key_mem
    mov     edx, 17
    jmp     table_find

clear_header:
    mov     rdi, header
    xor     eax, eax
    mov     ecx, BLOCK
    rep     stosb
    ret

out_header:
    mov     rsi, header
    mov     edx, BLOCK
    add     [written], rdx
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
    call    to_digits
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

; to_digits: the number rax to rdi, which goes past it
to_digits:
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
    call    to_digits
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
    mov     rdi, rsi
    call    deleted
    jc      .out
    mov     rsi, rbx
    call    length
    mov     rax, [ext_len]
    add     rax, rdx
    add     rax, r13
    cmp     rax, 2 * WALK_PATH_CAP + IN_CAP
    ja      .full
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
    call    to_digits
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
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret
.full:
    die     1, "the records of -o are too long"

; out_extended: the extended header, when there are records for it
out_extended:
    cmp     qword [ext_len], 0
    je      .out
    mov     rsi, header
    mov     rdi, saved_header
    mov     ecx, BLOCK
    rep     movsb
    call    clear_header
    call    header_name
    mov     al, [ext_type]
    mov     [header + H_TYPE], al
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
    add     [written], rdx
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
    mov     [x_uname], rax
    mov     [x_gname], rax
    mov     [x_spname], rax
    mov     [x_mapped], rax
    mov     [sp_n], rax
    mov     [sp_left], rax
    mov     [link_body], al
    mov     [link_new], al
    mov     [meta_len], rax
    mov     rax, [in_total]
    mov     [header_at], rax
    cmp     byte [scanning], 0
    jne     .next
    mov     rdi, globals
    call    apply_records
    mov     rdi, global_o
    call    apply_records
.next:
    call    read_header
    jc      .end                        ;nothing at all is fine as well
    cmp     byte [kind], FORMAT_CPIO
    jae     .cpio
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
    je      .extended
    jmp     .member
.cpio:
    call    cpio_member
    jc      .end
.member:
    cmp     byte [scanning], 0
    jne     .scan
    mov     rdi, each_o
    call    apply_records
.scan:
    call    describe
    mov     rax, [m_stored]
    call    set_left
    cmp     byte [scanning], 0
    jne     .remember
    call    selected
    jc      .skip
    cmp     byte [link_new], 0          ;others may be links to this one
    je      .rename
    mov     rsi, [m_name]
    mov     rdx, [m_name + 8]
    call    keep_string
    push    rax
    call    find_link
    pop     rdi
    test    rax, rax
    jnz     .rename
    call    table_add
.rename:
    call    rename_member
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
.remember:                              ;when it was changed, for -a with -u
    cmp     byte [opt_u], 0
    je      .skip
    mov     edi, 16
    call    keep
    mov     rcx, [m_mtime]
    mov     [rax], rcx
    mov     rcx, [m_mtime + 8]
    test    dword [x_have], X_MTIME
    jnz     .exact_time
    mov     ecx, 999999999              ;it only has the second
.exact_time:
    mov     [rax + 8], rcx
    mov     rbx, rax
    mov     rsi, [m_name]
    mov     rdx, [m_name + 8]
    mov     al, 'U'
    call    find_name
    test    rax, rax
    jz      .new_time
    mov     [rax + N_VALUE], rbx
    jmp     .skip
.new_time:
    cmp     rdx, NAME_CAP
    ja      .skip
    mov     rdi, rbx
    call    table_add
    jmp     .skip
.end:
    cmp     byte [scanning], 0
    je      .all_read
    ret
.all_read:
    call    finish_queue
    mov     eax, SYS_LSEEK              ;let the writer of a pipe finish
    mov     rdi, [in_fd]
    xor     esi, esi
    mov     edx, 1
    syscall
    test    rax, rax
    jns     .drained
.drain:
    xor     eax, eax
    mov     rdi, [in_fd]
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
    die     1, "this is not an archive of tar or cpio, or it is damaged"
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
    mov     byte [link_body], 1
    mov     al, [header + H_TYPE]
    mov     [ext_type], al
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
    push    rsi
    call    record
    pop     rsi
    cmp     byte [ext_type], 'g'
    jne     .recorded
    cmp     byte [scanning], 0
    jne     .recorded
    mov     rdx, rbp                    ;it is for all that follow as well
    sub     rdx, rsi
    dec     rdx
    call    keep_string
    push    rax
    mov     edi, L_SIZE
    push    rbx
    mov     rbx, globals
    call    add_node
    pop     rbx
    pop     qword [rax + L_TEXT]
    mov     rsi, [rax + L_TEXT]
    call    length
    mov     [rax + L_LEN], rdx
.recorded:
    mov     rbx, rbp
    jmp     .record

; apply_records: those of the list rdi, as if they were in front of a member
apply_records:
    push    rbx
    push    rbp
    mov     rbx, [rdi]
.next:
    test    rbx, rbx
    jz      .out
    mov     rsi, [rbx + L_TEXT]
    mov     rbp, [rbx + L_LEN]
    lea     rbp, [rsi + rbp + 1]
    call    record
    mov     rbx, [rbx + L_NEXT]
    jmp     .next
.out:
    pop     rbp
    pop     rbx
    ret

; sp_add: one more number, rax, for the map of a sparse file
sp_add:
    mov     rcx, [sp_n]
    cmp     rcx, [sp_cap]
    jb      .store
    push    rax
    lea     rdi, [rcx*2 + 1024]
    cmp     rdi, 1 << 26                ;no file has that many parts
    ja      read_archive.bad
    mov     [sp_cap], rdi
    shl     rdi, 3
    call    xalloc
    mov     rdi, rax
    mov     rsi, [sp_vals]
    mov     rcx, [sp_n]
    mov     [sp_vals], rax
    rep     movsq
    pop     rax
    mov     rcx, [sp_n]
.store:
    test    rax, rax
    js      read_archive.bad
    mov     rdi, [sp_vals]
    mov     [rdi + rcx*8], rax
    inc     qword [sp_n]
    ret

; record: rsi = "KEY=VALUE", which ends at rbp - 1
record:
    cmp     qword [deletes], 0
    je      .wanted
    push    rsi
    mov     rdi, key_mem                ;is it to be ignored?
    mov     ecx, NAME_CAP
.key_byte:
    lodsb
    cmp     al, '='
    je      .has_key
    test    al, al
    jz      .has_key
    stosb
    dec     ecx
    jnz     .key_byte
.has_key:
    mov     byte [rdi], 0
    mov     rdi, key_mem
    call    deleted
    pop     rsi
    jnc     .wanted
    ret
.wanted:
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
    mov     rdi, k_uname
    mov     rax, x_uname
    call    .key
    je      .string
    mov     rdi, k_gname
    mov     rax, x_gname
    call    .key
    je      .string
    mov     rdi, k_sp_name
    mov     rax, x_spname
    call    .key
    je      .string
    mov     ecx, X_SPARSE
    mov     rax, x_real
    mov     rdi, k_sp_size
    call    .key
    je      .number
    mov     rdi, k_sp_real
    call    .key
    je      .number
    mov     rax, x_mapped
    mov     rdi, k_sp_major
    call    .key
    je      .number
    mov     rdi, k_sp_offset
    call    .key
    je      .region
    mov     rdi, k_sp_bytes
    call    .key
    je      .region
    mov     rdi, k_sp_map
    call    .key
    je      .region
.out:
    ret
.region:                                ;one number, or more with commas
    or      dword [x_have], X_SPARSE
.region_number:
    xor     eax, eax
    cmp     byte [rdx], 0
    je      .out
.region_digit:
    movzx   ecx, byte [rdx]
    inc     rdx
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .region_end
    imul    rax, rax, 10
    jo      read_archive.bad
    add     rax, rcx
    jo      read_archive.bad
    jmp     .region_digit
.region_end:
    push    rcx
    push    rdx
    call    sp_add
    pop     rdx
    pop     rcx
    cmp     ecx, ',' - '0'
    je      .region_number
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
    call    in_mask
    mov     rcx, r12
    neg     rcx
    and     rcx, rax
    add     r12, rcx
.padded:                                ;r13 bytes, r12 with what fills them up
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
    mov     rdx, rax
    call    in_mask
    add     rdx, rax
    js      read_archive.bad
    not     rax
    and     rdx, rax
    mov     [data_left], rdx
    ret

; in_mask: rax = 1 less than what the size of data is a multiple of
in_mask:
    movzx   ecx, byte [kind]
    mov     eax, BLOCK - 1
    cmp     ecx, FORMAT_CPIO
    jb      .out
    mov     eax, 0
    je      .out
    mov     eax, 3
    cmp     ecx, FORMAT_NEW
    je      .out
    mov     eax, 1
.out:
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

; read_header: the next one, or of cpio the first 6 bytes; CF set at the end
read_header:
    mov     rsi, header
    mov     edx, 6
    call    read_full
    jnc     .kind
    test    rax, rax
    jnz     read_archive.short
    stc
    ret
.kind:
    cmp     byte [kind], FORMAT_ANY
    jne     .known
    mov     al, FORMAT_BINARY
    cmp     word [header], 0o070707
    je      .set
    mov     al, FORMAT_USTAR
    cmp     dword [header], '0707'
    jne     .set
    mov     al, FORMAT_CPIO
    cmp     word [header + 4], '07'
    je      .set
    mov     al, FORMAT_NEW
    cmp     word [header + 4], '01'
    je      .set
    cmp     word [header + 4], '02'     ;with a checksum, that is not checked
    je      .set
    mov     al, FORMAT_USTAR
.set:
    mov     [kind], al
.known:
    cmp     byte [kind], FORMAT_CPIO
    jae     .out
    mov     rsi, header + 6
    mov     edx, BLOCK - 6
    call    read_full
    jc      read_archive.short
.out:
    clc
    ret

; cpio_member: read the rest of a cpio header and the name, and put it in the header
; for describe; CF set when it is the end. r12 = size of the data
cpio_member:
    cmp     byte [kind], FORMAT_NEW
    je      .new
    ja      .binary
    cmp     dword [header], '0707'
    jne     read_archive.bad
    cmp     word [header + 4], '07'
    jne     read_archive.bad
    mov     edx, 70
    call    .raw
    mov     r13, cf_raw
    xor     ebx, ebx
.old:
    movzx   ecx, byte [f_old + rbx]
    test    ecx, ecx
    jz      .old_done
    mov     rsi, r13
    add     r13, rcx
    call    get_octal
    mov     [cf + rbx*8], rax
    inc     ebx
    jmp     .old
.old_done:
    mov     rax, [cf]
    shl     rax, 18
    or      rax, [cf + 8]
    call    .number
    mov     rdi, [cf + 6 * 8]
    jmp     .small_device
.binary:
    cmp     word [header], 0o070707
    jne     read_archive.bad
    mov     edx, 20
    call    .raw
    movzx   eax, word [header + 2]
    mov     [cf], rax
    movzx   eax, word [header + 4]
    mov     [cf + 8], rax
    xor     ebx, ebx
.short:
    movzx   eax, word [cf_raw + rbx*2]  ;mode, uid, gid, links, device
    mov     [cf + rbx*8 + 16], rax
    inc     ebx
    cmp     ebx, 5
    jb      .short
    mov     eax, [cf_raw + 10]
    rol     eax, 16
    mov     [cf + 7 * 8], rax
    movzx   eax, word [cf_raw + 14]
    mov     [cf + 8 * 8], rax
    mov     eax, [cf_raw + 16]
    rol     eax, 16
    mov     [cf + 9 * 8], rax
    mov     rdi, [cf + 6 * 8]
.small_device:
    mov     rax, rdi
    shr     rax, 8
    mov     [cf + 10 * 8], rax
    movzx   eax, dil
    mov     [cf + 11 * 8], rax
    mov     r12, [cf + 8 * 8]           ;the length of the name
    mov     r13, r12
    call    in_mask
    and     rax, r12                    ;to an even number, or not at all
    add     r12, rax
    jmp     .name
.new:
    cmp     dword [header], '0707'
    jne     read_archive.bad
    cmp     byte [header + 4], '0'
    jne     read_archive.bad
    mov     edx, 104
    call    .raw
    mov     rsi, cf_raw
    xor     ebx, ebx
.each:
    xor     eax, eax
    mov     ecx, 8
.hex:
    movzx   edx, byte [rsi]
    inc     rsi
    sub     edx, '0'
    cmp     edx, 9
    jbe     .hexed
    or      edx, 32
    sub     edx, 'a' - '0'
    cmp     edx, 5
    ja      read_archive.bad
    add     edx, 10
.hexed:
    shl     eax, 4
    or      eax, edx
    dec     ecx
    jnz     .hex
    movzx   edx, byte [.order + rbx]
    mov     [cf + rdx*8], rax
    inc     ebx
    cmp     ebx, 13
    jb      .each
    mov     rax, [cf + 8]
    call    .number
    mov     rax, [cf + 12 * 8]          ;the device it was on
    shl     rax, 32
    or      rax, [cf + 13 * 8]
    mov     [cf], rax
    mov     r13, [cf + 8 * 8]
    lea     rcx, [r13 + 110]
    neg     rcx
    and     ecx, 3
    lea     r12, [r13 + rcx]

.name:
    test    r13, r13
    jz      read_archive.bad
    cmp     r13, 1 << 24
    ja      read_archive.bad
    call    load.padded
    mov     rsi, rax
    call    length
    mov     [x_path], rsi
    mov     [x_path + 8], rdx
    mov     rdi, rsi
    mov     rsi, s_trailer
    call    streq
    je      .end
    call    clear_header
    mov     eax, [cf + 2 * 8]
    and     eax, 0o7777
    mov     rdi, header + H_MODE
    mov     ecx, 7
    call    put_octal
    mov     rax, [cf + 10 * 8]
    mov     rdi, header + H_MAJOR
    mov     ecx, 7
    call    put_octal
    mov     rax, [cf + 11 * 8]
    mov     rdi, header + H_MINOR
    mov     ecx, 7
    call    put_octal
    mov     rax, [cf + 3 * 8]
    mov     [x_uid], rax
    mov     rax, [cf + 4 * 8]
    mov     [x_gid], rax
    mov     rax, [cf + 7 * 8]
    mov     [x_mtime], rax
    mov     qword [x_mtime + 8], 0
    mov     rax, [cf + 9 * 8]
    mov     [x_size], rax
    or      dword [x_have], X_SIZE | X_UID | X_GID | X_MTIME
    mov     eax, [cf + 2 * 8]
    shr     eax, 12
    and     eax, 15
    mov     al, [.types + rax]
    mov     [header + H_TYPE], al
    cmp     al, '2'
    je      .symlink
    cmp     al, '0'
    jne     .out
    cmp     qword [cf + 5 * 8], 1
    jbe     .out
    mov     rax, [cf]                   ;is it a link to one that was here?
    mov     [link_key], rax
    mov     rax, [cf + 8]
    mov     [link_key + 8], rax
    call    find_link
    test    rax, rax
    jz      .first
    mov     byte [header + H_TYPE], '1'
    mov     byte [link_body], 1
    mov     rsi, [rax + N_VALUE]
    call    length
    mov     [x_link], rsi
    mov     [x_link + 8], rdx
    jmp     .out
.first:
    mov     byte [link_new], 1
    jmp     .out
.symlink:
    mov     r12, [x_size]
    mov     qword [x_size], 0
    call    load
    mov     rsi, rax
    call    length
    mov     [x_link], rsi
    mov     [x_link + 8], rdx
.out:
    mov     r12, [x_size]
    clc
    ret
.end:
    stc
    ret
.raw:
    mov     rsi, cf_raw
    call    read_full
    jc      read_archive.short
    ret
.number:                                ;new files get higher ones
    cmp     rax, [id_next]
    jb      .lower
    inc     rax
    mov     [id_next], rax
.lower:
    ret
section .rodata
.order:                                 ;where the numbers go in [cf]
    db      1, 2, 3, 4, 5, 7, 9, 12, 13, 10, 11, 8, 14
.types:
    db      "0630504000200000"
section .text

; describe: fill in the member from its header, whose size is r12, and those
; that were in front of it
describe:
    mov     al, [header + H_TYPE]
    test    al, al
    jz      .file
    cmp     al, 'S'
    jne     .not_sparse
    call    old_sparse
    jmp     .file
.not_sparse:
    cmp     al, '7'
    jne     .typed
.file:
    mov     al, '0'
.typed:
    mov     [m_type], al
    mov     rsi, [x_spname]
    mov     rdx, [x_spname + 8]
    test    rsi, rsi
    jnz     .named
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
    test    ecx, ecx
    jnz     .no_data
    cmp     byte [link_body], 0
    jne     .sized
.no_data:
    xor     eax, eax
.sized:
    mov     [m_size], rax
    mov     [m_stored], rax
    test    dword [x_have], X_SPARSE
    jz      .whole
    mov     rax, [x_real]
    test    rax, rax
    js      read_archive.bad
    mov     [m_size], rax
.whole:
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
    call    user_field
    jz      .group
    mov     rdi, account_mem
    call    name_uid
    jc      .group
    mov     [meta + M_UID], eax
.group:
    call    group_field
    jz      .out
    mov     rdi, account_mem
    call    name_gid
    jc      .out
    mov     [meta + M_GID], eax
.out:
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

; user_field, group_field: account_mem = the name of the owner or the group, up to
; rdi; ZF set when there is none
user_field:
    mov     rsi, [x_uname]
    mov     rdx, header + H_UNAME
    jmp     account_field
group_field:
    mov     rsi, [x_gname]
    mov     rdx, header + H_GNAME
account_field:
    mov     ecx, 255
    test    rsi, rsi
    jnz     .copy
    mov     rsi, rdx
    mov     ecx, 32
.copy:
    mov     rdi, account_mem
    call    describe.field
    cmp     byte [account_mem], 0
    ret

; old_sparse: the map in the header of a sparse file, and in the blocks after it
old_sparse:
    push    rbx
    push    r13
    or      dword [x_have], X_SPARSE
    mov     rsi, header + 483
    mov     ecx, 12
    call    get_octal
    mov     [x_real], rax
    mov     rbx, header + 386
    mov     r13d, 4
    call    .entries
    cmp     byte [header + 482], 0
    je      .out
.block:
    mov     rsi, sp_block
    mov     edx, BLOCK
    call    read_full
    jc      read_archive.short
    mov     rbx, sp_block
    mov     r13d, 21
    call    .entries
    cmp     byte [sp_block + 504], 0
    jne     .block
.out:
    pop     r13
    pop     rbx
    ret
.entries:
    cmp     byte [rbx + 12], 0
    je      .ended
    mov     rsi, rbx
    mov     ecx, 12
    call    get_octal
    call    sp_add
    lea     rsi, [rbx + 12]
    mov     ecx, 12
    call    get_octal
    call    sp_add
    add     rbx, 24
    dec     r13d
    jnz     .entries
.ended:
    ret

; rename_member: do -s and -i to the member, and use the new name of the file that a
; link is to; CF set when it is to be left out
rename_member:
    push    rbx
    mov     rsi, [m_name]
    mov     [m_source], rsi
    mov     rax, [subs]
    or      al, [opt_i]
    test    rax, rax
    jz      .yes
    mov     rdx, [m_name + 8]
    call    rename
    test    rdx, rdx
    jz      .no
    cmp     rsi, [m_name]
    je      .link
    push    qword [m_name + 8]
    mov     [m_name], rsi
    mov     [m_name + 8], rdx
    call    keep_string
    mov     rbx, rax
    mov     rsi, [m_source]             ;for links to this one
    pop     rdx
    mov     al, 'R'
    call    find_name
    test    rax, rax
    jz      .new
    mov     [rax + N_VALUE], rbx
    jmp     .link
.new:
    cmp     rdx, NAME_CAP
    ja      .link
    mov     rdi, rbx
    call    table_add
.link:
    cmp     byte [m_type], '1'
    jne     .yes
    mov     rsi, [m_link]
    mov     rdx, [m_link + 8]
    mov     al, 'R'
    call    find_name
    test    rax, rax
    jz      .yes
    mov     rsi, [rax + N_VALUE]
    call    length
    mov     [m_link], rsi
    mov     [m_link + 8], rdx
.yes:
    pop     rbx
    clc
    ret
.no:
    pop     rbx
    stc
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
    cmp     qword [listopt], 0
    jne     list_format
    push    rbx
    push    r12
    push    r13
    call    mode_text
    call    out_buf
    mov     eax, 1                      ;links are not counted
    mov     r8d, 3
    mov     r9b, ' '
    call    out_uint_pad
    call    user_field
    mov     r12d, [meta + M_UID]
    call    .account
    call    group_field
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

.account:                               ;a blank and account_mem, or r12d
    call    account_text
    mov     r13, rdx
    mov     al, ' '
    call    out_byte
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

; account_text: rsi, rdx = account_mem, up to rdi, or the number r12d for none
account_text:
    cmp     byte [account_mem], 0
    jne     .name
    mov     eax, r12d
    mov     rdi, account_mem
    call    to_digits
    mov     byte [rdi], 0
.name:
    mov     rsi, account_mem
    mov     rdx, rdi
    sub     rdx, rsi
    ret

; mode_text: rsi, rdx = type and mode as ls has them
mode_text:
    push    rbx
    mov     qword [mode_at], mode_mem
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
    call    .put_byte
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
    call    .put_byte
    inc     ebx
    cmp     ebx, 9
    jb      .bit
    mov     rsi, mode_mem
    mov     edx, 10
    pop     rbx
    ret
.put_byte:
    mov     rdi, [mode_at]
    mov     [rdi], al
    inc     qword [mode_at]
    ret

; out_date: the time of the member as ls does it
out_date:
    mov     rdi, [m_mtime]
    call    local_time
    mov     rsi, s_recent
    mov     rax, [now]
    sub     rax, [m_mtime]
    cmp     rax, 15778476               ;half a year
    jbe     .text
    mov     rsi, s_ago
.text:
    call    date_text
    mov     rsi, date_out
    jmp     out_str

; list_format: the member as -o listopt= says. rbx = place in that, r12 = keyword in
; parentheses, or 0, r13 = its length
list_format:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    mov     rbx, [listopt]
.next:
    mov     al, [rbx]
    inc     rbx
    test    al, al
    jz      .end
    cmp     al, '%'
    je      .percent
    cmp     al, 92
    je      .escape
.char:
    call    out_byte
    jmp     .next
.escape:
    movzx   eax, byte [rbx]
    test    eax, eax
    jz      .backslash
    inc     rbx
    xor     ecx, ecx
.look:
    mov     dl, [.escapes + rcx]
    test    dl, dl
    jz      .octal
    cmp     dl, al
    je      .found
    add     ecx, 2
    jmp     .look
.found:
    mov     al, [.escapes + rcx + 1]
    jmp     .char
.octal:
    lea     edx, [rax - '0']
    cmp     edx, 7
    ja      .other
    mov     eax, edx
    mov     ecx, 2
.octal_digit:
    movzx   edx, byte [rbx]
    sub     edx, '0'
    cmp     edx, 7
    ja      .char
    lea     eax, [rdx + rax*8]
    inc     rbx
    dec     ecx
    jnz     .octal_digit
    jmp     .char
.other:
    push    rax
    mov     al, 92
    call    out_byte
    pop     rax
    jmp     .char
.backslash:
    mov     al, 92
    jmp     .char
.end:
    mov     al, 10
    call    out_byte
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

.percent:
    cmp     byte [rbx], '%'
    jne     .convert
    inc     rbx
    mov     al, '%'
    jmp     .char
.convert:
    call    clear_field
    mov     byte [stop], 0
    xor     r12d, r12d
    xor     r13d, r13d
.flags:
    mov     al, [rbx]
    mov     rcx, f_left
    cmp     al, '-'
    je      .flag
    mov     rcx, f_plus
    cmp     al, '+'
    je      .flag
    mov     rcx, f_space
    cmp     al, ' '
    je      .flag
    mov     rcx, f_alt
    cmp     al, '#'
    je      .flag
    mov     rcx, f_zero
    cmp     al, '0'
    jne     .width
.flag:
    mov     byte [rcx], 1
    inc     rbx
    jmp     .flags
.width:
    call    .number
    mov     [width], rax
    cmp     byte [rbx], '.'
    jne     .keyword
    inc     rbx
    call    .number
    mov     [prec], rax
.keyword:
    cmp     byte [rbx], '('
    jne     .conversion
    inc     rbx
    mov     r12, rbx
.inside:
    mov     al, [rbx]
    test    al, al
    jz      .bad
    inc     rbx
    cmp     al, ')'
    jne     .inside
    lea     r13, [rbx - 1]
    sub     r13, r12
.conversion:
    movzx   eax, byte [rbx]
    test    eax, eax
    jz      .bad
    inc     rbx
    mov     [conversion], al
    cmp     al, 'T'
    je      .time
    cmp     al, 'M'
    je      .mode
    cmp     al, 'D'
    je      .device
    cmp     al, 'F'
    je      .names
    cmp     al, 'L'
    je      .link
    test    r12, r12                    ;the others need a keyword
    jz      .bad
    cmp     al, 's'
    je      .string
    cmp     al, 'c'
    je      .string
    cmp     al, 'd'
    je      .signed
    cmp     al, 'i'
    je      .signed
    cmp     al, 'u'
    je      .unsigned
    cmp     al, 'o'
    je      .unsigned
    or      al, 32
    cmp     al, 'x'
    je      .unsigned
.bad:
    call    finish_queue
    die     1, "wrong format for listopt"
.number:
    xor     eax, eax
.digit:
    movzx   ecx, byte [rbx]
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .numbered
    lea     rax, [rax + rax*4]
    lea     rax, [rcx + rax*2]
    inc     rbx
    cmp     rax, 1 << 20
    jbe     .digit
    jmp     .bad
.numbered:
    ret

.string:
    mov     rsi, r12
    mov     rdx, r13
    call    keyword
.text:                                  ;rsi, rdx in the field
    mov     [text], rsi
    cmp     rdx, [prec]
    cmova   rdx, [prec]
    mov     [text_len], rdx
    call    text_field
    jmp     .next
.signed:
    mov     rsi, r12
    mov     rdx, r13
    call    keyword
    call    signed_field
    jmp     .next
.unsigned:
    mov     rsi, r12
    mov     rdx, r13
    call    keyword
    call    unsigned_field
    jmp     .next
.mode:
    call    mode_text
    jmp     .text
.time:                                  ;(KEYWORD=FORMAT)
    mov     qword [time_text], .default
    test    r12, r12
    jz      .mtime
    xor     ecx, ecx
.equal:
    cmp     rcx, r13
    jae     .no_format
    cmp     byte [r12 + rcx], '='
    je      .has_format
    inc     rcx
    jmp     .equal
.has_format:
    push    rcx
    lea     rsi, [r12 + rcx + 1]
    mov     rdx, r13
    sub     rdx, rcx
    dec     rdx
    call    keep_string
    mov     [time_text], rax
    pop     r13
.no_format:
    mov     rsi, r12
    mov     rdx, r13
    call    keyword
    jmp     .local
.mtime:
    mov     rax, [m_mtime]
.local:
    mov     [date_time], rax
    mov     rdi, rax
    call    local_time
    mov     rsi, [time_text]
    call    date_text
    mov     rsi, date_out
    call    length
    jmp     .text
.device:
    movzx   eax, byte [m_type]
    sub     eax, '3'
    cmp     eax, 1
    jbe     .numbers
    mov     byte [conversion], 'u'
    test    r12, r12
    jnz     .unsigned
    mov     rsi, .blank
    mov     edx, 1
    jmp     .text
.numbers:
    mov     rsi, k_devmajor
    mov     edx, 8
    call    keyword
    mov     rdi, time_mem
    call    to_digits
    mov     byte [rdi], ','
    inc     rdi
    push    rdi
    mov     rsi, k_devminor
    mov     edx, 8
    call    keyword
    pop     rdi
    call    to_digits
    mov     rsi, time_mem
    mov     rdx, rdi
    sub     rdx, rsi
    jmp     .text
.link:
    cmp     byte [m_type], '2'
    jne     .names
    mov     rsi, [m_name]
    mov     rdx, [m_name + 8]
    call    .collect
    mov     rsi, s_arrow
    mov     edx, 4
    call    .more
    mov     rsi, [m_link]
    mov     rdx, [m_link + 8]
    call    .more
    jmp     .collected
.names:                                 ;(KEYWORD,KEYWORD) with "/" between
    mov     rsi, [m_name]
    mov     rdx, [m_name + 8]
    test    r12, r12
    jz      .text
    mov     qword [sub_at], out_name
    add     r13, r12                    ;its end
.part:
    mov     rsi, r12
.comma:
    cmp     r12, r13
    jae     .cut
    cmp     byte [r12], ','
    je      .cut
    inc     r12
    jmp     .comma
.cut:
    mov     rdx, r12
    sub     rdx, rsi
    call    keyword
    test    rdx, rdx
    jz      .joined
    cmp     qword [sub_at], out_name
    je      .no_slash
    push    rsi
    push    rdx
    mov     rsi, .slash
    mov     edx, 1
    call    .more
    pop     rdx
    pop     rsi
.no_slash:
    call    .more
.joined:
    inc     r12
    cmp     r12, r13
    jb      .part
.collected:
    mov     rsi, out_name
    mov     rdx, [sub_at]
    sub     rdx, rsi
    jmp     .text
.collect:
    mov     qword [sub_at], out_name
.more:                                  ;as much as there is room for
    mov     rdi, [sub_at]
    mov     rcx, out_name + NAME_CAP
    sub     rcx, rdi
    cmp     rcx, rdx
    cmova   rcx, rdx
    rep     movsb
    mov     [sub_at], rdi
    ret
section .rodata
.escapes:
    db      "a", 7, "b", 8, "f", 12, "n", 10, "r", 13, "t", 9, "v", 11, 92, 92, 0
.default:
    db      "%b %e %H:%M %Y", 0
.blank:
    db      " "
.slash:
    db      "/"
section .text

; keyword: what the rdx bytes at rsi stand for -> rsi, rdx as text and rax as a
; number
keyword:
    push    rbx
    push    r12
    push    r13
    mov     r12, rsi
    mov     r13, rdx
    mov     rbx, .table
.entry:
    mov     rdi, [rbx]
    test    rdi, rdi
    jz      .unknown
    mov     rsi, rdi
    call    length
    cmp     rdx, r13
    jne     .other
    mov     rdi, r12
    mov     rcx, rdx
    repe    cmpsb
    je      .found
.other:
    add     rbx, 16
    jmp     .entry
.found:
    call    [rbx + 8]
    jmp     .out
.unknown:
    xor     eax, eax
    xor     edx, edx
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret
.path:
    mov     rsi, [m_name]
    mov     rdx, [m_name + 8]
    xor     eax, eax
    ret
.linkpath:
    mov     rsi, [m_link]
    mov     rdx, [m_link + 8]
    xor     eax, eax
    ret
.size:
    mov     rax, [m_size]
    jmp     .decimal
.uid:
    mov     eax, [meta + M_UID]
    jmp     .decimal
.gid:
    mov     eax, [meta + M_GID]
    jmp     .decimal
.uname:
    call    user_field
    mov     r12d, [meta + M_UID]
    call    account_text
    mov     rax, r12
    ret
.gname:
    call    group_field
    mov     r12d, [meta + M_GID]
    call    account_text
    mov     rax, r12
    ret
.mtime:
    mov     rax, [m_mtime]
    jmp     .decimal
.atime:
    mov     rax, [m_mtime]              ;only pax has it
    test    dword [x_have], X_ATIME
    cmovnz  rax, [x_atime]
    jmp     .decimal
.mode:
    mov     eax, [meta + M_MODE]
    jmp     .decimal
.typeflag:
    mov     rsi, m_type
    mov     edx, 1
    movzx   eax, byte [m_type]
    ret
.devmajor:
    mov     rsi, header + H_MAJOR
    jmp     .octal
.devminor:
    mov     rsi, header + H_MINOR
    jmp     .octal
.chksum:
    mov     rsi, header + H_SUM
.octal:
    mov     ecx, 8
    call    get_octal
.decimal:
    push    rax
    mov     rdi, key_mem
    test    rax, rax
    jns     .positive
    mov     byte [rdi], '-'
    inc     rdi
    neg     rax
.positive:
    call    to_digits
    pop     rax
    mov     rsi, key_mem
    mov     rdx, rdi
    sub     rdx, rsi
    ret
section .rodata
    align   8
.table:
    dq      k_path, .path, k_name, .path, k_link, .linkpath, k_linkname, .linkpath
    dq      k_size, .size, k_uid, .uid, k_gid, .gid, k_uname, .uname, k_gname, .gname
    dq      k_mtime, .mtime, k_atime, .atime, k_mode, .mode, k_typeflag, .typeflag
    dq      k_devmajor, .devmajor, k_devminor, .devminor, k_chksum, .chksum, 0
section .text

; for include/numformat.inc, of which only the parts for whole numbers and text are
; used here
put_out:
    jmp     out_byte
integer:
    xor     eax, eax
bad_number:
partly:
too_large:
    ret

; ---------------------------------------------------------------------------
; Extracting
; ---------------------------------------------------------------------------

; complain_of: "pax: rdi" and then rsi
complain_of:
    push    rsi
    push    rdi
    mov     rsi, s_prog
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
    mov     rsi, [m_source]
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
.plain:
    call    .remove
    jc      .fail
    mov     rdi, .open_file
    call    create
    js      .fail
    mov     rbx, rax
.fill:
    call    store_data
    jnc     .written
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
    js      .fail_link
    cmp     qword [m_stored], 0         ;the data can come with any of the links
    je      .out
    mov     eax, SYS_OPEN
    mov     rdi, dest
    mov     esi, O_WRONLY | O_TRUNC | OPEN_NOFOLLOW
    syscall
    test    rax, rax
    js      .fail
    mov     rbx, rax
    jmp     .fill
.fail_link:
    mov     rdi, dest_link
    cmp     rax, -ENOENT
    jne     .fail
    cmp     qword [m_stored], 0         ;then this is the first of them
    jne     .plain
    jmp     .report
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
    mov     rsi, [m_source]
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

; store_data: the data of the member to the descriptor rbx; CF set and rax = -errno
; when that fails. r13 = what is left of a part
store_data:
    push    r12
    push    r13
    push    r14
    push    r15
    test    dword [x_have], X_SPARSE
    jnz     .sparse
    mov     r13, [m_size]
.data:
    test    r13, r13
    jz      .good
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
    jmp     .out

.sparse:
    cmp     qword [x_mapped], 1
    jne     .mapped
    call    read_map
.mapped:
    xor     r12d, r12d                  ;index of the part
    xor     r15d, r15d                  ;bytes left of what was read, from r14 on
.part:
    lea     rax, [r12 + 1]
    cmp     rax, [sp_n]
    jae     .end
    mov     rcx, [sp_vals]
    mov     rsi, [rcx + r12*8]
    mov     r13, [rcx + r12*8 + 8]
    add     r12, 2
    mov     rax, rsi                    ;all of it is inside of the file
    add     rax, r13
    jo      read_archive.bad
    cmp     rax, [m_size]
    ja      read_archive.bad
    mov     eax, SYS_LSEEK
    mov     rdi, rbx
    xor     edx, edx
    syscall
    test    rax, rax
    js      .fail
.bytes:
    test    r13, r13
    jz      .part
    test    r15, r15
    jnz     .some
    cmp     qword [data_left], 0
    je      read_archive.bad
    call    read_data
    mov     r14, in_mem
    mov     r15, rax
.some:
    mov     rdx, r15
    cmp     rdx, r13
    cmova   rdx, r13
    sub     r13, rdx
    sub     r15, rdx
    mov     rsi, r14
    add     r14, rdx
    mov     rdi, rbx
    call    write_all
    jnc     .bytes
    jmp     .out
.end:
    mov     eax, SYS_FTRUNCATE
    mov     rdi, rbx
    mov     rsi, [m_size]
    syscall
    test    rax, rax
    js      .fail
.good:
    clc
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    ret
.fail:
    stc
    jmp     .out

; read_map: the map at the start of the data, decimal numbers in lines: how many
; parts there are, and then offset and length of each
read_map:
    push    r12
    mov     qword [sp_n], 0
    call    .number
    mov     r12, rax
    shr     rax, 26
    jnz     read_archive.bad
    add     r12, r12
.next:
    test    r12, r12
    jz      .out
    call    .number
    call    sp_add
    dec     r12
    jmp     .next
.out:
    pop     r12
    ret
.number:
    push    rbx
    xor     ebx, ebx
.digit:
    cmp     qword [sp_left], 0
    jne     .byte
    cmp     qword [data_left], BLOCK
    jb      read_archive.bad
    mov     rsi, sp_block
    mov     edx, BLOCK
    call    read_full
    jc      read_archive.short
    sub     qword [data_left], BLOCK
    mov     qword [sp_left], BLOCK
.byte:
    mov     rcx, sp_block + BLOCK
    sub     rcx, [sp_left]
    movzx   eax, byte [rcx]
    dec     qword [sp_left]
    cmp     al, 10
    je      .ended
    sub     eax, '0'
    cmp     eax, 9
    ja      read_archive.bad
    imul    rbx, rbx, 10
    jo      read_archive.bad
    add     rbx, rax
    jo      read_archive.bad
    jmp     .digit
.ended:
    mov     rax, rbx
    pop     rbx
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
    mov     rdi, [in_fd]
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
    pushf
    add     [in_total], rbx
    popf
    pop     r13
    pop     r12
    pop     rbx
    ret
.fail:
    mov     rdi, [archive]              ;0 for a pipe
    call    warn_errno
    finish  1
