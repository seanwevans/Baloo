; src/diff.asm -- diff(1): report the differences between two files.
; Usage: diff [-u|-U N] [-q] [-r] [-L LABEL] [--label LABEL]
;             [--strip-trailing-cr] [--no-dereference]
;             [--show-function-line=RE] [--unchanged-line-format=FMT]
;             [--old-line-format=FMT] [--new-line-format=FMT] FILE1 FILE2
;
; Files and lines can be of any size. See match_lines for how they are compared.
; When one operand is a directory, the file of the same name in it is taken.
;
; Exit status is 0 when the files match, 1 when they differ and 2 when diff
; could not do the comparison at all.

    %include "include/sysdefs.inc"

    %define PROG "diff"

    %include "include/util.inc"

    %define SYS_LSTAT 6
    %define SYS_FSTAT 5

    %define SYS_MMAP_ID 9
    %define SYS_MUNMAP_ID 11
    %define SYS_MREMAP_ID 25
    %define PROT_RW 3
    %define MAP_ANON 0x22               ;private and anonymous
    %define READ_MIN 61440              ;64 KB with what grab adds

    %define MAXCOST 4096                ;how long to look for a shortest way
    %define OUTCAP 262144
    %define OUTHIGH (OUTCAP - 8192)
    %define PATHCAP 4096
    %define FMTCAP 1024
    %define MAXELEM 256
    %define MAXCLASS 32
    %define DIRCAP 65536
    %define NAMEARENA (128 * 1024 * 1024)
    %define LISTARENA (64 * 1024 * 1024)

    %define ST_MODE 24
    %define S_IFMT 0o170000
    %define S_IFIFO 0o010000
    %define S_IFCHR 0o020000
    %define S_IFDIR 0o040000
    %define S_IFBLK 0o060000
    %define S_IFREG 0o100000
    %define S_IFLNK 0o120000
    %define S_IFSOCK 0o140000

    %define ED_KEEP 0
    %define ED_DEL 1
    %define ED_INS 2

    %define T_LIT 0
    %define T_ANY 1
    %define T_CLASS 2
    %define T_BOL 3
    %define T_EOL 4

    struc dirent64
    .d_ino      resq 1
    .d_off      resq 1
    .d_reclen   resw 1
    .d_type     resb 1
    .d_name     resb 1
    endstruc

    struc side                          ;one of the files
    .text       resq 1
    .size       resq 1
    .lines      resq 1                  ;how many
    .offs       resq 1                  ;the address of each
    .lens       resq 1
    .ids        resq 1                  ;a number that equal lines share
    .changed    resq 1                  ;a byte that is 1 if it is
    .kept       resq 1                  ;the numbers of those to compare
    .real       resq 1                  ;and which lines they are
    .nkept      resq 1
    .nonl       resq 1                  ;1 if the last one has no newline
.size_of:
    endstruc

section .bss
    sideA       resb side.size_of
    sideB       resb side.size_of
    maps        resq 2 * 32             ;address and size of what grab got
    nmaps       resq 1
    table       resq 1                  ;hash, text, length and number of lines
    table_mask  resq 1
    seen        resq 1                  ;bit 0 and 1: which sides have a line
    last_id     resd 1
    forward     resq 1                  ;for find_middle
    backward    resq 1
    dmin        resq 1
    dmax        resq 1
    fmin        resq 1
    fmax        resq 1
    bmin        resq 1
    bmax        resq 1
    cost        resq 1
    odd         resb 1
    in_dir      resb 1                  ;1 below the operands
    errno       resq 1
    at_edit     resq 1                  ;where the last hunk ended
    at_a        resq 1
    at_b        resq 1
    edits       resq 1                  ;the script, a byte for each line
    nruns       resq 1                  ;runs of changes in it
    hunks       resq 1
    outbuf      resb OUTCAP
    pathA       resb PATHCAP
    pathB       resb PATHCAP
    linkbufA    resb PATHCAP
    linkbufB    resb PATHCAP
    stA         resb 160
    stB         resb 160
    namearena   resb NAMEARENA
    listarena   resb LISTARENA
    listfree    resq 1
    rx_compiled resq 1
    chg_edit    resq 1
    chg_a       resq 1
    chg_b       resq 1
    chg_dels    resq 1
    chg_inss    resq 1
    dirbuf      resb DIRCAP
    numbuf      resb 64
    e_type      resb MAXELEM
    e_ch        resb MAXELEM
    e_cls       resb MAXELEM
    e_star      resb MAXELEM
    classes     resb (MAXCLASS * 32)
    nelem       resq 1
    nclass      resq 1
    rx_subj     resq 1
    rx_len      resq 1
    nedits      resq 1
    nhunks      resq 1
    outlen      resq 1
    ctxlines    resq 1
    labelA      resq 1
    labelB      resq 1
    nlabels     resq 1
    pathAlen    resq 1
    pathBlen    resq 1
    namefree    resq 1
    fmt_same    resq 1
    fmt_old     resq 1
    fmt_new     resq 1
    funcre      resq 1
    operand1    resq 1
    operand2    resq 1
    noperands   resq 1
    status      resb 1
    opt_unified resb 1
    opt_brief   resb 1
    opt_recurse resb 1
    opt_stripcr resb 1
    opt_nodrf   resb 1
    have_fmt    resb 1
    reported    resb 1

section .data
    l_label     db "--label", 0
    l_stripcr   db "--strip-trailing-cr", 0
    l_nodrf     db "--no-dereference", 0
    l_unified   db "--unified", 0
    l_brief     db "--brief", 0
    l_recurse   db "--recursive", 0
    l_samefmt   db "--unchanged-line-format", 0
    l_oldfmt    db "--old-line-format", 0
    l_newfmt    db "--new-line-format", 0
    l_funcline  db "--show-function-line", 0
    l_text      db "--text", 0

    s_dash      db "-", 0
    s_minus3    db "--- ", 0
    s_plus3     db "+++ ", 0
    s_at        db "@@ -", 0
    s_atplus    db " +", 0
    s_atend     db " @@", 0
    s_files     db "Files ", 0
    s_and       db " and ", 0
    s_differ    db " differ", 10, 0
    s_symlinks  db "Symbolic links ", 0
    s_file1     db "File ", 0
    s_isa       db " is a ", 0
    s_while     db " while file ", 0
    s_onlyin    db "Only in ", 0
    s_onlysep   db ": ", 0
    s_sep3      db "---", 10, 0
    s_lt        db "< ", 0
    s_gt        db "> ", 0
    s_diffhdr   db "diff ", 0
    s_minusr    db "-r ", 0
    s_common    db "Common subdirectories: ", 0

    t_regular   db "regular file", 0
    t_symlink   db "symbolic link", 0
    t_fifo      db "fifo", 0
    t_dir       db "directory", 0
    t_chardev   db "character special file", 0
    t_blockdev  db "block special file", 0
    t_socket    db "socket", 0
    t_unknown   db "special file", 0

    s_nonl      db 10, "\ No newline at end of file", 10, 0
    e_badopt    db "diff: unrecognized option", 10
    e_badopt_len equ $ - e_badopt
    e_usage     db "Usage: diff [-u] [-q] [-r] FILE1 FILE2", 10
    e_usage_len equ $ - e_usage

section .text
global _start

_start:
    mov     qword [ctxlines], 3
    mov     qword [namefree], namearena
    mov     qword [listfree], listarena

    mov     r12, [rsp]                  ;argc
    lea     r13, [rsp + 16]             ;&argv[1]
    dec     r12

parse:
    cmp     r12, 0
    jle     ready
    mov     rdi, [r13]
    test    rdi, rdi
    jz      ready
    cmp     byte [rdi], '-'
    jne     .operand
    cmp     byte [rdi + 1], 0
    je      .operand                    ;"-" is standard input
    cmp     byte [rdi + 1], '-'
    jne     .short
    cmp     byte [rdi + 2], 0
    jne     .long
    add     r13, 8                      ;"--" ends the options
    dec     r12
    jmp     .tail
.long:
    mov     rsi, l_label
    call    longmatch
    test    al, al
    jnz     .set_label
    mov     rsi, l_stripcr
    call    longmatch
    test    al, al
    jnz     .set_stripcr
    mov     rsi, l_nodrf
    call    longmatch
    test    al, al
    jnz     .set_nodrf
    mov     rsi, l_unified
    call    longmatch
    test    al, al
    jnz     .set_unified
    mov     rsi, l_brief
    call    longmatch
    test    al, al
    jnz     .set_brief
    mov     rsi, l_recurse
    call    longmatch
    test    al, al
    jnz     .set_recurse
    mov     rsi, l_samefmt
    call    longmatch
    test    al, al
    jnz     .set_samefmt
    mov     rsi, l_oldfmt
    call    longmatch
    test    al, al
    jnz     .set_oldfmt
    mov     rsi, l_newfmt
    call    longmatch
    test    al, al
    jnz     .set_newfmt
    mov     rsi, l_funcline
    call    longmatch
    test    al, al
    jnz     .set_funcline
    mov     rsi, l_text
    call    longmatch
    test    al, al
    jnz     .next
    jmp     bad_option
.set_label:
    cmp     al, 2
    je      .label_have
    call    next_value
.label_have:
    call    add_label
    jmp     .next
.set_stripcr:
    mov     byte [opt_stripcr], 1
    jmp     .next
.set_nodrf:
    mov     byte [opt_nodrf], 1
    jmp     .next
.set_unified:
    mov     byte [opt_unified], 1
    jmp     .next
.set_brief:
    mov     byte [opt_brief], 1
    jmp     .next
.set_recurse:
    mov     byte [opt_recurse], 1
    jmp     .next
.set_samefmt:
    cmp     al, 2
    je      .samefmt_have
    call    next_value
.samefmt_have:
    mov     [fmt_same], rdx
    mov     byte [have_fmt], 1
    jmp     .next
.set_oldfmt:
    cmp     al, 2
    je      .oldfmt_have
    call    next_value
.oldfmt_have:
    mov     [fmt_old], rdx
    mov     byte [have_fmt], 1
    jmp     .next
.set_newfmt:
    cmp     al, 2
    je      .newfmt_have
    call    next_value
