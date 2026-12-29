; src/grep.asm -- grep(1): show lines matching a regular expression.
; Usage: grep [-abcEFHhIiLlnoqRrsvwxZz] [-ABC NUM] [-m MAX] [-e REGEX]...
;             [-f FILE]... [--color[=WHEN]] [--exclude-dir=PATTERN] [FILE]...
;
; Patterns come in two kinds. Most of what people search for is a plain
; string, perhaps with a dot, an anchor, or a backslashed character in it,
; and those are matched directly: they are filed under their first literal
; character and, within each of those, tried longest first, so a search with
; ten thousand patterns costs about the same as a search with one.
;
; A pattern that needs more than that -- a bracket expression, a repeat, a
; group, an alternation -- is compiled into a tree and matched by trying
; every way it could fit and keeping the longest, since POSIX asks for the
; longest match rather than the first one found.
;
; A line is matched over and over from where the last match ended, which is
; what -o needs to show every match, what --color needs to highlight them,
; and what -c must not count twice.

    %include "include/sysdefs.inc"
    %include "include/slurp.inc"

    %define SYS_LSEEK_ID 8
    %define SYS_GETDENTS_ID 217
    %define SYS_LSTAT_ID 6
    %define SYS_FSTAT_ID 5
    %define SYS_OPENAT_ID 257

    %define O_NONBLOCK_FLAG 0x800
    %define O_NOCTTY_FLAG 0x100
    %define O_DIRECTORY_FLAG 0x10000

    %define ST_MODE_OFF 24
    %define S_IFMT 0xF000
    %define S_IFDIR 0x4000
    %define S_IFLNK 0xA000

    %define MAXPATS (1 << 22)
    %define PATTEXT (1 << 28)
    %define MAXFILES (1 << 20)          ;the kernel does not pass this many
    %define LINECAP 65536               ;to begin with; it grows
    %define OUTCAP 262144
    %define MAXNODES (1 << 20)
    %define MAXSTATES (1 << 20)
    %define MAXCONTS 262144
    %define MAXCLASS 65536
    %define MAXALTS 65536
    %define MAXBRANCH 1024
    %define BIGSTACK (1 << 28)
    %define MAXGROUPS 10
    %define MAXDEPTH 128
    %define WALKMAX 2050                ;a path cannot name more levels
    %define PATHCAP 4096
    %define DIRCAP 32768
    %define READCAP 262144


; a node of a compiled pattern
    %define N_CHAR 0
    %define N_ANY 1
    %define N_CLASS 2
    %define N_BOL 3
    %define N_EOL 4
    %define N_GSTART 5
    %define N_GEND 6
    %define N_BACKREF 7
    %define N_ALT 8
    %define N_REP 9
    %define N_SPLIT 10                  ;these two only in states
    %define N_MATCH 11

    %define ND_TYPE 0
    %define ND_A 8
    %define ND_B 16
    %define ND_C 24
    %define ND_NEXT 32
    %define ND_SIZE 40

; a state of the machine made from the nodes
    %define SF_TYPE 0
    %define SF_A 8
    %define SF_NEXT 16
    %define SF_OTHER 24                 ;for N_SPLIT
    %define SF_SIZE 32

; a continuation: what is left to do once the piece being matched is done
    %define CT_KIND 0
    %define CT_NODE 8
    %define CT_COUNT 16
    %define CT_START 24
    %define CT_PARENT 32
    %define CT_SIZE 40

