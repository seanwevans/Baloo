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

    %include "src/pax/options.inc"
    %include "src/pax/write.inc"
    %include "src/pax/read.inc"
    %include "src/pax/patterns.inc"
    %include "src/pax/list.inc"
    %include "src/pax/extract.inc"