.newfmt_have:
    mov     [fmt_new], rdx
    mov     byte [have_fmt], 1
    jmp     .next
.set_funcline:
    cmp     al, 2
    je      .func_have
    call    next_value
.func_have:
    mov     [funcre], rdx
    jmp     .next

.short:
    lea     rsi, [rdi + 1]
.flag:
    movzx   eax, byte [rsi]
    test    al, al
    jz      .next
    inc     rsi
    cmp     al, 'u'
    je      .f_u
    cmp     al, 'U'
    je      .f_U
    cmp     al, 'q'
    je      .f_q
    cmp     al, 'r'
    je      .f_r
    cmp     al, 'L'
    je      .f_L
    cmp     al, 'N'
    je      .flag
    cmp     al, 'a'
    je      .flag
    jmp     bad_option
.f_u:
    mov     byte [opt_unified], 1
    jmp     .flag
.f_U:
    mov     byte [opt_unified], 1
    call    opt_value
    mov     rdi, rdx
    call    atou
    mov     [ctxlines], rax
    jmp     .next
.f_q:
    mov     byte [opt_brief], 1
    jmp     .flag
.f_r:
    mov     byte [opt_recurse], 1
    jmp     .flag
.f_L:
    call    opt_value
    call    add_label
    jmp     .next
.operand:
    call    add_operand
.next:
    add     r13, 8
    dec     r12
    jmp     parse
.tail:
    cmp     r12, 0
    jle     ready
    mov     rdi, [r13]
    test    rdi, rdi
    jz      ready
    call    add_operand
    add     r13, 8
    dec     r12
    jmp     .tail

add_label:
    mov     rcx, [nlabels]
    cmp     rcx, 2
    jae     .out
    mov     [labelA + rcx * 8], rdx
    inc     rcx
    mov     [nlabels], rcx
.out:
    ret

add_operand:
    mov     rcx, [noperands]
    cmp     rcx, 2
    jae     bad_usage
    mov     [operand1 + rcx * 8], rdi
    inc     rcx
    mov     [noperands], rcx
    ret

opt_value:
    cmp     byte [rsi], 0
    je      next_value
    mov     rdx, rsi
    ret

next_value:
    add     r13, 8
    dec     r12
    mov     rdx, [r13]
    test    rdx, rdx
    jz      bad_usage
    ret

longmatch:
    push    rdi
    push    rsi
.scan:
    mov     al, [rsi]
    test    al, al
    jz      .end
    cmp     al, [rdi]
    jne     .no
    inc     rsi
    inc     rdi
    jmp     .scan
.end:
    cmp     byte [rdi], 0
    je      .bare
    cmp     byte [rdi], '='
    jne     .no
    lea     rdx, [rdi + 1]
    pop     rsi
    pop     rdi
    mov     al, 2
    ret
.bare:
    pop     rsi
    pop     rdi
    mov     al, 1
    ret
.no:
    pop     rsi
    pop     rdi
    xor     al, al
    ret

bad_option:
    mov     rax, SYS_WRITE
    mov     rdi, STDERR_FILENO
    mov     rsi, e_badopt
    mov     rdx, e_badopt_len
    syscall
    exit    2

bad_usage:
    mov     rax, SYS_WRITE
    mov     rdi, STDERR_FILENO
    mov     rsi, e_usage
    mov     rdx, e_usage_len
    syscall
    exit    2

ready:
    cmp     qword [noperands], 2
    jne     bad_usage
    mov     rdi, [operand1]
    call    set_pathA
    mov     rdi, [operand2]
    call    set_pathB
; comparing something with itself, "-" included, has nothing to report
    mov     rdi, [operand1]
    mov     rsi, [operand2]
    call    same_str
    test    al, al
    jnz     .done
    call    into_directory
    call    compare_paths
.done:
    call    put_flush
    movzx   edi, byte [status]          ;2 after an error, whatever else
    mov     eax, 2
    cmp     edi, eax
    cmova   edi, eax
    mov     eax, SYS_EXIT
    syscall

; ---------------------------------------------------------------------------
; compare_paths: stat both operands, reject mismatched kinds, and either walk
; two directories or diff two files.
; ---------------------------------------------------------------------------
compare_paths:
    push    rbx
    mov     rdi, pathA
    mov     rsi, stA
    call    stat_path
    test    al, al
    jz      .missingA
    mov     rdi, pathB
    mov     rsi, stB
    call    stat_path
    test    al, al
    jz      .missingB
    mov     eax, [stA + ST_MODE]
    and     eax, S_IFMT
    mov     ebx, [stB + ST_MODE]
    and     ebx, S_IFMT
    cmp     rax, S_IFDIR
    jne     .checkB
    cmp     rbx, S_IFDIR
    jne     .mismatch
    cmp     byte [in_dir], 0
    je      .walk
    cmp     byte [opt_recurse], 0
    jne     .walk
    mov     rsi, s_common
    call    put_str
    mov     rsi, pathA
    call    put_str
    mov     rsi, s_and
    call    put_str
    mov     rsi, pathB
    call    put_str
    mov     al, WHITESPACE_NL
    call    put_char
    jmp     .out
.walk:
    call    compare_dirs
    jmp     .out
.checkB:
    cmp     rbx, S_IFDIR
    je      .mismatch
; anything that can be read as a stream is compared by content, so a fifo and
; a regular file are diffed rather than called a mismatch. Only a symlink,
; which needs --no-dereference to survive the stat, stands apart.
    cmp     rax, S_IFLNK
    je      .aislink
    cmp     rbx, S_IFLNK
    je      .mismatch
    call    compare_files
    jmp     .out
.aislink:
    cmp     rbx, S_IFLNK
    jne     .mismatch
    jmp     .symlinks
.out:
    pop     rbx
    ret
.symlinks:
; with --no-dereference two links match only when they point the same way
    mov     rdi, pathA
    mov     rsi, linkbufA
    call    read_link
    mov     rdi, pathB
    mov     rsi, linkbufB
    call    read_link
    mov     rdi, linkbufA
    mov     rsi, linkbufB
    call    same_str
    test    al, al
    jnz     .out
    or      byte [status], 1
    mov     rsi, s_symlinks
    call    put_str
    mov     rsi, pathA
    call    put_str
    mov     rsi, s_and
    call    put_str
    mov     rsi, pathB
    call    put_str
    mov     rsi, s_differ
    call    put_str
    jmp     .out
.mismatch:
    or      byte [status], 1
    mov     rsi, s_file1
    call    put_str
    mov     rsi, pathA
    call    put_str
    mov     rsi, s_isa
    call    put_str
    mov     eax, [stA + ST_MODE]
    call    type_name
    call    put_str
    mov     rsi, s_while
    call    put_str
    mov     rsi, pathB
    call    put_str
    mov     rsi, s_isa
    call    put_str
    mov     eax, [stB + ST_MODE]
    call    type_name
    call    put_str
    mov     al, WHITESPACE_NL
    call    put_char
    jmp     .out
.missingA:
    mov     rdi, pathA
    call    warn_missing
    or      byte [status], 2
    jmp     .out
.missingB:
    mov     rdi, pathB
    call    warn_missing
    or      byte [status], 2
    jmp     .out

; into_directory: a file is compared with the one of the same name in a
; directory
into_directory:
    mov     rdi, pathA
    mov     rsi, stA
    call    stat_path
    test    al, al
    jz      .out
    mov     rdi, pathB
    mov     rsi, stB
    call    stat_path
    test    al, al
    jz      .out
    mov     eax, [stA + ST_MODE]
    and     eax, S_IFMT
    mov     ecx, [stB + ST_MODE]
    and     ecx, S_IFMT
    mov     rdi, pathA
    mov     rdx, pathAlen
    mov     rsi, pathB
    cmp     eax, ecx
    je      .out
    cmp     eax, S_IFDIR
    je      .name
    mov     rdi, pathB
    mov     rdx, pathBlen
    mov     rsi, pathA
    cmp     ecx, S_IFDIR
    jne     .out
.name:
    cmp     word [rsi], '-'             ;standard input has no name
    je      .out
    mov     rax, rsi
.base:
    cmp     byte [rax], 0
    je      path_push
    inc     rax
    cmp     byte [rax - 1], '/'
    cmove   rsi, rax
    jmp     .base
.out:
    ret

; stat_path: stat rdi into rsi, honouring --no-dereference and reading "-"
; from standard input. al = 1 on success.
stat_path:
    push    rsi
    cmp     byte [rdi], '-'
    jne     .named
    cmp     byte [rdi + 1], 0
    jne     .named
    mov     rax, SYS_FSTAT              ;"-" is whatever stdin happens to be
    mov     rdi, STDIN_FILENO
    syscall
    jmp     .check
.named:
    mov     rax, SYS_STAT
    cmp     byte [opt_nodrf], 0
    je      .go
    mov     rax, SYS_LSTAT
.go:
    syscall
.check:
    pop     rsi
    test    rax, rax
    js      .fail
    mov     al, 1
    ret
.fail:
    mov     [errno], rax
    xor     al, al
    ret

; type_name: the name diff uses for the file kind in eax.
type_name:
    and     eax, S_IFMT
    cmp     eax, S_IFREG
    je      .reg
    cmp     eax, S_IFLNK
    je      .lnk
    cmp     eax, S_IFIFO
    je      .fifo
    cmp     eax, S_IFDIR
    je      .dir
    cmp     eax, S_IFCHR
    je      .chr
    cmp     eax, S_IFBLK
    je      .blk
    cmp     eax, S_IFSOCK
    je      .sock
    mov     rsi, t_unknown
    ret
.reg:
    mov     rsi, t_regular
    ret
.lnk:
    mov     rsi, t_symlink
    ret
.fifo:
    mov     rsi, t_fifo
    ret
.dir:
    mov     rsi, t_dir
    ret
.chr:
    mov     rsi, t_chardev
    ret
.blk:
    mov     rsi, t_blockdev
    ret
.sock:
    mov     rsi, t_socket
    ret

read_link:
    push    rsi
    mov     rax, SYS_READLINK
    mov     rdx, PATHCAP - 1
    syscall
    pop     rsi
    test    rax, rax
    js      .empty
    mov     byte [rsi + rax], 0
    ret