section .bss
    pat_ptr     resq MAXPATS
    pat_len     resq MAXPATS
    pat_next    resq MAXPATS
    patcount    resq 1
    pattext     resb PATTEXT
    pattextlen  resq 1
    bucket      resq 256

    regexes     resq MAXPATS            ;the compiled patterns
    regexcount  resq 1
    rx_entry    resd MAXPATS            ;the first state, or 0 when there are none
    rx_first    resq MAXPATS            ;256 bytes: can a match begin with it?
    rx_rc       resq MAXPATS            ;whether each still has a live match
    rx_so       resq MAXPATS
    rx_eo       resq MAXPATS

    nodes       resb MAXNODES * ND_SIZE
    nodecount   resq 1
    classes     resb MAXCLASS * 32      ;a bitmap for each bracket expression
    classcount  resq 1
    conts       resb MAXCONTS * CT_SIZE
    small_ptr   resq 1
    small_left  resq 1
    bigstack    resq 1                  ;for patterns with back references

    states      resb MAXSTATES * SF_SIZE
    statecount  resq 1
    states_full resb 1                  ;1 when a pattern cannot be done so
    st_gen      resq MAXSTATES          ;the step in which a state was reached
    st_slot     resd MAXSTATES          ;and where in the list it stands
    step        resq 1
    lists       resq MAXSTATES * 4      ;two: a state and where the match began
    fold        resb 256                ;the byte that each one is compared as
    conttop     resq 1
    altlist     resq MAXALTS
    altcount    resq 1

    cap_s       resq MAXGROUPS
    cap_e       resq MAXGROUPS
    best_s      resq MAXGROUPS
    best_e      resq MAXGROUPS
    best_end    resq 1
    have_best   resq 1
    m_text      resq 1
    m_len       resq 1
    m_notbol    resq 1
    m_start     resq 1
    groupcount  resq 1

    files       resq MAXFILES
    filecount   resq 1
    excl_dir    resq MAXFILES
    excl_dircnt resq 1
    excl_pat    resq MAXFILES
    excl_patcnt resq 1
    incl_pat    resq MAXFILES
    incl_patcnt resq 1

    linebuf     resq 1                  ;the line and the size of its mapping
    linecap     resq 1
    linelen     resq 1
    outbuf      resb OUTCAP
    outlen      resq 1
    readbuf     resb READCAP
    readpos     resq 1
    readend     resq 1
    readfd      resq 1
    readeof     resq 1
    readerr     resq 1

; lines held back for -B, each after its length and where it starts in the file
    ctxbuf      resq 1
    ctxcap      resq 1
    ctx_head    resq 1                  ;offset of the first
    ctx_tail    resq 1                  ;and of the end

    pathbuf     resb PATHCAP
    pathlen     resq 1
    stbuf       resb 160
    numbuf      resb 32

    opt_A       resq 1
    opt_B       resq 1
    opt_C       resq 1
    opt_m       resq 1
    have_A      resb 1
    have_B      resb 1
    have_C      resb 1
    have_m      resb 1
    opt_a       resb 1
    opt_b       resb 1
    opt_c       resb 1
    opt_E       resb 1
    opt_F       resb 1
    opt_H       resb 1
    opt_h       resb 1
    opt_I       resb 1
    opt_i       resb 1
    opt_L       resb 1
    opt_l       resb 1
    opt_n       resb 1
    opt_o       resb 1
    opt_q       resb 1
    opt_r       resb 1
    opt_R       resb 1
    opt_s       resb 1
    opt_v       resb 1
    opt_w       resb 1
    opt_x       resb 1
    opt_z       resb 1
    opt_Z       resb 1
    opt_color   resb 1
    color_arg   resq 1
    have_e      resb 1
    have_f      resb 1
    delim       resb 1
    found       resq 1
    tried       resq 1
    exitcode    resq 1
    curname     resq 1
    is_binary   resq 1
    barspending resq 1

    g_line      resq 1
    g_ulen      resq 1
    g_start     resq 1
    g_so        resq 1
    g_eo        resq 1
    g_mso       resq 1
    g_meo       resq 1
    g_rc        resq 1
    g_move      resq 1
    g_matched   resq 1
    g_dash      resb 1
    g_lcount    resq 1
    g_mcount    resq 1
    g_offset    resq 1
    g_after     resq 1
    g_before    resq 1
    g_new       resq 1
    g_rawlen    resq 1
    dirbufs     resb WALKMAX * DIRCAP
    walkdepth   resq 1
    rx_mso      resq 1
    rx_meo      resq 1
    rx_p        resq 1
    rx_group    resq 1
    rx_atstart  resq 1