.empty:
    mov     byte [rsi], 0
    ret

; warn_missing: report the error in [errno] for the file rdi
warn_missing:
    push    rdi
    call    put_flush
    pop     rdi
    mov     rax, [errno]
    jmp     warn_errno

; ---------------------------------------------------------------------------
; compare_files: load both sides, match them up and print whatever the
; selected output mode wants.
; ---------------------------------------------------------------------------
compare_files:
    push    rbx
    mov     rbx, sideA
    mov     rdi, pathA
    call    load_file
    jc      .out
    mov     rbx, sideB
    mov     rdi, pathB
    call    load_file
    jc      .out
    cmp     byte [have_fmt], 0          ;this prints lines in common, too
    jne     .match
    mov     rcx, [sideA + side.size]
    cmp     rcx, [sideB + side.size]
    jne     .match
    mov     rsi, [sideA + side.text]
    mov     rdi, [sideB + side.text]
    test    rcx, rcx
    repe    cmpsb
    je      .out
.match:
    mov     rbx, sideA
    call    index_lines
    mov     rbx, sideB
    call    index_lines
    call    match_lines
    cmp     byte [have_fmt], 0
    jne     .lineformat
    cmp     qword [nruns], 0
    je      .out
    or      byte [status], 1
    cmp     byte [opt_brief], 0
    je      .full
    mov     rsi, s_files
    call    put_str
    mov     rsi, pathA
    call    put_str
    mov     rsi, s_and
    call    put_str
    mov     rsi, pathB
    call    put_str
    mov     rsi, s_differ
    call    put_str
    jmp     .out
.full:
    call    build_hunks
    cmp     byte [opt_unified], 0
    jne     .unified
    cmp     byte [in_dir], 0            ;say which files these are
    je      .normal
    mov     rsi, s_diffhdr
    call    put_str
    cmp     byte [opt_recurse], 0
    je      .names
    mov     rsi, s_minusr
    call    put_str
.names:
    mov     rsi, pathA
    call    put_str
    mov     al, WHITESPACE_SPACE
    call    put_char
    mov     rsi, pathB
    call    put_str
    mov     al, WHITESPACE_NL
    call    put_char
.normal:
    call    print_normal
    jmp     .out
.unified:
    call    print_unified
    jmp     .out
.lineformat:
    cmp     qword [nruns], 0
    je      .fmtprint
    or      byte [status], 1
.fmtprint:
    call    print_line_formats
.out:
    pop     rbx
    jmp     release

; ---------------------------------------------------------------------------
; grab: rdi bytes of zeroed memory -> rax, until the next call of release.
; ---------------------------------------------------------------------------
grab:
    add     rdi, 4096
    push    rdi
    mov     rsi, rdi
    xor     edi, edi
    mov     edx, PROT_RW
    mov     r10d, MAP_ANON
    or      r8, -1
    xor     r9d, r9d
    mov     eax, SYS_MMAP_ID
    syscall
    pop     rcx
    cmp     rax, -4096
    ja      no_memory
    mov     rdx, [nmaps]
    inc     qword [nmaps]
    shl     rdx, 4
    mov     [maps + rdx], rax
    mov     [maps + rdx + 8], rcx
    ret
no_memory:
    call    put_flush
    die     2, "out of memory"

release:
    push    rbx
    mov     rbx, [nmaps]
.next:
    dec     rbx
    js      .out
    mov     rcx, rbx
    shl     rcx, 4
    mov     rdi, [maps + rcx]
    mov     rsi, [maps + rcx + 8]
    mov     eax, SYS_MUNMAP_ID
    syscall
    jmp     .next
.out:
    mov     qword [nmaps], 0
    pop     rbx
    ret

; ---------------------------------------------------------------------------
; load_file: read all of the file rdi for the side rbx; "-" is standard
; input. CF is set after an error, which has been reported.
; ---------------------------------------------------------------------------
load_file:
    push    r12
    push    r13
    push    r14
    push    r15
    mov     r15, rdi
    xor     r13d, r13d                  ;descriptor
    cmp     word [rdi], '-'             ;and the end of the string
    je      .opened
    mov     eax, SYS_OPEN
    xor     esi, esi
    xor     edx, edx
    syscall
    test    rax, rax
    js      .failed
    mov     r13, rax
.opened:
    mov     edi, READ_MIN
    call    grab
    mov     r12, [nmaps]                ;where that has been noted down
    dec     r12
    shl     r12, 4
    xor     r14d, r14d                  ;bytes read
.read:
    mov     rdx, [maps + r12 + 8]
    sub     rdx, r14
    jz      .grow
    mov     rsi, [maps + r12]
    add     rsi, r14
    mov     rdi, r13
    xor     eax, eax                    ;read(2)
    syscall
    cmp     rax, -EINTR
    je      .read
    test    rax, rax
    js      .unread
    jz      .end
    add     r14, rax
    jmp     .read
.grow:
    mov     rdi, [maps + r12]
    mov     rsi, r14
    lea     rdx, [r14*2]
    mov     r10d, 1                     ;MREMAP_MAYMOVE
    mov     eax, SYS_MREMAP_ID
    syscall
    cmp     rax, -4096
    ja      no_memory
    mov     [maps + r12], rax
    shl     qword [maps + r12 + 8], 1
    jmp     .read
.end:
    mov     rax, [maps + r12]
    mov     [rbx + side.text], rax
    mov     [rbx + side.size], r14
    call    .close
    clc
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    ret
.unread:
    push    rax
    call    .close
    pop     rax
.failed:
    mov     [errno], rax
    mov     rdi, r15
    call    warn_missing
    or      byte [status], 2
    stc
    jmp     .out
.close:
    test    r13, r13
    jz      .closed
    mov     eax, SYS_CLOSE
    mov     rdi, r13
    syscall
.closed:
    ret

; ---------------------------------------------------------------------------
; index_lines: find the lines of the side rbx. With --strip-trailing-cr a
; carriage return at the end is dropped, so the two line endings compare equal.
; ---------------------------------------------------------------------------
index_lines:
    push    r12
    push    r13
    push    r14
    mov     r12, [rbx + side.text]
    mov     r13, [rbx + side.size]
    add     r13, r12
    mov     byte [rbx + side.nonl], 0
    xor     r14d, r14d                  ;number of lines
    mov     rdi, r12
.count:
    mov     rcx, r13
    sub     rcx, rdi
    jz      .counted
    mov     al, 10
    repne   scasb
    setne   [rbx + side.nonl]
    inc     r14
    jmp     .count
.counted:
    mov     [rbx + side.lines], r14
    lea     rdi, [r14*8]
    call    grab
    mov     [rbx + side.offs], rax
    lea     rdi, [r14*8]
    call    grab
    mov     [rbx + side.lens], rax
    lea     rdi, [r14*4]
    call    grab
    mov     [rbx + side.ids], rax
    lea     rdi, [r14*4]
    call    grab
    mov     [rbx + side.kept], rax
    lea     rdi, [r14*8]
    call    grab
    mov     [rbx + side.real], rax
    lea     rdi, [r14 + 2]
    call    grab
    inc     rax                         ;0 in front of it, and after it
    mov     [rbx + side.changed], rax
    mov     r8, [rbx + side.offs]
    mov     r9, [rbx + side.lens]
    mov     rdi, r12
    xor     edx, edx
.line:
    cmp     rdx, r14
    jae     .out
    mov     [r8 + rdx*8], rdi
    mov     rcx, r13
    sub     rcx, rdi
    mov     al, 10
    mov     rsi, rdi
    repne   scasb
    lea     rax, [rdi - 1]
    je      .ended
    mov     rax, rdi
.ended:
    cmp     byte [opt_stripcr], 0
    je      .store
    cmp     rax, rsi
    je      .store
    cmp     byte [rax - 1], 13
    jne     .store
    dec     rax
.store:
    sub     rax, rsi
    mov     [r9 + rdx*8], rax
    inc     rdx
    jmp     .line
.out:
    pop     r14
    pop     r13
    pop     r12
    ret

; ---------------------------------------------------------------------------
; match_lines: find a shortest way, or for very different files a short one,
; to make the first side the second. The result is [edits], [nedits] and
; [nruns], the number of places where they differ.
;
; Equal lines get the same number. Those that only one side has are changes,
; and the rest is compared with the algorithm from E. Myers, "An O(ND)
; Difference Algorithm and its Variations", in the variant that needs only
; linear space.
; ---------------------------------------------------------------------------
match_lines:
    push    rbx
    push    rbp
    push    r12
    push    r13
    push    r14
    push    r15
    mov     r12, [sideA + side.lines]
    add     r12, [sideB + side.lines]
    mov     eax, 16
.size:
    add     rax, rax
    cmp     rax, r12
    jbe     .size
    add     rax, rax
    lea     rcx, [rax - 1]
    mov     [table_mask], rcx
    mov     rdi, rax
    shl     rdi, 5
    call    grab
    mov     [table], rax
    lea     rdi, [r12 + 1]
    call    grab
    mov     [seen], rax
    mov     dword [last_id], 0
    mov     rbx, sideA
    mov     ebp, 1
    call    number_lines
    mov     rbx, sideB
    mov     ebp, 2
    call    number_lines
    mov     rbx, sideA
    call    keep_common
    mov     rbx, sideB
    call    keep_common

    mov     r12, [sideA + side.nkept]
    add     r12, [sideB + side.nkept]
    lea     rdi, [r12*8 + 24]
    call    grab
    mov     rcx, [sideB + side.nkept]   ;indexes start at -(that + 1)
    lea     rax, [rax + rcx*8 + 8]
    mov     [forward], rax
    lea     rdi, [r12*8 + 24]
    call    grab
    mov     rcx, [sideB + side.nkept]
    lea     rax, [rax + rcx*8 + 8]
    mov     [backward], rax
    xor     r12d, r12d
    mov     r13, [sideA + side.nkept]
    xor     r14d, r14d
    mov     r15, [sideB + side.nkept]
    call    compare_range
    mov     rdi, sideA
    mov     rsi, sideB
    call    shift_changes
    mov     rdi, sideB
    mov     rsi, sideA
    call    shift_changes

    mov     rdi, [sideA + side.lines]
    add     rdi, [sideB + side.lines]
    call    grab
    mov     [edits], rax
    mov     rdi, rax
    mov     rsi, [sideA + side.changed]
    mov     rdx, [sideB + side.changed]
    mov     r8, [sideA + side.lines]
    add     r8, rsi
    mov     r9, [sideB + side.lines]
    add     r9, rdx
    xor     ecx, ecx                    ;number of runs
    mov     ah, ED_KEEP                 ;the one before