section .data
    l_linebuf   db "line-buffered", 0
    l_color     db "color", 0
    l_excldir   db "exclude-dir", 0
    l_exclude   db "exclude", 0
    l_include   db "include", 0
    l_byteoff   db "byte-offset", 0
    l_nofile    db "no-filename", 0
    l_onlymatch db "only-matching", 0
    l_count     db "count", 0
    l_without   db "files-without-match", 0
    l_with      db "files-with-matches", 0
    l_quiet     db "quiet", 0
    l_silent    db "silent", 0
    s_auto      db "auto", 0
    s_stdin     db "(standard input)", 0
    s_dot       db ".", 0
    s_dash      db "-", 0
    s_bars      db "--", 10
    s_binary1   db "Binary file "
    s_binary1_l equ $ - s_binary1
    s_binary2   db " matches", 10
    s_binary2_l equ $ - s_binary2

    cls_alpha   db "alpha", 0
    cls_digit   db "digit", 0
    cls_alnum   db "alnum", 0
    cls_upper   db "upper", 0
    cls_lower   db "lower", 0
    cls_space   db "space", 0
    cls_blank   db "blank", 0
    cls_punct   db "punct", 0
    cls_print   db "print", 0
    cls_graph   db "graph", 0
    cls_cntrl   db "cntrl", 0
    cls_xdigit  db "xdigit", 0

    c_purple    db 27, "[35m", 0
    c_cyan      db 27, "[36m", 0
    c_red       db 27, "[1;31m", 0
    c_green     db 27, "[32m", 0
    c_grey      db 27, "[m", 0
    c_empty     db 0

    e_usage     db "usage: grep [-abcEFHhIiLlnoqrsvwxZz] [-ABC NUM] [-m MAX] [-e REGEX]... [-f REGFILE]... [FILE]...", 10
    e_usage_len equ $ - e_usage
    e_prefix    db "grep: "
    e_prefix_l  equ $ - e_prefix
    e_noregex   db "grep: no REGEX", 10
    e_noregex_l equ $ - e_noregex
    e_write     db "grep: write error", 10
    e_write_l   equ $ - e_write
    e_toolarge  db "grep: the pattern is too large, or the line too long for it", 10
    e_toolarge_l equ $ - e_toolarge
    e_badregex  db "grep: bad regular expression", 10
    e_badregex_l equ $ - e_badregex
    e_nofile    db ": No such file or directory", 10
    e_nofile_l  equ $ - e_nofile

section .text
global _start

_start:
    mov     r14, [rsp]                  ;argc
    lea     r15, [rsp + 8]              ;argv
    mov     qword [exitcode], 2
    mov     byte [delim], WHITESPACE_NL
    mov     r12, 1
.arg:
    cmp     r12, r14
    jae     .parsed
    mov     rbx, [r15 + r12 * 8]
    cmp     byte [rbx], '-'
    jne     .operand
    cmp     byte [rbx + 1], 0
    je      .operand
    cmp     byte [rbx + 1], '-'
    je      .longopt
    lea     rbx, [rbx + 1]
.flag:
    movzx   eax, byte [rbx]
    test    al, al
    jz      .nextarg
    inc     rbx
    cmp     al, 'a'
    je      .f_a
    cmp     al, 'b'
    je      .f_b
    cmp     al, 'c'
    je      .f_c
    cmp     al, 'E'
    je      .f_E
    cmp     al, 'F'
    je      .f_F
    cmp     al, 'H'
    je      .f_H
    cmp     al, 'h'
    je      .f_h
    cmp     al, 'I'
    je      .f_I
    cmp     al, 'i'
    je      .f_i
    cmp     al, 'L'
    je      .f_L
    cmp     al, 'l'
    je      .f_l
    cmp     al, 'n'
    je      .f_n
    cmp     al, 'o'
    je      .f_o
    cmp     al, 'q'
    je      .f_q
    cmp     al, 'r'
    je      .f_r
    cmp     al, 'R'
    je      .f_R
    cmp     al, 's'
    je      .f_s
    cmp     al, 'v'
    je      .f_v
    cmp     al, 'w'
    je      .f_w
    cmp     al, 'x'
    je      .f_x
    cmp     al, 'z'
    je      .f_z
    cmp     al, 'Z'
    je      .f_Z
    cmp     al, 'e'
    je      .f_e
    cmp     al, 'f'
    je      .f_f
    cmp     al, 'A'
    je      .f_A
    cmp     al, 'B'
    je      .f_B
    cmp     al, 'C'
    je      .f_C
    cmp     al, 'm'
    je      .f_m
    cmp     al, 'S'
    je      .f_S
    cmp     al, 'M'
    je      .f_M
    jmp     usage_error
.f_a:
    mov     byte [opt_a], 1
    jmp     .flag
.f_b:
    mov     byte [opt_b], 1
    jmp     .flag
.f_c:
    mov     byte [opt_c], 1
    jmp     .flag
.f_E:
    mov     byte [opt_E], 1
    jmp     .flag
.f_F:
    mov     byte [opt_F], 1
    jmp     .flag
.f_H:
    mov     byte [opt_H], 1
    jmp     .flag
.f_h:
    mov     byte [opt_h], 1
    jmp     .flag
.f_I:
    mov     byte [opt_I], 1
    jmp     .flag
.f_i:
    mov     byte [opt_i], 1
    jmp     .flag
.f_L:
    mov     byte [opt_L], 1
    jmp     .flag
.f_l:
    mov     byte [opt_l], 1
    jmp     .flag
.f_n:
    mov     byte [opt_n], 1
    jmp     .flag
.f_o:
    mov     byte [opt_o], 1
    jmp     .flag
.f_q:
    mov     byte [opt_q], 1
    jmp     .flag
.f_r:
    mov     byte [opt_r], 1
    jmp     .flag
.f_R:
    mov     byte [opt_R], 1
    mov     byte [opt_r], 1
    jmp     .flag
.f_s:
    mov     byte [opt_s], 1
    jmp     .flag
.f_v:
    mov     byte [opt_v], 1
    jmp     .flag
.f_w:
    mov     byte [opt_w], 1
    jmp     .flag
.f_x:
    mov     byte [opt_x], 1
    jmp     .flag
.f_z:
    mov     byte [opt_z], 1
    jmp     .flag
.f_Z:
    mov     byte [opt_Z], 1
    jmp     .flag
.f_e:
    call    take_value
    mov     rdi, rax
    call    add_pattern_text
    mov     byte [have_e], 1
    jmp     .nextarg
.f_f:
    call    take_value
    mov     rdi, rax
    call    add_pattern_file
    mov     byte [have_f], 1
    jmp     .nextarg
.f_A:
    call    take_value
    mov     rdi, rax
    call    parse_number
    mov     [opt_A], rax
    mov     byte [have_A], 1
    jmp     .nextarg
.f_B:
    call    take_value
    mov     rdi, rax
    call    parse_number
    mov     [opt_B], rax
    mov     byte [have_B], 1
    jmp     .nextarg
.f_C:
    call    take_value
    mov     rdi, rax
    call    parse_number
    mov     [opt_C], rax
    mov     byte [have_C], 1
    jmp     .nextarg
.f_m:
    call    take_value
    mov     rdi, rax
    call    parse_number
    mov     [opt_m], rax
    mov     byte [have_m], 1
    jmp     .nextarg
.f_S:
    call    take_value
    mov     rcx, [excl_patcnt]
    mov     [excl_pat + rcx * 8], rax
    inc     qword [excl_patcnt]
    jmp     .nextarg
.f_M:
    call    take_value
    mov     rcx, [incl_patcnt]
    mov     [incl_pat + rcx * 8], rax
    inc     qword [incl_patcnt]
    jmp     .nextarg

.longopt:
    add     rbx, 2
    cmp     byte [rbx], 0
    je      .nextarg                    ;a bare -- ends the options
    mov     rdi, rbx
    mov     rsi, l_linebuf
    call    long_match
    test    al, al
    jnz     .nextarg
    mov     rdi, rbx
    mov     rsi, l_color
    call    long_match
    test    al, al
    jz      .l_excldir
    mov     byte [opt_color], 1
    mov     [color_arg], rdx
    jmp     .nextarg
.l_excldir:
    mov     rdi, rbx
    mov     rsi, l_excldir
    call    long_match
    test    al, al
    jz      .l_exclude
    call    long_value
    mov     rcx, [excl_dircnt]
    mov     [excl_dir + rcx * 8], rax
    inc     qword [excl_dircnt]
    jmp     .nextarg