.edit:
    mov     al, ED_DEL
    cmp     byte [rsi], 0
    jne     .deleted
    mov     al, ED_INS
    cmp     byte [rdx], 0
    jne     .inserted
    cmp     rsi, r8
    jae     .edited
    mov     al, ED_KEEP
    inc     rsi
    inc     rdx
    jmp     .store
.deleted:
    inc     rsi
    jmp     .changed
.inserted:
    inc     rdx
.changed:
    cmp     ah, ED_KEEP
    jne     .store
    inc     rcx
.store:
    stosb
    mov     ah, al
    jmp     .edit
.edited:
    mov     [nruns], rcx
    sub     rdi, [edits]
    mov     [nedits], rdi
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbp
    pop     rbx
    ret

; number_lines: number the lines of the side rbx, whose bit for [seen] is ebp
number_lines:
    xor     r12d, r12d
.line:
    cmp     r12, [rbx + side.lines]
    jae     .out
    mov     rcx, [rbx + side.offs]
    mov     r13, [rcx + r12*8]
    mov     rcx, [rbx + side.lens]
    mov     r14, [rcx + r12*8]
    mov     rax, 0xcbf29ce484222325     ;FNV-1a
    mov     r8, 0x100000001b3
    xor     ecx, ecx
.byte:
    cmp     rcx, r14
    jae     .hashed
    movzx   edx, byte [r13 + rcx]
    xor     rax, rdx
    imul    rax, r8
    inc     rcx
    jmp     .byte
.hashed:
    lea     rcx, [r12 + 1]              ;a last line that does not end is
    cmp     rcx, [rbx + side.lines]     ;different from one that does
    jne     .mixed
    movzx   ecx, byte [rbx + side.nonl]
    shl     rcx, 63
    or      r14, rcx
.mixed:
    mov     rdx, rax
    shr     rdx, 32
    xor     rdx, rax
.probe:
    and     rdx, [table_mask]
    mov     r9, rdx
    shl     r9, 5
    add     r9, [table]
    mov     r10d, [r9 + 24]
    test    r10d, r10d
    jz      .new
    cmp     rax, [r9]
    jne     .other
    cmp     r14, [r9 + 16]
    jne     .other
    mov     rcx, r14
    btr     rcx, 63
    mov     rsi, r13
    mov     rdi, [r9 + 8]
    cmp     rcx, rcx                    ;for a length of 0
    repe    cmpsb
    je      .found
.other:
    inc     rdx
    jmp     .probe
.new:
    inc     dword [last_id]
    mov     r10d, [last_id]
    mov     [r9], rax
    mov     [r9 + 8], r13
    mov     [r9 + 16], r14
    mov     [r9 + 24], r10d
.found:
    mov     rcx, [rbx + side.ids]
    mov     [rcx + r12*4], r10d
    mov     rcx, [seen]
    or      [rcx + r10], bpl
    inc     r12
    jmp     .line
.out:
    ret

; keep_common: mark the lines of the side rbx that the other one does not have
; as changed, and list the others in kept and real
keep_common:
    xor     ecx, ecx
    xor     edx, edx
    mov     rsi, [rbx + side.ids]
    mov     rdi, [seen]
    mov     r8, [rbx + side.kept]
    mov     r9, [rbx + side.real]
    mov     r10, [rbx + side.changed]
.line:
    cmp     rcx, [rbx + side.lines]
    jae     .out
    mov     eax, [rsi + rcx*4]
    cmp     byte [rdi + rax], 3
    jne     .alone
    mov     [r8 + rdx*4], eax
    mov     [r9 + rdx*8], rcx
    inc     rdx
    inc     rcx
    jmp     .line
.alone:
    mov     byte [r10 + rcx], 1
    inc     rcx
    jmp     .line
.out:
    mov     [rbx + side.nkept], rdx
    ret

; compare_range: mark the changes between the kept lines r12 up to r13 of the
; first side and r14 up to r15 of the second one
compare_range:
    mov     rsi, [sideA + side.kept]
    mov     rdi, [sideB + side.kept]
.front:
    cmp     r12, r13
    jae     .rest
    cmp     r14, r15
    jae     .rest
    mov     eax, [rsi + r12*4]
    cmp     eax, [rdi + r14*4]
    jne     .back
    inc     r12
    inc     r14
    jmp     .front
.back:
    mov     eax, [rsi + r13*4 - 4]
    cmp     eax, [rdi + r15*4 - 4]
    jne     .split
    dec     r13
    dec     r15
    cmp     r12, r13
    jae     .rest
    cmp     r14, r15
    jb      .back
.rest:                                  ;at least one side is used up
    mov     rcx, [sideA + side.real]
    mov     rdx, [sideA + side.changed]
.deleted:
    cmp     r12, r13
    jae     .second
    mov     rax, [rcx + r12*8]
    mov     byte [rdx + rax], 1
    inc     r12
    jmp     .deleted
.second:
    mov     rcx, [sideB + side.real]
    mov     rdx, [sideB + side.changed]
.inserted:
    cmp     r14, r15
    jae     .out
    mov     rax, [rcx + r14*8]
    mov     byte [rdx + rax], 1
    inc     r14
    jmp     .inserted
.out:
    ret
.split:
    call    find_middle
    push    r13
    push    r15
    push    rax
    push    rdx
    mov     r13, rax
    mov     r15, rdx
    call    compare_range
    pop     r14
    pop     r12
    pop     r15
    pop     r13
    jmp     compare_range

; find_middle: a point rax, rdx that a shortest way through the range r12 to
; r15 goes through, found by walking from both ends. Diagonal d has the points
; where the difference of both positions is d; [forward] and [backward] hold
; how far each of them has been followed.
find_middle:
    mov     rbx, [forward]
    mov     rbp, [backward]
    mov     rax, r12
    sub     rax, r15
    mov     [dmin], rax
    mov     rax, r13
    sub     rax, r14
    mov     [dmax], rax
    mov     rax, r12
    sub     rax, r14
    mov     [fmin], rax
    mov     [fmax], rax
    mov     [rbx + rax*8], r12
    mov     rcx, r13
    sub     rcx, r15
    mov     [bmin], rcx
    mov     [bmax], rcx
    mov     [rbp + rcx*8], r13
    sub     rax, rcx
    and     eax, 1
    mov     [odd], al
    mov     qword [cost], 0
.step:
    inc     qword [cost]
    mov     rax, [fmin]                 ;one more diagonal on each end, unless
    cmp     rax, [dmin]                 ;that is outside
    jle     .fmin
    dec     rax
    mov     qword [rbx + rax*8 - 8], -1
    jmp     .fminset
.fmin:
    inc     rax
.fminset:
    mov     [fmin], rax
    mov     rax, [fmax]
    cmp     rax, [dmax]
    jge     .fmax
    inc     rax
    mov     qword [rbx + rax*8 + 8], -1
    jmp     .fmaxset
.fmax:
    dec     rax
.fmaxset:
    mov     [fmax], rax
    mov     r8, rax
.forward:
    cmp     r8, [fmin]
    jl      .turn
    mov     r9, [rbx + r8*8 - 8]
    inc     r9
    cmp     r9, [rbx + r8*8 + 8]
    cmovl   r9, [rbx + r8*8 + 8]
    mov     r10, r9
    sub     r10, r8
.fsame:
    cmp     r9, r13
    jge     .fend
    cmp     r10, r15
    jge     .fend
    mov     eax, [rsi + r9*4]
    cmp     eax, [rdi + r10*4]
    jne     .fend
    inc     r9
    inc     r10
    jmp     .fsame
.fend:
    mov     [rbx + r8*8], r9
    cmp     byte [odd], 0
    je      .fnext
    cmp     r8, [bmin]
    jl      .fnext
    cmp     r8, [bmax]
    jg      .fnext
    cmp     [rbp + r8*8], r9
    jle     .met
.fnext:
    sub     r8, 2
    jmp     .forward

.turn:
    mov     rcx, 0x7FFFFFFFFFFFFFFF
    mov     rax, [bmin]
    cmp     rax, [dmin]
    jle     .bmin
    dec     rax
    mov     [rbp + rax*8 - 8], rcx
    jmp     .bminset
.bmin:
    inc     rax
.bminset:
    mov     [bmin], rax
    mov     rax, [bmax]
    cmp     rax, [dmax]
    jge     .bmax
    inc     rax
    mov     [rbp + rax*8 + 8], rcx
    jmp     .bmaxset
.bmax:
    dec     rax
.bmaxset:
    mov     [bmax], rax
    mov     r8, rax
.backward:
    cmp     r8, [bmin]
    jl      .check
    mov     r9, [rbp + r8*8 + 8]
    dec     r9
    cmp     r9, [rbp + r8*8 - 8]
    cmovge  r9, [rbp + r8*8 - 8]
    mov     r10, r9
    sub     r10, r8
.bsame:
    cmp     r9, r12
    jle     .bend
    cmp     r10, r14
    jle     .bend
    mov     eax, [rsi + r9*4 - 4]
    cmp     eax, [rdi + r10*4 - 4]
    jne     .bend
    dec     r9
    dec     r10
    jmp     .bsame
.bend:
    mov     [rbp + r8*8], r9
    cmp     byte [odd], 0
    jne     .bnext
    cmp     r8, [fmin]
    jl      .bnext
    cmp     r8, [fmax]
    jg      .bnext
    cmp     r9, [rbx + r8*8]
    jle     .met
.bnext:
    sub     r8, 2
    jmp     .backward
.met:
    mov     rax, r9
    mov     rdx, r10
    ret

.check:                                 ;when this takes too long, go to the
    cmp     qword [cost], MAXCOST       ;point that is farthest from its end
    jb      .step
    or      r11, -1                     ;sum of the positions of the best one
    mov     r8, [fmax]
.fbest:
    cmp     r8, [fmin]
    jl      .fchosen
    mov     r9, [rbx + r8*8]
    cmp     r9, r13
    cmovg   r9, r13
    mov     r10, r9
    sub     r10, r8
    cmp     r10, r15
    jle     .finside
    mov     r10, r15
    lea     r9, [r10 + r8]
.finside:
    lea     rcx, [r9 + r10]
    cmp     rcx, r11
    jle     .fworse
    mov     r11, rcx
    mov     rax, r9
.fworse:
    sub     r8, 2
    jmp     .fbest
.fchosen:
    mov     rdx, r11
    sub     rdx, rax
    sub     r11, r12                    ;how far that is
    sub     r11, r14
    push    r11
    push    rax
    push    rdx
    mov     r11, 0x7FFFFFFFFFFFFFFF
    mov     r8, [bmax]
.bbest:
    cmp     r8, [bmin]
    jl      .bchosen
    mov     r9, [rbp + r8*8]
    cmp     r9, r12
    cmovl   r9, r12
    mov     r10, r9
    sub     r10, r8
    cmp     r10, r14
    jge     .binside
    mov     r10, r14
    lea     r9, [r10 + r8]
.binside:
    lea     rcx, [r9 + r10]
    cmp     rcx, r11
    jge     .bworse
    mov     r11, rcx
    mov     rax, r9
.bworse:
    sub     r8, 2
    jmp     .bbest
.bchosen:
    mov     r8, rax
    mov     r9, r11
    sub     r9, rax
    lea     rcx, [r13 + r15]
    sub     rcx, r11
    pop     rdx
    pop     rax
    pop     r11
    cmp     rcx, r11
    jl      .use
    mov     rax, r8
    mov     rdx, r9
.use:
    ret

; shift_changes: a run of changes in the side rdi can be moved when the lines
; at both ends are equal. Join runs that way, and put them next to those of the
; other side rsi, or else as far down as possible.
shift_changes:
    mov     rbx, [rdi + side.changed]
    mov     rbp, [rsi + side.changed]
    mov     r10, [rdi + side.lines]
    mov     rsi, [rdi + side.ids]
    xor     r8d, r8d                    ;position
    xor     r9d, r9d                    ;the matching one on the other side
.run:
    cmp     r8, r10
    jae     .out
    cmp     byte [rbx + r8], 0
    jne     .begin
.over:
    inc     r9
    cmp     byte [rbp + r9 - 1], 0
    jne     .over
    inc     r8
    jmp     .run
.begin:
    mov     r12, r8                     ;start of the run
.end:
    inc     r8
    cmp     byte [rbx + r8], 0
    jne     .end
.other:
    cmp     byte [rbp + r9], 0
    je      .move
    inc     r9
    jmp     .other
.move:
    mov     r11, r8
    sub     r11, r12                    ;its length
.up:
    test    r12, r12
    jz      .top
    mov     eax, [rsi + r12*4 - 4]
    cmp     eax, [rsi + r8*4 - 4]
    jne     .top
    dec     r12
    mov     byte [rbx + r12], 1
    dec     r8
    mov     byte [rbx + r8], 0
.joinup:
    cmp     byte [rbx + r12 - 1], 0
    je      .upother
    dec     r12
    jmp     .joinup
.upother:
    dec     r9
    cmp     byte [rbp + r9], 0
    jne     .upother
    jmp     .up
.top:
    mov     r13, r10                    ;last end that is next to a change there
    cmp     byte [rbp + r9 - 1], 0
    cmovne  r13, r8
.down:
    cmp     r8, r10
    je      .bottom
    mov     eax, [rsi + r12*4]
    cmp     eax, [rsi + r8*4]
    jne     .bottom
    mov     byte [rbx + r12], 0
    inc     r12
    mov     byte [rbx + r8], 1
    inc     r8
.joindown:
    cmp     byte [rbx + r8], 0
    je      .downother
    inc     r8
    jmp     .joindown
.downother:
    inc     r9
    cmp     byte [rbp + r9], 0
    je      .down
    mov     r13, r8
    jmp     .downother
.bottom:
    mov     rax, r8
    sub     rax, r12
    cmp     rax, r11
    jne     .move
.return:
    cmp     r13, r8
    jae     .run
    dec     r12
    mov     byte [rbx + r12], 1
    dec     r8
    mov     byte [rbx + r8], 0
.returnother:
    dec     r9
    cmp     byte [rbp + r9], 0
    jne     .returnother
    jmp     .return
.out:
    ret

; ---------------------------------------------------------------------------
; build_hunks: group the changes, pad each with the context lines and merge
; any two whose padding would overlap.
; ---------------------------------------------------------------------------
build_hunks:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    mov     qword [nhunks], 0
    mov     qword [at_edit], 0
    mov     qword [at_a], 0
    mov     qword [at_b], 0
    mov     rax, [nruns]
    imul    rdi, rax, 48
    call    grab
    mov     [hunks], rax
    xor     rbx, rbx                    ;edit index
.find:
    cmp     rbx, [nedits]
    jge     .out
    mov     rdi, [edits]
    cmp     byte [rdi + rbx], ED_KEEP
    je      .skip
; a change starts here: back off by the context, then run forward
    mov     r12, rbx
    sub     r12, [ctxlines]
    cmp     r12, 0
    jge     .haveStart
    xor     r12, r12
.haveStart:
    mov     r13, rbx
.extend:
    cmp     r13, [nedits]
    jge     .close
    mov     rdi, [edits]
    cmp     byte [rdi + r13], ED_KEEP
    jne     .advance
; count how many matches follow: two contexts' worth ends the hunk
    mov     r14, r13
    mov     r15, 0
.run:
    cmp     r14, [nedits]
    jge     .runend
    mov     rdi, [edits]
    cmp     byte [rdi + r14], ED_KEEP
    jne     .runend
    inc     r15
    inc     r14
    jmp     .run
.runend:
    mov     rax, [ctxlines]
    add     rax, rax
    cmp     r15, rax
    jg      .close
    cmp     r14, [nedits]
    jge     .close
    mov     r13, r14
    jmp     .extend
.advance:
    inc     r13
    jmp     .extend
.close:
; r13 is the first index past the last change; add trailing context
    mov     r14, r13
    add     r14, [ctxlines]
    cmp     r14, [nedits]
    jle     .haveEnd
    mov     r14, [nedits]
.haveEnd:
    mov     rdi, r12
    mov     rsi, r14
    call    record_hunk
    mov     rbx, r14
    jmp     .find
.skip:
    inc     rbx
    jmp     .find
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; record_hunk: store the hunk covering edits [rdi, rsi) along with the line
; numbers it starts at and how many lines each side contributes.
record_hunk:
    push    rbx
    push    r12
    push    r13
    mov     r12, rdi
    mov     r13, rsi
    mov     r8, [at_a]                  ;A lines before the hunk
    mov     r9, [at_b]                  ;B lines before the hunk
    mov     rcx, [at_edit]
.count:
    cmp     rcx, r12
    jge     .measure
    mov     rdi, [edits]
    movzx   eax, byte [rdi + rcx]
    cmp     al, ED_INS
    je      .cins
    inc     r8
    cmp     al, ED_DEL
    je      .cnext
    inc     r9
    jmp     .cnext
.cins:
    inc     r9
.cnext:
    inc     rcx
    jmp     .count
.measure:
    xor     r10, r10                    ;A lines inside
    xor     r11, r11                    ;B lines inside
    mov     rcx, r12
.span:
    cmp     rcx, r13
    jge     .store
    mov     rdi, [edits]
    movzx   eax, byte [rdi + rcx]
    cmp     al, ED_INS
    je      .sins
    inc     r10
    cmp     al, ED_DEL
    je      .snext
    inc     r11
    jmp     .snext
.sins:
    inc     r11
.snext:
    inc     rcx
    jmp     .span
.store:
    mov     [at_edit], r13
    lea     rax, [r8 + r10]
    mov     [at_a], rax
    lea     rax, [r9 + r11]
    mov     [at_b], rax
    mov     rax, [nhunks]
    imul    rbx, rax, 48
    add     rbx, [hunks]
    mov     [rbx], r12
    mov     [rbx + 8], r13
    mov     [rbx + 16], r8
    mov     [rbx + 24], r9
    mov     [rbx + 32], r10
    mov     [rbx + 40], r11
    inc     qword [nhunks]
    pop     r13
    pop     r12
    pop     rbx
    ret

; ---------------------------------------------------------------------------
; print_unified: the "--- +++ @@" form.
; ---------------------------------------------------------------------------
print_unified:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    mov     rsi, s_minus3
    call    put_str
    mov     rsi, pathA
    cmp     qword [nlabels], 1
    jb      .nameA
    mov     rsi, [labelA]
.nameA:
    call    put_str
    mov     al, WHITESPACE_NL
    call    put_char
    mov     rsi, s_plus3
    call    put_str
    mov     rsi, pathB
    cmp     qword [nlabels], 2
    jb      .nameB
    mov     rsi, [labelB]
.nameB:
    call    put_str
    mov     al, WHITESPACE_NL
    call    put_char
    xor     rbx, rbx
.hunk:
    cmp     rbx, [nhunks]
    jge     .out
    imul    r12, rbx, 6
    mov     rsi, s_at
    call    put_str
    mov     rax, [hunks]
    mov     rax, [rax + r12 * 8 + 16]
    mov     rcx, [hunks]
    mov     rcx, [rcx + r12 * 8 + 32]
    call    out_range
    mov     rsi, s_atplus
    call    put_str
    mov     rax, [hunks]
    mov     rax, [rax + r12 * 8 + 24]
    mov     rcx, [hunks]
    mov     rcx, [rcx + r12 * 8 + 40]
    call    out_range
    mov     rsi, s_atend
    call    put_str
    cmp     qword [funcre], 0
    je      .noheader
    mov     rdi, [hunks]
    mov     rdi, [rdi + r12 * 8 + 16]
    call    function_line
.noheader:
    mov     al, WHITESPACE_NL
    call    put_char