.l_exclude:
    mov     rdi, rbx
    mov     rsi, l_exclude
    call    long_match
    test    al, al
    jz      .l_include
    call    long_value
    mov     rcx, [excl_patcnt]
    mov     [excl_pat + rcx * 8], rax
    inc     qword [excl_patcnt]
    jmp     .nextarg
.l_include:
    mov     rdi, rbx
    mov     rsi, l_include
    call    long_match
    test    al, al
    jz      .l_byteoff
    call    long_value
    mov     rcx, [incl_patcnt]
    mov     [incl_pat + rcx * 8], rax
    inc     qword [incl_patcnt]
    jmp     .nextarg
.l_byteoff:
    mov     rdi, rbx
    mov     rsi, l_byteoff
    call    long_match
    test    al, al
    jz      .l_nofile
    mov     byte [opt_b], 1
    jmp     .nextarg
.l_nofile:
    mov     rdi, rbx
    mov     rsi, l_nofile
    call    long_match
    test    al, al
    jz      .l_onlymatch
    mov     byte [opt_h], 1
    jmp     .nextarg
.l_onlymatch:
    mov     rdi, rbx
    mov     rsi, l_onlymatch
    call    long_match
    test    al, al
    jz      .l_count
    mov     byte [opt_o], 1
    jmp     .nextarg
.l_count:
    mov     rdi, rbx
    mov     rsi, l_count
    call    long_match
    test    al, al
    jz      .l_without
    mov     byte [opt_c], 1
    jmp     .nextarg
.l_without:
    mov     rdi, rbx
    mov     rsi, l_without
    call    long_match
    test    al, al
    jz      .l_with
    mov     byte [opt_L], 1
    jmp     .nextarg
.l_with:
    mov     rdi, rbx
    mov     rsi, l_with
    call    long_match
    test    al, al
    jz      .l_quiet
    mov     byte [opt_l], 1
    jmp     .nextarg
.l_quiet:
    mov     rdi, rbx
    mov     rsi, l_quiet
    call    long_match
    test    al, al
    jnz     .setquiet
    mov     rdi, rbx
    mov     rsi, l_silent
    call    long_match
    test    al, al
    jz      usage_error
.setquiet:
    mov     byte [opt_q], 1
    jmp     .nextarg

.operand:
    mov     rcx, [filecount]
    mov     [files + rcx * 8], rbx
    inc     qword [filecount]
.nextarg:
    inc     r12
    jmp     .arg

.parsed:
    call    run_grep
    mov     rdi, [exitcode]
    mov     rax, SYS_EXIT
    syscall

; take_value: the rest of this option bundle, or the argument after it.
take_value:
    cmp     byte [rbx], 0
    je      .separate
    mov     rax, rbx
    xor     rcx, rcx
.skip:
    cmp     byte [rbx], 0
    je      .out
    inc     rbx
    jmp     .skip
.separate:
    inc     r12
    cmp     r12, r14
    jae     usage_error
    mov     rax, [r15 + r12 * 8]
.out:
    ret

; long_match: does rdi start with the name rsi, ending there or at an equals
; sign? al says so, and rdx points past the equals sign when there is one.
long_match:
    xor     rcx, rcx
.byte:
    movzx   eax, byte [rsi + rcx]
    test    al, al
    jz      .ended
    cmp     al, [rdi + rcx]
    jne     .no
    inc     rcx
    jmp     .byte
.ended:
    movzx   eax, byte [rdi + rcx]
    test    al, al
    jz      .bare
    cmp     al, '='
    jne     .no
    lea     rdx, [rdi + rcx + 1]
    mov     al, 1
    ret
.bare:
    xor     rdx, rdx
    mov     al, 1
    ret
.no:
    xor     al, al
    ret

; long_value: the text after the equals sign, or the next argument.
long_value:
    test    rdx, rdx
    jnz     .have
    inc     r12
    cmp     r12, r14
    jae     usage_error
    mov     rdx, [r15 + r12 * 8]
.have:
    mov     rax, rdx
    ret

parse_number:
    xor     rax, rax
    xor     rcx, rcx