; the body, walking the edits and the two line cursors together
    mov     r13, [hunks]
    mov     r13, [r13 + r12 * 8]        ;edit cursor
    mov     r14, [hunks]
    mov     r14, [r14 + r12 * 8 + 16]   ;line of A
    mov     r15, [hunks]
    mov     r15, [r15 + r12 * 8 + 24]   ;line of B
.body:
    mov     rax, [hunks]
    mov     rax, [rax + r12 * 8 + 8]
    cmp     r13, rax
    jge     .nexthunk
    mov     rdi, [edits]
    movzx   eax, byte [rdi + r13]
    cmp     al, ED_DEL
    je      .del
    cmp     al, ED_INS
    je      .ins
    mov     al, WHITESPACE_SPACE
    call    put_char
    mov     rdi, r14
    call    out_lineA
    inc     r14
    inc     r15
    jmp     .bnext
.del:
    mov     al, '-'
    call    put_char
    mov     rdi, r14
    call    out_lineA
    inc     r14
    jmp     .bnext
.ins:
    mov     al, '+'
    call    put_char
    mov     rdi, r15
    call    out_lineB
    inc     r15
.bnext:
    inc     r13
    jmp     .body
.nexthunk:
    inc     rbx
    jmp     .hunk
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; out_range: the "start,count" of a hunk side, where a count of one is left
; implicit and an empty side points at the line before it.
out_range:
    push    rbx
    mov     rbx, rcx
    test    rbx, rbx
    jz      .empty
    inc     rax
    call    put_num
    cmp     rbx, 1
    je      .out
    mov     al, ','
    call    put_char
    mov     rax, rbx
    call    put_num
    jmp     .out
.empty:
    call    put_num
    mov     al, ','
    call    put_char
    xor     rax, rax
    call    put_num
.out:
    pop     rbx
    ret

; function_line: append the nearest line above the hunk that matches
; --show-function-line, the way diff labels a hunk with its enclosing
; function.
function_line:
    push    rbx
    mov     rbx, rdi
    cmp     qword [rx_compiled], 0
    jne     .search
    mov     rsi, [funcre]
    call    compile_regex
    mov     qword [rx_compiled], 1
.search:
    test    rbx, rbx
    jz      .out
    dec     rbx
.scan:
    cmp     rbx, 0
    jl      .out
    mov     rax, [sideA + side.offs]
    mov     rax, [rax + rbx * 8]
    mov     [rx_subj], rax
    mov     rax, [sideA + side.lens]
    mov     rax, [rax + rbx * 8]
    mov     [rx_len], rax
    call    regex_search
    test    al, al
    jnz     .found
    dec     rbx
    jmp     .scan
.found:
    mov     al, WHITESPACE_SPACE
    call    put_char
    mov     rdi, rbx
    call    out_lineA_nonl
.out:
    pop     rbx
    ret

; ---------------------------------------------------------------------------
; print_normal: the default "3a4" form with "<" and ">" bodies.
; ---------------------------------------------------------------------------
print_normal:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    xor     rbx, rbx
.hunk:
    cmp     rbx, [nhunks]
    jge     .out
    imul    r12, rbx, 6
; the normal form has no context, so walk the changes inside this hunk
    mov     r13, [hunks]
    mov     r13, [r13 + r12 * 8]
    mov     r14, [hunks]
    mov     r14, [r14 + r12 * 8 + 16]
    mov     r15, [hunks]
    mov     r15, [r15 + r12 * 8 + 24]
.scan:
    mov     rax, [hunks]
    mov     rax, [rax + r12 * 8 + 8]
    cmp     r13, rax
    jge     .nexthunk
    mov     rdi, [edits]
    cmp     byte [rdi + r13], ED_KEEP
    jne     .change
    inc     r13
    inc     r14
    inc     r15
    jmp     .scan
.change:
    mov     [chg_edit], r13
    mov     [chg_a], r14
    mov     [chg_b], r15
    xor     r8, r8                      ;deleted lines
    xor     r9, r9                      ;inserted lines
.span:
    mov     rax, [hunks]
    mov     rax, [rax + r12 * 8 + 8]
    cmp     r13, rax
    jge     .emit
    mov     rdi, [edits]
    movzx   eax, byte [rdi + r13]
    cmp     al, ED_KEEP
    je      .emit
    cmp     al, ED_DEL
    je      .spandel
    inc     r9
    inc     r15
    jmp     .spannext
.spandel:
    inc     r8
    inc     r14
.spannext:
    inc     r13
    jmp     .span
.emit:
    mov     [chg_dels], r8
    mov     [chg_inss], r9
    call    emit_normal_change
    jmp     .scan
.nexthunk:
    inc     rbx
    jmp     .hunk
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

emit_normal_change:
    push    rbx
    push    r12
; the counts stay in memory: the output helpers use the scratch registers
    mov     rax, [chg_a]
    mov     rcx, [chg_dels]
    call    out_side_range
    mov     al, 'c'
    cmp     qword [chg_dels], 0
    jne     .havedels
    mov     al, 'a'
    jmp     .cmd
.havedels:
    cmp     qword [chg_inss], 0
    jne     .cmd
    mov     al, 'd'
.cmd:
    call    put_char
    mov     rax, [chg_b]
    mov     rcx, [chg_inss]
    call    out_side_range
    mov     al, WHITESPACE_NL
    call    put_char
    cmp     qword [chg_dels], 0
    je      .inserts
    mov     rbx, [chg_a]
    mov     r12, rbx
    add     r12, [chg_dels]
.delline:
    cmp     rbx, r12
    jge     .between
    mov     rsi, s_lt
    call    put_str
    mov     rdi, rbx
    call    out_lineA
    inc     rbx
    jmp     .delline
.between:
    cmp     qword [chg_inss], 0
    jz      .out
    mov     rsi, s_sep3
    call    put_str
.inserts:
    cmp     qword [chg_inss], 0
    je      .out
    mov     rbx, [chg_b]
    mov     r12, rbx
    add     r12, [chg_inss]
.insline:
    cmp     rbx, r12
    jge     .out
    mov     rsi, s_gt
    call    put_str
    mov     rdi, rbx
    call    out_lineB
    inc     rbx
    jmp     .insline
.out:
    pop     r12
    pop     rbx
    ret

; out_side_range: "N" or "N,M" for one side of a normal-form change. The end
; is worked out before printing, because writing a digit clobbers the low
; byte of the register holding the start.
out_side_range:
    push    rbx
    push    r12
    mov     rbx, rcx
    test    rbx, rbx
    jz      .empty
    inc     rax
    mov     r12, rax
    add     r12, rbx
    dec     r12                         ;last line of the run
    call    put_num
    cmp     rbx, 1
    je      .out
    mov     al, ','
    call    put_char
    mov     rax, r12
    call    put_num
    jmp     .out
.empty:
    call    put_num
.out:
    pop     r12
    pop     rbx
    ret

; ---------------------------------------------------------------------------
; print_line_formats: every line rendered through its own format string, the
; way --old-line-format and friends ask for.
; ---------------------------------------------------------------------------
print_line_formats:
    push    rbx
    push    r12
    push    r13
    xor     rbx, rbx
    xor     r12, r12                    ;line of A
    xor     r13, r13                    ;line of B
.step:
    cmp     rbx, [nedits]
    jge     .out
    mov     rdi, [edits]
    movzx   eax, byte [rdi + rbx]
    cmp     al, ED_DEL
    je      .del
    cmp     al, ED_INS
    je      .ins
    mov     rsi, [fmt_same]
    mov     rdi, r12
    xor     rdx, rdx
    call    emit_format
    inc     r12
    inc     r13
    jmp     .next
.del:
    mov     rsi, [fmt_old]
    mov     rdi, r12
    xor     rdx, rdx
    call    emit_format
    inc     r12
    jmp     .next
.ins:
    mov     rsi, [fmt_new]
    mov     rdi, r13
    mov     rdx, 1
    call    emit_format
    inc     r13
.next:
    inc     rbx
    jmp     .step
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret

; emit_format: render the format at rsi for line rdi of side rdx (0 = A).
; "%l" is the line without its newline, "%L" with one.
emit_format:
    push    rbx
    push    r12
    push    r13
    test    rsi, rsi
    jz      .out
    mov     rbx, rsi
    mov     r12, rdi
    mov     r13, rdx
.scan:
    movzx   eax, byte [rbx]
    test    al, al
    jz      .out
    inc     rbx
    cmp     al, '%'
    jne     .literal
    movzx   eax, byte [rbx]
    test    al, al
    jz      .out
    inc     rbx
    cmp     al, 'l'
    je      .bare
    cmp     al, 'L'
    je      .withnl
    cmp     al, '%'
    je      .literal
    cmp     al, 'n'
    je      .newline
    jmp     .literal
.bare:
    mov     rdi, r12
    test    r13, r13
    jnz     .bareB
    call    out_lineA_nonl
    jmp     .scan
.bareB:
    call    out_lineB_nonl
    jmp     .scan
.withnl:
    mov     rdi, r12
    test    r13, r13
    jnz     .nlB
    call    out_lineA
    jmp     .scan
.nlB:
    call    out_lineB
    jmp     .scan
.newline:
    mov     al, WHITESPACE_NL
    call    put_char
    jmp     .scan
.literal:
    call    put_char
    jmp     .scan
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret

; ---------------------------------------------------------------------------
; compare_dirs: pair the two directories' entries by name. A name in only one
; of them is reported; a name in both is compared, recursing when both sides
; are directories.
;
; The name text and the two pointer arrays come from bump arenas whose marks
; are restored on the way out, so a nested directory cannot overwrite the
; listing its parent is still walking.
; ---------------------------------------------------------------------------
compare_dirs:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    mov     rax, [namefree]
    push    rax                         ;rsp+40 name arena mark
    mov     rax, [listfree]
    push    rax                         ;rsp+32 list arena mark
    mov     rax, [pathAlen]
    push    rax                         ;rsp+24 path A length
    mov     rax, [pathBlen]
    push    rax                         ;rsp+16 path B length
    push    rax                         ;rsp+8  count A, filled below
    push    rax                         ;rsp+0  count B, filled below

    mov     r14, [listfree]             ;names of the first directory
    mov     rdi, pathA
    mov     rsi, r14
    call    read_dir_names
    mov     [rsp + 8], rax
    lea     rcx, [r14 + rax * 8]
    mov     [listfree], rcx
    mov     r15, rcx                    ;names of the second directory
    mov     rdi, pathB
    mov     rsi, r15
    call    read_dir_names
    mov     [rsp], rax
    lea     rcx, [r15 + rax * 8]
    mov     [listfree], rcx

    mov     rdi, r14
    mov     rsi, [rsp + 8]
    call    sort_names
    mov     rdi, r15
    mov     rsi, [rsp]
    call    sort_names

    xor     r12, r12                    ;cursor into the first listing
    xor     r13, r13                    ;cursor into the second