.digit:
    movzx   edx, byte [rdi + rcx]
    sub     dl, '0'
    cmp     dl, 9
    ja      .out
    imul    rax, rax, 10
    add     rax, rdx
    inc     rcx
    jmp     .digit
.out:
    ret

usage_error:
    call    out_flush
    write   STDERR_FILENO, e_usage, e_usage_len
    exit    2

; ---------------------------------------------------------------------------
; Collecting patterns. Both -e and -f split what they are given at newlines,
; so one -e can carry several patterns and an empty line in a -f file is a
; pattern that matches everything.
; ---------------------------------------------------------------------------

; add_pattern_text: the NUL terminated string at rdi, split at newlines.
add_pattern_text:
    push    rbx
    push    r12
    mov     rbx, rdi
    xor     r12, r12
.scan:
    movzx   eax, byte [rbx + r12]
    test    al, al
    jz      .last
    cmp     al, WHITESPACE_NL
    jne     .step
    lea     rdi, [rbx]
    mov     rsi, r12
    call    store_pattern
    lea     rbx, [rbx + r12 + 1]
    xor     r12, r12
    jmp     .scan
.step:
    inc     r12
    jmp     .scan
.last:
    mov     rdi, rbx
    mov     rsi, r12
    call    store_pattern
    pop     r12
    pop     rbx
    ret

; add_pattern_file: every line of a file is a pattern. An empty file adds
; nothing at all, which is what -f /dev/null means.
add_pattern_file:
    push    rbx
    push    r12
    push    r13
    mov     rax, SYS_OPEN
    mov     rsi, O_RDONLY
    xor     rdx, rdx
    syscall
    test    rax, rax
    js      .missing
    mov     r13, rax
    mov     rbx, pattext
    add     rbx, [pattextlen]
    mov     r12, rbx
.chunk:
    cmp     r12, pattext + PATTEXT - 65536
    ja      too_large
    mov     rax, SYS_READ
    mov     rdi, r13
    mov     rsi, r12
    mov     rdx, 65536
    syscall
    test    rax, rax
    jle     .done
    add     r12, rax
    jmp     .chunk
.done:
    mov     rax, SYS_CLOSE
    mov     rdi, r13
    syscall
    cmp     r12, rbx
    je      .out                        ;an empty file has no patterns at all
    cmp     byte [r12 - 1], WHITESPACE_NL
    jne     .terminate
    dec     r12
.terminate:
    mov     byte [r12], 0
    inc     r12
    sub     r12, pattext
    mov     [pattextlen], r12
    mov     rdi, rbx
    call    add_pattern_text
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret
.missing:
    call    out_flush
    write   STDERR_FILENO, e_usage, e_usage_len
    exit    2

; store_pattern: keep a copy of the rsi characters at rdi.
store_pattern:
    push    rbx
    push    r12
    push    r13
    mov     r12, rdi
    mov     r13, rsi
    mov     rbx, [pattextlen]
    lea     rdi, [pattext + rbx]
    mov     rsi, r12
    mov     rdx, r13
    call    copy_bytes
    lea     rax, [pattext + rbx]
    mov     byte [rax + r13], 0
    add     rbx, r13
    inc     rbx
    mov     [pattextlen], rbx
    mov     rcx, [patcount]
    cmp     rcx, MAXPATS
    jae     too_large
    mov     [pat_ptr + rcx * 8], rax
    mov     [pat_len + rcx * 8], r13
    mov     qword [pat_next + rcx * 8], -1
    inc     qword [patcount]
    pop     r13
    pop     r12
    pop     rbx
    ret

copy_bytes:
    test    rdx, rdx
    jz      .out
    mov     al, [rsi]
    mov     [rdi], al
    inc     rsi
    inc     rdi
    dec     rdx
    jmp     copy_bytes
.out:
    ret

    %include "src/grep/patterns.inc"
    %include "src/grep/compile.inc"
    %include "src/grep/match.inc"
    %include "src/grep/lines.inc"
    %include "src/grep/search.inc"
    %include "src/grep/run.inc"
    %include "src/grep/walk.inc"
    %include "src/grep/output.inc"