.merge:
    cmp     r12, [rsp + 8]
    jge     .restB
    cmp     r13, [rsp]
    jge     .restA
    mov     rdi, [r14 + r12 * 8]
    mov     rsi, [r15 + r13 * 8]
    call    strcmp_z
    cmp     rax, 0
    jl      .onlyA
    jg      .onlyB
    mov     rsi, [r14 + r12 * 8]
    call    both_sides
    inc     r12
    inc     r13
    jmp     .merge
.onlyA:
    mov     rdi, pathA
    mov     rsi, [r14 + r12 * 8]
    call    report_only
    inc     r12
    jmp     .merge
.onlyB:
    mov     rdi, pathB
    mov     rsi, [r15 + r13 * 8]
    call    report_only
    inc     r13
    jmp     .merge
.restA:
    cmp     r12, [rsp + 8]
    jge     .done
    mov     rdi, pathA
    mov     rsi, [r14 + r12 * 8]
    call    report_only
    inc     r12
    jmp     .restA
.restB:
    cmp     r13, [rsp]
    jge     .restA
    mov     rdi, pathB
    mov     rsi, [r15 + r13 * 8]
    call    report_only
    inc     r13
    jmp     .restB
.done:
    pop     rax                         ;count B
    pop     rax                         ;count A
    pop     rax
    mov     [pathBlen], rax
    mov     byte [pathB + rax], 0
    pop     rax
    mov     [pathAlen], rax
    mov     byte [pathA + rax], 0
    pop     rax
    mov     [listfree], rax
    pop     rax
    mov     [namefree], rax
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; both_sides: compare the name at rsi under both directories, then put the
; two paths back the way they were.
both_sides:
    push    rbx
    push    r12
    push    r13
    mov     rbx, rsi
    mov     r12, [pathAlen]
    mov     r13, [pathBlen]
    mov     rdi, pathA
    mov     rsi, rbx
    mov     rdx, pathAlen
    call    path_push
    mov     rdi, pathB
    mov     rsi, rbx
    mov     rdx, pathBlen
    call    path_push
    mov     byte [in_dir], 1
    call    compare_paths
    mov     [pathAlen], r12
    mov     byte [pathA + r12], 0
    mov     [pathBlen], r13
    mov     byte [pathB + r13], 0
    pop     r13
    pop     r12
    pop     rbx
    ret

; report_only: a name that exists under rdi but not under the other side.
report_only:
    push    rbx
    push    r12
    mov     rbx, rdi
    mov     r12, rsi
    or      byte [status], 1
    mov     rsi, s_onlyin
    call    put_str
    mov     rsi, rbx
    call    put_str
    mov     rsi, s_onlysep
    call    put_str
    mov     rsi, r12
    call    put_str
    mov     al, WHITESPACE_NL
    call    put_char
    pop     r12
    pop     rbx
    ret

; read_dir_names: collect the entries of the directory at rdi into the array
; at rsi, skipping "." and "..". rax is the count.
read_dir_names:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    mov     r15, rsi
    xor     r14, r14
    push    rdi
    mov     rax, SYS_OPEN
    mov     rsi, O_RDONLY
    xor     rdx, rdx
    syscall
    test    rax, rax
    js      .unopened
    mov     r13, rax
.batch:
    mov     rax, SYS_GETDENTS64
    mov     rdi, r13
    mov     rsi, dirbuf
    mov     rdx, DIRCAP
    syscall
    test    rax, rax
    jz      .close
    js      .unread
    mov     r12, rax
    xor     rbx, rbx
.entry:
    cmp     rbx, r12
    jge     .batch
    lea     rdi, [dirbuf + rbx]
    movzx   rax, word [rdi + dirent64.d_reclen]
    add     rbx, rax
    lea     rsi, [rdi + dirent64.d_name]
    cmp     byte [rsi], '.'
    jne     .keep
    cmp     byte [rsi + 1], 0
    je      .entry
    cmp     byte [rsi + 1], '.'
    jne     .keep
    cmp     byte [rsi + 2], 0
    je      .entry
.keep:
    lea     rax, [r15 + r14 * 8 + 8]
    mov     rcx, listarena + LISTARENA
    cmp     rax, rcx
    jae     no_memory
    call    intern_name                 ;-> rax
    mov     [r15 + r14 * 8], rax
    inc     r14
    jmp     .entry
.unread:
    mov     [errno], rax
    mov     rdi, [rsp]
    call    warn_missing
    or      byte [status], 2
.close:
    mov     rax, SYS_CLOSE
    mov     rdi, r13
    syscall
    jmp     .out
.unopened:
    mov     [errno], rax
    mov     rdi, [rsp]
    call    warn_missing
    or      byte [status], 2
.out:
    pop     rdi
    mov     rax, r14
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; intern_name: copy the name at rsi into the arena. rax is its address.
intern_name:
    mov     rdi, [namefree]
    mov     rax, rdi
    xor     rcx, rcx
.copy:
    lea     rdx, [rdi + rcx]
    mov     r8, namearena + NAMEARENA - 1
    cmp     rdx, r8
    jae     no_memory
    mov     dl, [rsi + rcx]
    mov     [rdi + rcx], dl
    test    dl, dl
    jz      .done
    inc     rcx
    jmp     .copy
.done:
    lea     rdx, [rdi + rcx + 1]
    mov     [namefree], rdx
    ret

; sort_names: insertion sort of the rsi pointers at rdi, by name.
sort_names:
    push    rbx
    push    r12
    push    r13
    push    r14
    mov     r12, rdi
    mov     r13, rsi
    mov     rbx, 1
.outer:
    cmp     rbx, r13
    jge     .out
    mov     r14, [r12 + rbx * 8]
    mov     rcx, rbx
.inner:
    test    rcx, rcx
    jz      .place
    mov     rdi, [r12 + rcx * 8 - 8]
    mov     rsi, r14
    push    rcx
    call    strcmp_z
    pop     rcx
    cmp     rax, 0
    jle     .place
    mov     rax, [r12 + rcx * 8 - 8]
    mov     [r12 + rcx * 8], rax
    dec     rcx
    jmp     .inner
.place:
    mov     [r12 + rcx * 8], r14
    inc     rbx
    jmp     .outer
.out:
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; path_push: append "/" and the name at rsi to the buffer at rdi, whose
; length lives at rdx.
path_push:
    push    rbx
    mov     rbx, rdx
    mov     rcx, [rbx]
    cmp     rcx, 0
    je      .name
    cmp     byte [rdi + rcx - 1], '/'
    je      .name
    mov     byte [rdi + rcx], '/'
    inc     rcx
.name:
    mov     al, [rsi]
    test    al, al
    jz      .done
    cmp     rcx, PATHCAP - 2
    jae     .done
    mov     [rdi + rcx], al
    inc     rcx
    inc     rsi
    jmp     .name
.done:
    mov     byte [rdi + rcx], 0
    mov     [rbx], rcx
    pop     rbx
    ret

set_pathA:
    mov     rsi, rdi
    mov     rdi, pathA
    mov     rdx, pathAlen
    jmp     set_path
set_pathB:
    mov     rsi, rdi
    mov     rdi, pathB
    mov     rdx, pathBlen
set_path:
    xor     rcx, rcx
.copy:
    mov     al, [rsi + rcx]
    test    al, al
    jz      .done
    cmp     rcx, PATHCAP - 2
    jae     .done
    mov     [rdi + rcx], al
    inc     rcx
    jmp     .copy
.done:
    mov     byte [rdi + rcx], 0
    mov     [rdx], rcx
    ret

; ---------------------------------------------------------------------------
; A small basic regular expression matcher, used only by
; --show-function-line. Literals, '.', bracket expressions, '*', '^' and '$'
; are enough to pick out a function header.
; ---------------------------------------------------------------------------
compile_regex:
    mov     qword [nelem], 0
    mov     qword [nclass], 0
    cmp     byte [rsi], '^'
    jne     .scan
    mov     al, T_BOL
    xor     ah, ah
    call    push_elem
    inc     rsi
.scan:
    movzx   eax, byte [rsi]
    test    al, al
    jz      .out
    cmp     al, '\'
    je      .escape
    cmp     al, '.'
    je      .any
    cmp     al, '['
    je      .bracket
    cmp     al, '$'
    jne     .literal
    cmp     byte [rsi + 1], 0
    jne     .literal
    mov     al, T_EOL
    xor     ah, ah
    call    push_elem
    inc     rsi
    jmp     .scan
.literal:
    mov     ah, al
    mov     al, T_LIT
    call    push_elem
    inc     rsi
    jmp     .star
.any:
    mov     al, T_ANY
    xor     ah, ah
    call    push_elem
    inc     rsi
    jmp     .star
.escape:
    inc     rsi
    movzx   eax, byte [rsi]
    test    al, al
    jz      .out
    mov     ah, al
    mov     al, T_LIT
    call    push_elem
    inc     rsi
    jmp     .star
.bracket:
    call    push_class
.star:
    cmp     byte [rsi], '*'
    jne     .scan
    mov     rcx, [nelem]
    dec     rcx
    mov     byte [e_star + rcx], 1
    inc     rsi
    jmp     .scan
.out:
    ret

push_elem:
    mov     rcx, [nelem]
    cmp     rcx, MAXELEM
    jae     .out
    mov     [e_type + rcx], al
    mov     [e_ch + rcx], ah
    mov     byte [e_star + rcx], 0
    mov     byte [e_cls + rcx], 0
    inc     rcx
    mov     [nelem], rcx
.out:
    ret

push_class:
    push    rbx
    mov     rbx, [nclass]
    cmp     rbx, MAXCLASS
    jae     .out
    imul    rdi, rbx, 32
    add     rdi, classes
    xor     rcx, rcx
.clear:
    mov     byte [rdi + rcx], 0
    inc     rcx
    cmp     rcx, 32
    jb      .clear
    inc     rsi
    xor     r8, r8
    cmp     byte [rsi], '^'
    jne     .items
    mov     r8, 1
    inc     rsi
.items:
    xor     r9, r9
.item:
    movzx   eax, byte [rsi]
    test    al, al
    jz      .finish
    cmp     al, ']'
    jne     .member
    test    r9, r9
    jnz     .close
.member:
    mov     r9, 1
    cmp     byte [rsi + 1], '-'
    jne     .single
    movzx   ecx, byte [rsi + 2]
    test    cl, cl
    jz      .single
    cmp     cl, ']'
    je      .single
    movzx   edx, byte [rsi]
.range:
    mov     rax, rdx
    call    class_set
    cmp     rdx, rcx
    jae     .rangedone
    inc     rdx
    jmp     .range
.rangedone:
    add     rsi, 3
    jmp     .item
.single:
    movzx   eax, byte [rsi]
    call    class_set
    inc     rsi
    jmp     .item
.close:
    inc     rsi
.finish:
    test    r8, r8
    jz      .store
    imul    rdi, rbx, 32
    add     rdi, classes
    xor     rcx, rcx
.invert:
    not     byte [rdi + rcx]
    inc     rcx
    cmp     rcx, 32
    jb      .invert
.store:
    mov     al, T_CLASS
    xor     ah, ah
    call    push_elem
    mov     rcx, [nelem]
    dec     rcx
    mov     [e_cls + rcx], bl
    inc     qword [nclass]
.out:
    pop     rbx
    ret

class_set:
    push    rcx
    push    rdx
    push    rdi
    movzx   eax, al
    imul    rdi, rbx, 32
    add     rdi, classes
    mov     rcx, rax
    shr     rcx, 3
    add     rdi, rcx
    mov     rcx, rax
    and     rcx, 7
    mov     dl, 1
    shl     dl, cl
    or      [rdi], dl
    pop     rdi
    pop     rdx
    pop     rcx
    ret

; regex_search: does the pattern match anywhere in the subject? al = 1/0.
regex_search:
    push    rbx
    xor     rbx, rbx
.start:
    cmp     rbx, [rx_len]
    ja      .no
    xor     rdi, rdi
    mov     rsi, rbx
    call    rx_match
    test    al, al
    jnz     .yes
    inc     rbx
    jmp     .start
.yes:
    mov     al, 1
    pop     rbx
    ret
.no:
    xor     al, al
    pop     rbx
    ret

; rx_match: element rdi against the subject from rsi.
rx_match:
    push    r12
    push    r13
    push    r14
    mov     r12, rdi
    mov     r13, rsi
    cmp     r12, [nelem]
    jb      .element
    mov     al, 1
    jmp     .out
.element:
    movzx   eax, byte [e_type + r12]
    cmp     al, T_BOL
    je      .bol
    cmp     al, T_EOL
    je      .eol
    cmp     byte [e_star + r12], 0
    jne     .star
    cmp     r13, [rx_len]
    jae     .fail
    mov     rdi, r12
    mov     rsi, r13
    call    rx_elem
    test    al, al
    jz      .fail
    lea     rdi, [r12 + 1]
    lea     rsi, [r13 + 1]
    call    rx_match
    jmp     .out
.star:
    xor     r14, r14
.grow:
    lea     rax, [r13 + r14]
    cmp     rax, [rx_len]
    jae     .shrink
    mov     rdi, r12
    lea     rsi, [r13 + r14]
    call    rx_elem
    test    al, al
    jz      .shrink
    inc     r14
    jmp     .grow
.shrink:
    lea     rdi, [r12 + 1]
    lea     rsi, [r13 + r14]
    call    rx_match
    test    al, al
    jnz     .out
    test    r14, r14
    jz      .fail
    dec     r14
    jmp     .shrink
.bol:
    test    r13, r13
    jnz     .fail
    lea     rdi, [r12 + 1]
    mov     rsi, r13
    call    rx_match
    jmp     .out
.eol:
    cmp     r13, [rx_len]
    jne     .fail
    lea     rdi, [r12 + 1]
    mov     rsi, r13
    call    rx_match
    jmp     .out
.fail:
    xor     al, al
.out:
    pop     r14
    pop     r13
    pop     r12
    ret

rx_elem:
    mov     r8, [rx_subj]
    movzx   ecx, byte [r8 + rsi]
    movzx   eax, byte [e_type + rdi]
    cmp     al, T_ANY
    je      .yes
    cmp     al, T_CLASS
    je      .class
    cmp     al, T_LIT
    jne     .no
    cmp     cl, [e_ch + rdi]
    je      .yes
    jmp     .no
.class:
    movzx   r9d, byte [e_cls + rdi]
    imul    r9, r9, 32
    add     r9, classes
    mov     rax, rcx
    shr     rax, 3
    add     r9, rax
    and     rcx, 7
    mov     al, [r9]
    shr     al, cl
    and     al, 1
    ret
.yes:
    mov     al, 1
    ret
.no:
    xor     al, al
    ret

; ---------------------------------------------------------------------------
; Output helpers.
; ---------------------------------------------------------------------------
out_lineA:
    mov     rsi, sideA
    jmp     out_line
out_lineB:
    mov     rsi, sideB
out_line:
    push    rbx
    push    r12
    mov     rbx, rdi
    mov     r12, rsi
    call    out_text
    inc     rbx
    cmp     rbx, [r12 + side.lines]
    jne     .newline
    cmp     byte [r12 + side.nonl], 0
    je      .newline
    cmp     byte [have_fmt], 0
    jne     .out
    mov     rsi, s_nonl
    call    put_str
    jmp     .out
.newline:
    mov     al, WHITESPACE_NL
    call    put_char
.out:
    pop     r12
    pop     rbx
    ret

out_lineA_nonl:
    mov     rsi, sideA
    jmp     out_text
out_lineB_nonl:
    mov     rsi, sideB
; out_text: line rdi of the side rsi without its newline
out_text:
    mov     rdx, [rsi + side.lens]
    mov     rdx, [rdx + rdi * 8]
    mov     rsi, [rsi + side.offs]
    mov     rsi, [rsi + rdi * 8]
    jmp     put_bytes

put_char:
    push    rcx
    mov     rcx, [outlen]
    mov     [outbuf + rcx], al
    inc     rcx
    mov     [outlen], rcx
    cmp     rcx, OUTHIGH
    jb      .out
    call    put_flush
.out:
    pop     rcx
    ret

put_bytes:
    push    rbx
    push    r12
    push    r13
    mov     r12, rsi
    mov     r13, rdx
    xor     rbx, rbx
.copy:
    cmp     rbx, r13
    jae     .out
    mov     al, [r12 + rbx]
    call    put_char
    inc     rbx
    jmp     .copy
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret

put_str:
    push    rbx
    mov     rbx, rsi
.copy:
    mov     al, [rbx]
    test    al, al
    jz      .out
    call    put_char
    inc     rbx
    jmp     .copy
.out:
    pop     rbx
    ret

put_num:
    push    rbx
    mov     rdi, numbuf
    call    u64_to_dec
    mov     rdx, rdi
    mov     rsi, numbuf
    sub     rdx, rsi
    call    put_bytes
    pop     rbx
    ret

put_flush:
    push    rdi
    push    rsi
    push    rdx
    push    rcx
    mov     rdx, [outlen]
    test    rdx, rdx
    jz      .out
    mov     rsi, outbuf
.write:
    mov     rax, SYS_WRITE
    mov     rdi, STDOUT_FILENO
    syscall
    cmp     rax, -EINTR
    je      .write
    test    rax, rax
    js      .failed
    add     rsi, rax
    sub     rdx, rax
    jnz     .write
    mov     qword [outlen], 0
.out:
    pop     rcx
    pop     rdx
    pop     rsi
    pop     rdi
    ret
.failed:
    mov     rdi, .stdout
    call    warn_errno
    exit    2
.stdout:
    db "standard output", 0

u64_to_dec:
    push    rbx
    mov     rbx, rdi
    mov     rcx, 10
    xor     r8, r8
.split:
    xor     rdx, rdx
    div     rcx
    add     dl, '0'
    push    rdx
    inc     r8
    test    rax, rax
    jnz     .split
.emit:
    pop     rdx
    mov     [rbx], dl
    inc     rbx
    dec     r8
    jnz     .emit
    mov     rdi, rbx
    pop     rbx
    ret

same_str:
    push    rdi
    push    rsi
.scan:
    mov     al, [rdi]
    cmp     al, [rsi]
    jne     .no
    test    al, al
    jz      .yes
    inc     rdi
    inc     rsi
    jmp     .scan
.yes:
    mov     al, 1
    pop     rsi
    pop     rdi
    ret
.no:
    xor     al, al
    pop     rsi
    pop     rdi
    ret

strcmp_z:
    push    rdi
    push    rsi
.scan:
    movzx   eax, byte [rdi]
    movzx   ecx, byte [rsi]
    cmp     al, cl
    jne     .differ
    test    al, al
    jz      .same
    inc     rdi
    inc     rsi
    jmp     .scan
.differ:
    cmp     al, cl
    jb      .less
    mov     rax, 1
    pop     rsi
    pop     rdi
    ret
.less:
    mov     rax, -1
    pop     rsi
    pop     rdi
    ret
.same:
    xor     rax, rax
    pop     rsi
    pop     rdi
    ret

strlen_z:
    xor     rax, rax
.scan:
    cmp     byte [rdi + rax], 0
    je      .out
    inc     rax
    jmp     .scan
.out:
    ret

atou:
    xor     rax, rax
.scan:
    movzx   rcx, byte [rdi]
    sub     cl, '0'
    cmp     cl, 9
    ja      .out
    imul    rax, rax, 10
    add     rax, rcx
    inc     rdi
    jmp     .scan
.out:
    ret
