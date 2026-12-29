; src/diff.asm -- diff(1): report the differences between two files.
; Usage: diff [OPTION...] FILE1 FILE2
; Formats:
;   -c, -C N   with 3 or N lines of context
;   -u, -U N   the same, with the lines of both files together
;   -e, -f     commands for ed, or in the order of the files
;   -n         commands for RCS
;   -y         both files side by side, -W COLUMNS wide (130)
;   -D NAME    both files in one, with #ifdef NAME
;   -q         only say that they differ
;   --old-line-format=FORMAT, --new-line-format, --unchanged-line-format
; What is compared:
;   -b, -Z, -w  ignore the amount of white space, that at the end, or all
;   -E, -i      ignore how tabs are expanded, and case
;   -B, -I RE   ignore changes that are just empty lines, or lines like RE
;   -a          compare binary files as text
;   --strip-trailing-cr  ignore a carriage return at the end of a line
; Directories:
;   -r         go into subdirectories
;   -N, -P     take a missing file as empty, or only one missing in the first
;   -x NAME    leave out names like this, -S NAME begins with this one
;   -s         tell when files are the same
;   --no-dereference  compare symbolic links, not what they stand for
; Output:
;   -p, -F RE  show the last line that looks like a function, or like RE
;   -L LABEL   use this in place of the name and the time
;   -t, -T     expand tabs, or put one in front of lines
;   --left-column, --suppress-common-lines  for -y
; -d, -H and --color are accepted, but change nothing. Most options have a long
; name, too.
;
; Files and lines can be of any size. See match_lines for how they are compared.
; When one operand is a directory, the file of the same name in it is taken.
;
; Exit status is 0 when the files match, 1 when they differ and 2 when diff
; could not do the comparison at all.

    %include "include/sysdefs.inc"

    %define PROG "diff"

    %include "include/util.inc"
    %include "include/slurp.inc"
    %include "include/permute.inc"
    %include "include/longopts.inc"
    %include "include/regex.inc"
    %include "include/glob.inc"
    %include "include/timezone.inc"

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

; formats
    %define F_NORMAL 0
    %define F_CONTEXT 1
    %define F_UNIFIED 2
    %define F_ED 3
    %define F_FORWARD 4
    %define F_RCS 5
    %define F_SIDES 6
    %define F_IFDEF 7
    %define F_LINES 8

    %define ST_MTIME 88
    %define ENOENT 2
    %define BINARY_LOOK 32768           ;a NUL up to here makes a file binary
    %define MAX_PATTERNS 1024
    %define SYS_CLOCK_GETTIME 228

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

    struc run                           ;lines that differ, one after the other
    .a          resq 1                  ;lines before it
    .b          resq 1
    .dels       resq 1                  ;how many it has
    .inss       resq 1
    .ignore     resq 1                  ;1 for one that -B or -I leaves out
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
    edits       resq 1                  ;the script, a byte for each line
    nruns       resq 1                  ;runs of changes in it
    runs        resq 1
    normal_at   resq 1                  ;free space for lines without spaces
    hunk_a      resq 1                  ;lines before the hunk, and in it
    hunk_b      resq 1
    hunk_na     resq 1
    hunk_nb     resq 1
    hunk_end    resq 1                  ;the run after it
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
    dirbuf      resb DIRCAP
    numbuf      resb 64
    nedits      resq 1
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
    funcs       resq 1                  ;how many programs for -F and -p
    func        resq MAX_PATTERNS
    ignores     resq 1                  ;how many programs for -I
    ignored     resq MAX_PATTERNS
    excludes    resq 1
    excluded    resq MAX_PATTERNS
    from_name   resq 1                  ;-S
    ifdef_name  resq 1
    columns     resq 1                  ;for -y
    half_width  resq 1
    second_at   resq 1
    given       resq 1                  ;copies of the arguments and where they
    given_at    resq 1                  ;were
    absentA     resb 1
    absentB     resb 1
    format      resb 1
    has_format  resb 1
    bad_format  resb 1
    opt_tabs    resb 1                  ;-t, -T
    opt_tab     resb 1
    opt_new     resb 1                  ;1 for -P, 2 for -N
    opt_same    resb 1
    opt_text    resb 1
    opt_space   resb 1                  ;1 for -Z, 2 for -b, 3 for -w
    opt_case    resb 1
    opt_expand  resb 1
    opt_blank   resb 1
    opt_left    resb 1
    opt_changes resb 1
    tz_ready    resb 1
    only_p      resb 1
    alignb 8
    operand1    resq 1
    operand2    resq 1
    status      resb 1
    opt_brief   resb 1
    opt_recurse resb 1
    opt_stripcr resb 1
    opt_nodrf   resb 1
    have_fmt    resb 1
    reported    resb 1

section .data
    optstring   db "aBbC:cD:dEeF:fHI:iL:NnPpqrS:sTtU:uW:wx:yZ"
    db 1, ":", 2, ":", 3, ":", 4, 5, 6, 7, 8, 11, ":", 14, 15, 16, 0
    longnames   db "label", 0, "L", "strip-trailing-cr", 0, 4, "no-dereference", 0, 5
    db "brief", 0, "q", "recursive", 0, "r", "unchanged-line-format", 0, 1
    db "old-line-format", 0, 2, "new-line-format", 0, 3
    db "show-function-line", 0, "F", "show-c-function", 0, "p", "text", 0, "a"
    db "ignore-space-change", 0, "b", "ignore-all-space", 0, "w"
    db "ignore-trailing-space", 0, "Z", "ignore-blank-lines", 0, "B"
    db "ignore-tab-expansion", 0, "E", "ignore-case", 0, "i"
    db "ignore-matching-lines", 0, "I", "new-file", 0, "N"
    db "unidirectional-new-file", 0, "P", "report-identical-files", 0, "s"
    db "ed", 0, "e", "forward-ed", 0, "f", "rcs", 0, "n", "side-by-side", 0, "y"
    db "width", 0, "W", "left-column", 0, 6, "suppress-common-lines", 0, 7
    db "exclude", 0, "x", "starting-file", 0, "S", "minimal", 0, "d"
    db "speed-large-files", 0, "H", "expand-tabs", 0, "t", "initial-tab", 0, "T"
    db "ifdef", 0, "D", "color", 0, 11, "normal", 0, 8, 0
; those with a value that can be left out, and what stands for them
    s_context   db "--context", 0
    s_unified   db "--unified", 0
    s_color     db "--color", 0
    s_no_same   db "--unchanged-line-format=", 0
    s_no_old    db "--old-line-format=", 0
    s_no_new    db "--new-line-format=", 0
    s_14        db "-", 14, 0
    s_15        db "-", 15, 0
    s_16        db "-", 16, 0
    s_empty     db 0
    s_c         db "-c", 0
    s_C         db "-C", 0
    s_u         db "-u", 0
    s_U         db "-U", 0
    s_d         db "-d", 0
    s_function  db "^[[:alpha:]$_]"
    s_function_len equ $ - s_function
    s_stars     db "***************", 0
    s_binary    db "Binary files ", 0
    s_identical db " are identical", 10, 0
    s_ifdef     db "#ifdef ", 0
    s_ifndef    db "#ifndef ", 0
    s_else      db "#else /* ", 0
    s_endif     db "#endif /* ", 0
    s_endif_not db "#endif /* ! ", 0
    s_comment   db " */", 10, 0
    s_dot       db "..", 10, ".", 10, "s/.//", 10, 0
    s_unended   db ": No newline at end of file", 10, 10, 0
    days        db "SunMonTueWedThuFriSat"
    months      db "JanFebMarAprMayJunJulAugSepOctNovDec"

    s_plain     db "%l", 10, 0
    s_dash      db "-", 0
    s_at        db "@@ -", 0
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
section .text
global _start

_start:
    mov     qword [ctxlines], 3
    mov     qword [columns], 130
    mov     qword [namefree], namearena
    mov     qword [listfree], listarena
    args_init
    call    keep_arguments
    call    optional_values
    mov     rdi, optstring
    mov     rsi, longnames
    xor     edx, edx
    mov     ecx, 2
    call    long_args
parse:
    mov     rdi, optstring
    call    getopt_any
    movzx   eax, al
    mov     rdi, [opt_arg]
    mov     rsi, .table
.find:
    mov     cl, [rsi]
    cmp     cl, al
    je      .found
    add     rsi, 9
    cmp     cl, 0xff
    jne     .find
    jmp     bad_usage
.found:
    jmp     [rsi + 1]

section .rodata
    %macro  option 2
    db %1
    dq %2
    %endmacro
.table:
    option  0, .operands
    option  "a", .text
    option  "B", .blank
    option  "b", .space
    option  "C", .context_lines
    option  "c", .context
    option  "D", .ifdef
    option  "d", parse
    option  "E", .expand
    option  "e", .ed
    option  "F", .function
    option  "f", .forward
    option  "H", parse
    option  "I", .ignore
    option  "i", .case
    option  "L", .label
    option  "N", .new
    option  "n", .rcs
    option  "P", .new_second
    option  "p", .c_function
    option  "q", .brief
    option  "r", .recurse
    option  "S", .from
    option  "s", .same
    option  "T", .tab
    option  "t", .tabs
    option  "U", .unified_lines
    option  "u", .unified
    option  "W", .width
    option  "w", .all_space
    option  "x", .exclude
    option  "y", .sides
    option  "Z", .end_space
    option  1, .line_same
    option  2, .line_old
    option  3, .line_new
    option  4, .strip_cr
    option  5, .no_dereference
    option  6, .left_column
    option  7, .suppress
    option  8, .normal
    option  11, parse
    option  14, .no_same
    option  15, .no_old
    option  16, .no_new
    db 0xff
section .text

.text:
    mov     byte [opt_text], 1
    jmp     parse
.blank:
    mov     byte [opt_blank], 1
    jmp     parse
.end_space:
    mov     al, 1
    jmp     .set_space
.space:
    mov     al, 2
    jmp     .set_space
.all_space:
    mov     al, 3
.set_space:                             ;the most of them counts
    cmp     al, [opt_space]
    jbe     parse
    mov     [opt_space], al
    jmp     parse
.expand:
    mov     byte [opt_expand], 1
    jmp     parse
.case:
    mov     byte [opt_case], 1
    jmp     parse
.strip_cr:
    mov     byte [opt_stripcr], 1
    jmp     parse
.no_dereference:
    mov     byte [opt_nodrf], 1
    jmp     parse
.new_second:
    or      byte [opt_new], 1
    jmp     parse
.new:
    or      byte [opt_new], 2
    jmp     parse
.brief:
    mov     byte [opt_brief], 1
    jmp     parse
.recurse:
    mov     byte [opt_recurse], 1
    jmp     parse
.same:
    mov     byte [opt_same], 1
    jmp     parse
.tab:
    mov     byte [opt_tab], 1
    jmp     parse
.tabs:
    mov     byte [opt_tabs], 1
    jmp     parse
.left_column:
    mov     byte [opt_left], 1
    jmp     parse
.suppress:
    mov     byte [opt_changes], 1
    jmp     parse
.from:
    mov     [from_name], rdi
    jmp     parse
.label:
    mov     rcx, [nlabels]
    cmp     rcx, 2
    jae     bad_usage
    mov     [labelA + rcx*8], rdi
    inc     qword [nlabels]
    jmp     parse
.width:
    call    .number
    test    rax, rax
    jz      .bad_number
    mov     [columns], rax
    jmp     parse
.number:
    call    parse_uint
    jc      .bad_number
    cmp     rax, 1 << 30                ;no file has more lines of any use
    jb      .number_ok
    mov     eax, 1 << 30
.number_ok:
    ret
.bad_number:
    die     2, "invalid number"
.context_lines:
    call    .number
    mov     [ctxlines], rax
.context:
    mov     al, F_CONTEXT
    jmp     .format
.unified_lines:
    call    .number
    mov     [ctxlines], rax
.unified:
    mov     al, F_UNIFIED
    jmp     .format
.ed:
    mov     al, F_ED
    jmp     .format
.forward:
    mov     al, F_FORWARD
    jmp     .format
.rcs:
    mov     al, F_RCS
    jmp     .format
.sides:
    mov     al, F_SIDES
    jmp     .format
.normal:
    mov     al, F_NORMAL
    jmp     .format
.ifdef:
    mov     [ifdef_name], rdi
    mov     al, F_IFDEF
.format:                                ;there can be only one
    cmp     byte [has_format], 0
    je      .set_format
    cmp     al, [format]
    je      .set_format
    die     2, "conflicting output style options"
.set_format:
    mov     [format], al
    mov     byte [has_format], 1
    jmp     parse
.no_same:
    mov     rdi, s_empty
.line_same:
    mov     [fmt_same], rdi
    jmp     .lines
.no_old:
    mov     rdi, s_empty
    jmp     .line_old
.no_new:
    mov     rdi, s_empty
    jmp     .line_new
.line_old:
    mov     [fmt_old], rdi
    jmp     .lines
.line_new:
    mov     [fmt_new], rdi
.lines:
    mov     byte [have_fmt], 1
    mov     al, F_LINES
    jmp     .format
.c_function:
    mov     byte [only_p], 1
    mov     rsi, s_function
    mov     edx, s_function_len
    jmp     .compile_function
.function:
    call    .length
.compile_function:
    call    .compile
    mov     rcx, [funcs]
    cmp     rcx, MAX_PATTERNS
    jae     bad_usage
    mov     [func + rcx*8], rax
    inc     qword [funcs]
    jmp     parse
.ignore:
    call    .length
    call    .compile
    mov     rcx, [ignores]
    cmp     rcx, MAX_PATTERNS
    jae     bad_usage
    mov     [ignored + rcx*8], rax
    inc     qword [ignores]
    jmp     parse
.exclude:
    mov     rcx, [excludes]
    cmp     rcx, MAX_PATTERNS
    jae     bad_usage
    mov     [excluded + rcx*8], rdi
    inc     qword [excludes]
    jmp     parse
.length:
    mov     rsi, rdi
    call    strlen_z
    mov     rdx, rax
    ret
.compile:
    xor     edi, edi
    call    rx_compile
    jc      .bad_expression
    ret
.bad_expression:
    mov     rdi, rsi
    push    rsi
    mov     rsi, util_prog
    call    err_str
    mov     rsi, util_colon
    call    err_str
    pop     rsi
    call    err_str
    mov     rsi, util_nl
    call    err_str
    mov     edi, 2
    jmp     finish_rdi

.operands:
    call    next_arg
    mov     [operand1], rax
    test    rax, rax
    jz      bad_usage
    call    next_arg
    mov     [operand2], rax
    test    rax, rax
    jz      bad_usage
    call    next_arg
    test    rax, rax
    jnz     bad_usage
    cmp     byte [has_format], 0        ;-p alone asks for context
    jne     ready
    cmp     byte [only_p], 0
    je      ready
    mov     byte [format], F_CONTEXT
    jmp     ready

bad_usage:
    usage   2, "diff [-cuefnyqabwBirNPstTp] [-C N] [-U N] [-D NAME] [-L LABEL] [-F RE] [-I RE] [-x NAME] FILE1 FILE2"

; keep_arguments: copy the arguments, as print_command shows them
keep_arguments:
    push    rbx
    push    r12
    mov     rdi, [opt_argc]
    lea     rdi, [rdi*8 + 8]
    push    rdi
    call    xalloc
    mov     [given], rax
    mov     rdi, [rsp]
    call    xalloc
    mov     [given_at], rax
    pop     rcx
    mov     rdi, rax
    mov     rsi, [opt_argv]
    rep     movsb
    xor     ebx, ebx
.measure:
    xor     r12d, r12d
    mov     rdx, [given_at]
.sum:
    mov     rsi, [rdx + rbx*8]
    test    rsi, rsi
    jz      .summed
    call    strlen_z
    lea     r12, [r12 + rax + 1]
    inc     rbx
    mov     rdx, [given_at]
    jmp     .sum
.summed:
    mov     rdi, r12
    call    xalloc
    mov     rdi, rax
    xor     ebx, ebx
.copy:
    mov     rdx, [given_at]
    mov     rsi, [rdx + rbx*8]
    test    rsi, rsi
    jz      .out
    mov     rdx, [given]
    mov     [rdx + rbx*8], rdi
    inc     rbx
.char:
    lodsb
    stosb
    test    al, al
    jnz     .char
    jmp     .copy
.out:
    pop     r12
    pop     rbx
    ret

; optional_values: change --context, --unified and --color to short options, as
; their value can be missing
optional_values:
    push    rbx
    mov     rbx, [opt_argv]
.next:
    add     rbx, 8
    mov     rdi, [rbx]
    test    rdi, rdi
    jz      .out
    cmp     word [rdi], "--"
    jne     .next
    cmp     byte [rdi + 2], 0
    je      .out
    mov     rsi, s_context
    mov     rdx, s_c
    mov     r8, s_C
    call    .try
    mov     rdi, [rbx]
    mov     rsi, s_unified
    mov     rdx, s_u
    mov     r8, s_U
    call    .try
    mov     rdi, [rbx]
    mov     rsi, s_color
    mov     rdx, s_d
    xor     r8d, r8d
    call    .try
    mov     rsi, s_no_same              ;those with nothing after the "="
    mov     rdx, s_14
    call    .empty
    mov     rsi, s_no_old
    mov     rdx, s_15
    call    .empty
    mov     rsi, s_no_new
    mov     rdx, s_16
    call    .empty
    jmp     .next
.out:
    pop     rbx
    ret
.empty:
    mov     rdi, [rbx]
    call    streq
    jne     .filled
    mov     [rbx], rdx
.filled:
    ret
.try:                                   ;rdx without, r8 with a value
    mov     r9, rdi
.char:
    mov     al, [rdi]
    cmp     al, '='
    je      .value
    test    al, al
    jz      .no_value
    cmp     al, [rsi]
    jne     .tried
    inc     rdi
    inc     rsi
    jmp     .char
.no_value:
    sub     rdi, r9
    cmp     rdi, 5                      ;"--co", as "--c" could be another
    jb      .exact
.use:
    mov     [rbx], rdx
    ret
.exact:
    cmp     r8, s_U                     ;but "--u" would be --unchanged-...
    jne     .tried
    cmp     rdi, 4
    ja      .use
    ret
.value:
    test    r8, r8
    jz      .use
    mov     al, [r8 + 1]
    mov     [rdi], al
    mov     byte [rdi - 1], '-'
    dec     rdi
    mov     [rbx], rdi
.tried:
    ret

; print_command: "diff" and the options, for the files of a directory
print_command:
    push    rbx
    push    r12
    push    r13
    mov     rsi, s_diffhdr
    call    put_str
    mov     ebx, 1
.next:
    mov     rdx, [given_at]
    mov     rax, [rdx + rbx*8]
    test    rax, rax
    jz      .names
    mov     rdx, [given]
    mov     rsi, [rdx + rbx*8]
    inc     rbx
    cmp     rax, [operand1]
    je      .next
    cmp     rax, [operand2]
    je      .next
    call    .quoted
    mov     al, ' '
    call    put_char
    jmp     .next
.names:
    mov     rsi, pathA
    cmp     qword [nlabels], 1
    cmovae  rsi, [labelA]
    call    put_escaped
    mov     al, ' '
    call    put_char
    mov     rsi, pathB
    cmp     qword [nlabels], 2
    cmovae  rsi, [labelB]
    call    put_escaped
    mov     al, 10
    call    put_char
    pop     r13
    pop     r12
    pop     rbx
    ret
.quoted:                                ;so that a shell reads it as it was
    mov     r12, rsi
    mov     r13, rsi
    cmp     byte [rsi], 0
    je      .in_quotes
.look:
    mov     al, [r13]
    inc     r13
    test    al, al
    jz      put_str                     ;nothing special
    mov     rcx, .special
.compare:
    cmp     byte [rcx], 0
    je      .look
    inc     rcx
    cmp     al, [rcx - 1]
    jne     .compare
.in_quotes:
    mov     al, "'"
    call    put_char
.char:
    mov     al, [r12]
    inc     r12
    test    al, al
    jz      .close
    cmp     al, "'"
    jne     .plain
    mov     al, "'"
    call    put_char
    mov     al, '\'
    call    put_char
    mov     al, "'"
    call    put_char
.plain:
    call    put_char
    jmp     .char
.close:
    mov     al, "'"
    jmp     put_char
section .rodata
.special:
    db " \!$&'()*;<=>?[^`|", '"', 9, 10, 0
.escapes:
    db "abtnvfr"
section .text

; put_escaped: the name rsi, in quotes if it has spaces or worse
put_escaped:
    push    rbx
    push    r12
    push    r13
    mov     rbx, rsi
    mov     r12, rsi
    xor     r13d, r13d                  ;1 with quotes
.look:
    mov     al, [r12]
    inc     r12
    test    al, al
    jz      .start
    cmp     al, ' '
    jbe     .quotes
    cmp     al, '"'
    je      .quotes
    cmp     al, 127
    je      .quotes
    cmp     al, '\'
    jne     .look
.quotes:
    mov     r13d, 1
    mov     al, '"'
    call    put_char
.start:
    mov     al, [rbx]
    inc     rbx
    test    al, al
    jz      .end
    cmp     al, '"'
    je      .escape
    cmp     al, '\'
    je      .escape
    cmp     al, 127
    je      .octal
    cmp     al, ' '
    jb      .control
.put:
    call    put_char
    jmp     .start
.escape:
    push    rax
    mov     al, '\'
    call    put_char
    pop     rax
    jmp     .put
.control:
    lea     ecx, [rax - 7]
    cmp     cl, 7
    jae     .octal
    movzx   ecx, cl
    mov     al, [print_command.escapes + rcx]
    jmp     .escape
.octal:
    movzx   r12d, al
    mov     al, '\'
    call    put_char
    mov     eax, r12d
    shr     al, 6
    add     al, '0'
    call    put_char
    mov     eax, r12d
    shr     al, 3
    and     al, 7
    add     al, '0'
    call    put_char
    mov     eax, r12d
    and     al, 7
    add     al, '0'
    jmp     .put
.end:
    test    r13d, r13d
    jz      .out
    mov     al, '"'
    call    put_char
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret

ready:
    mov     rdi, [operand1]
    call    set_pathA
    mov     rdi, [operand2]
    call    set_pathB
; comparing something with itself, "-" included, has nothing to report
    mov     rdi, [operand1]
    mov     rsi, [operand2]
    call    same_str
    test    al, al
    jz      .different
    cmp     byte [format], F_SIDES      ;these show it all
    jae     .different
    cmp     byte [opt_same], 0
    je      .done
.different:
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
    mov     word [absentA], 0           ;and absentB
    call    stat_path
    test    al, al
    jnz     .haveA
    cmp     qword [errno], -ENOENT
    jne     .missingA
    cmp     byte [opt_new], 0           ;is that as good as an empty one?
    je      .missingA
    mov     byte [absentA], 1
.haveA:
    mov     rdi, pathB
    mov     rsi, stB
    call    stat_path
    test    al, al
    jnz     .haveB
    cmp     qword [errno], -ENOENT
    jne     .missingB
    test    byte [opt_new], 2
    jz      .missingB
    cmp     byte [absentA], 0           ;one has to be there
    jne     .missingB
    mov     byte [absentB], 1
    mov     rsi, stA
    mov     rdi, stB
    call    .like
.haveB:
    cmp     byte [absentA], 0
    je      .both
    mov     rsi, stB
    mov     rdi, stA
    call    .like
.both:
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
    cmp     byte [format], F_IFDEF
    jne     .can_walk
    die     2, "-D is not for directories"
.can_walk:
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
.like:                                  ;the same kind, but from 1970
    mov     ecx, 144 / 8
    push    rdi
    rep     movsq
    pop     rdi
    xor     eax, eax
    mov     [rdi + ST_MTIME], rax
    mov     [rdi + ST_MTIME + 8], rax
    ret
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
    test    rax, rax
    js      .check
    mov     rsi, [rsp]                  ;the time is now
    add     rsi, ST_MTIME
    xor     edi, edi
    mov     eax, SYS_CLOCK_GETTIME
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
    mov     qword [sideA + side.offs], 0
    mov     rbx, sideA
    mov     rdi, pathA
    call    load_file
    jc      .out
    mov     rbx, sideB
    mov     rdi, pathB
    call    load_file
    jc      .out
    cmp     byte [format], F_SIDES      ;these print lines in common, too
    jae     .binary
    mov     rcx, [sideA + side.size]
    cmp     rcx, [sideB + side.size]
    jne     .binary
    mov     rsi, [sideA + side.text]
    mov     rdi, [sideB + side.text]
    cmp     rcx, rcx
    repe    cmpsb
    je      .same
.binary:
    cmp     byte [opt_text], 0
    jne     .match
    cmp     byte [opt_brief], 0
    jne     .match
    mov     rbx, sideA
    call    is_binary
    je      .is_binary
    mov     rbx, sideB
    call    is_binary
    jne     .match
.is_binary:
    mov     rcx, [sideA + side.size]
    cmp     rcx, [sideB + side.size]
    jne     .binaries
    mov     rsi, [sideA + side.text]
    mov     rdi, [sideB + side.text]
    cmp     rcx, rcx
    repe    cmpsb
    je      .same
.binaries:
    or      byte [status], 1
    mov     rsi, s_binary
    jmp     .differ
.match:
    mov     rbx, sideA
    call    index_lines
    mov     rbx, sideB
    call    index_lines
    call    match_lines
    call    build_runs
    mov     [nruns], rax                ;those that count
    test    rax, rax
    jz      .no_change
    or      byte [status], 1
    cmp     byte [opt_brief], 0
    je      .print
    mov     rsi, s_files
.differ:
    call    put_str
    call    .both_names
    mov     rsi, s_differ
    call    put_str
    jmp     .out
.no_change:
    cmp     byte [opt_brief], 0
    jne     .same
    cmp     byte [format], F_SIDES
    jb      .same
    cmp     byte [in_dir], 0
    je      .show_same
    cmp     byte [opt_changes], 0
    jne     .show_same
    call    print_command
.show_same:
    call    .formatted
.same:
    cmp     byte [format], F_ED
    je      .ends
    cmp     byte [format], F_FORWARD
    jne     .report
.ends:
    cmp     byte [opt_brief], 0
    jne     .report
    mov     rcx, [sideA + side.offs]    ;the files are the same, or have lines
    test    rcx, rcx
    jz      .report
    call    check_ends
    mov     al, [sideA + side.nonl]
    or      al, [sideB + side.nonl]
    jnz     .out                        ;then they are not the same
.report:
    cmp     byte [opt_same], 0
    je      .out
    mov     rsi, s_files
    call    put_str
    call    .both_names
    mov     rsi, s_identical
    call    put_str
    jmp     .out
.print:
    cmp     byte [in_dir], 0            ;say which files these are
    je      .headed
    call    print_command
.headed:
    call    .formatted
.out:
    pop     rbx
    jmp     release
.formatted:
    movzx   eax, byte [format]
    jmp     [.formats + rax*8]
.both_names:
    mov     rsi, pathA
    cmp     qword [nlabels], 1
    cmovae  rsi, [labelA]
    call    put_str
    mov     rsi, s_and
    call    put_str
    mov     rsi, pathB
    cmp     qword [nlabels], 2
    cmovae  rsi, [labelB]
    jmp     put_str
section .rodata
    align   8
.formats:
    dq print_normal, print_context, print_context, print_ed, print_forward, print_rcs
    dq print_sides, print_ifdef, print_line_formats
section .text

; is_binary: ZF set when the side rbx has a NUL near its beginning
is_binary:
    mov     rdi, [rbx + side.text]
    mov     rcx, [rbx + side.size]
    mov     eax, BINARY_LOOK
    cmp     rcx, rax
    cmova   rcx, rax
    test    rdi, rdi                    ;ZF clear for an empty one
    mov     al, 0
    repne   scasb
    ret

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
    mov     rax, rbx
    sub     rax, sideA
    cmp     rax, 1                      ;0 or 1 for the side
    cmc
    setc    al
    movzx   eax, al
    cmp     byte [absentA + rax], 0
    je      .there
    mov     edi, 16
    call    grab
    mov     [rbx + side.text], rax
    mov     qword [rbx + side.size], 0
    clc
    jmp     .out
.there:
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
    jmp     .store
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
    mov     al, [opt_space]
    or      al, [opt_case]
    or      al, [opt_expand]
    jz      .as_is
    mov     rdi, [sideA + side.size]
    add     rdi, [sideB + side.size]
    cmp     byte [opt_expand], 0
    je      .room
    shl     rdi, 3
.room:
    call    grab
    mov     [normal_at], rax
.as_is:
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
    call    normal_line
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
    cmp     byte [opt_space], 0         ;that is white space, too
    jne     .mixed
    cmp     byte [format], F_ED         ;and these cannot say so
    je      .mixed
    cmp     byte [format], F_FORWARD
    je      .mixed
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

; normal_line: r13, r14 = a line, changed to what counts of it
normal_line:
    mov     al, [opt_space]
    or      al, [opt_case]
    or      al, [opt_expand]
    jz      .out
    mov     rsi, r13
    lea     r8, [r13 + r14]
    mov     rdi, [normal_at]
    mov     r13, rdi
    xor     r9d, r9d                    ;the column, for -E
.next:
    cmp     rsi, r8
    jae     .end
    lodsb
    cmp     al, ' '
    je      .space
    lea     ecx, [rax - 9]
    cmp     cl, 5
    jae     .char
    cmp     al, 9
    jne     .space
    cmp     byte [opt_expand], 0
    je      .space
    cmp     byte [opt_space], 2
    jae     .space
    mov     ecx, r9d
    and     ecx, 7
    sub     ecx, 8
    neg     ecx
    add     r9d, ecx
    mov     al, ' '
    rep     stosb
    jmp     .next
.space:
    cmp     byte [opt_space], 2
    ja      .next                       ;none counts
    jb      .store
    mov     al, ' '
    cmp     rdi, r13
    je      .store
    cmp     byte [rdi - 1], ' '         ;one for all
    je      .next
    jmp     .store
.char:
    cmp     byte [opt_case], 0
    je      .store
    lea     ecx, [rax - 'A']
    cmp     cl, 26
    jae     .store
    add     al, 32
.store:
    stosb
    inc     r9d
    jmp     .next
.end:
    cmp     byte [opt_space], 0
    je      .done
.trim:                                  ;the end never counts
    cmp     rdi, r13
    je      .done
    mov     al, [rdi - 1]
    cmp     al, ' '
    je      .drop
    sub     al, 9
    cmp     al, 5
    jae     .done
.drop:
    dec     rdi
    jmp     .trim
.done:
    mov     [normal_at], rdi
    mov     r14, rdi
    sub     r14, r13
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
; build_runs: make [runs] from [edits], each a place where the files differ.
; rax = how many of them count. What -B or -I ignore is left out, but in the
; formats with context it shows when it is close to another one.
; ---------------------------------------------------------------------------
build_runs:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    mov     rdi, [nruns]
    inc     rdi
    imul    rdi, run.size_of
    call    grab
    mov     [runs], rax
    mov     rbx, rax
    mov     rsi, [edits]
    mov     r12, rsi
    add     r12, [nedits]
    xor     r13d, r13d                  ;lines of A, and of B
    xor     r14d, r14d
    xor     r15d, r15d
.next:
    cmp     rsi, r12
    jae     .out
    cmp     byte [rsi], ED_KEEP
    jne     .run
    inc     rsi
    inc     r13
    inc     r14
    jmp     .next
.run:
    mov     [rbx + run.a], r13
    mov     [rbx + run.b], r14
.edit:
    cmp     rsi, r12
    jae     .end
    cmp     byte [rsi], ED_DEL
    jb      .end
    ja      .inserted
    inc     rsi
    inc     r13
    jmp     .edit
.inserted:
    inc     rsi
    inc     r14
    jmp     .edit
.end:
    mov     rax, r13
    sub     rax, [rbx + run.a]
    mov     [rbx + run.dels], rax
    mov     rax, r14
    sub     rax, [rbx + run.b]
    mov     [rbx + run.inss], rax
    push    rsi
    call    can_ignore
    pop     rsi
    mov     [rbx + run.ignore], rax
    xor     eax, 1
    add     r15, rax
    test    eax, eax
    jnz     .keep
    movzx   eax, byte [format]
    cmp     al, F_CONTEXT
    je      .keep
    cmp     al, F_UNIFIED
    je      .keep
    jmp     .next
.keep:
    add     rbx, run.size_of
    jmp     .next
.out:
    mov     rax, rbx
    sub     rax, [runs]
    xor     edx, edx
    mov     ecx, run.size_of
    div     rcx
    mov     [run_count], rax
    mov     rax, r15
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

section .bss
    run_count   resq 1
section .text

; can_ignore: rax = 1 when each line of the run rbx is one to ignore
can_ignore:
    xor     eax, eax
    cmp     byte [opt_blank], 0
    jne     .look
    cmp     qword [ignores], 0
    je      .no
.look:
    mov     rdi, [rbx + run.a]
    mov     rcx, [rbx + run.dels]
    mov     rdx, sideA
    call    .lines
    jc      .no
    mov     rdi, [rbx + run.b]
    mov     rcx, [rbx + run.inss]
    mov     rdx, sideB
    call    .lines
    jc      .no
    mov     eax, 1
    ret
.no:
    xor     eax, eax
    ret
.lines:                                 ;CF set when one is not
    push    r12
    push    r13
    push    r14
    push    r15
    mov     r12, rdi
    lea     r13, [rdi + rcx]
    mov     r14, rdx
.line:
    cmp     r12, r13
    jae     .good
    mov     rax, [r14 + side.offs]
    mov     rsi, [rax + r12*8]
    mov     rax, [r14 + side.lens]
    mov     rdx, [rax + r12*8]
    cmp     byte [opt_blank], 0
    je      .patterns
    mov     rcx, rdx
    cmp     byte [opt_space], 0         ;then spaces are nothing as well
    je      .blank
    push    rsi
.space:
    test    rcx, rcx
    jz      .spaces
    lodsb
    dec     rcx
    cmp     al, ' '
    je      .space
    sub     al, 9
    cmp     al, 5
    jb      .space
    inc     rcx
.spaces:
    pop     rsi
.blank:
    test    rcx, rcx
    jz      .next
.patterns:
    xor     r15d, r15d
.pattern:
    cmp     r15, [ignores]
    jae     .bad
    mov     rdi, [ignored + r15*8]
    inc     r15
    push    rsi
    push    rdx
    xor     ecx, ecx
    call    rx_search
    pop     rdx
    pop     rsi
    jc      .pattern
.next:
    inc     r12
    jmp     .line
.good:
    clc
    jmp     .out
.bad:
    stc
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    ret

; ---------------------------------------------------------------------------
; print_context: with lines of context, in the form of -c or -u
; ---------------------------------------------------------------------------
print_context:
    push    rbx
    mov     al, '*'
    cmp     byte [format], F_CONTEXT
    je      .first
    mov     al, '-'
.first:
    mov     rsi, pathA
    mov     rdi, stA
    xor     edx, edx
    call    print_name
    mov     al, '-'
    cmp     byte [format], F_CONTEXT
    je      .second
    mov     al, '+'
.second:
    mov     rsi, pathB
    mov     rdi, stB
    mov     edx, 1
    call    print_name
    mov     rbx, [runs]
.hunk:
    call    next_hunk
    jc      .out
    cmp     byte [format], F_CONTEXT
    je      .context
    call    unified_hunk
    jmp     .next
.context:
    call    context_hunk
.next:
    mov     rbx, [hunk_end]
    jmp     .hunk
.out:
    pop     rbx
    ret

; print_name: three times al and the name rsi with the time in rdi, or label edx
print_name:
    push    rbx
    push    r12
    push    r13
    mov     r12, rsi
    mov     r13, rdi
    mov     ebx, edx
    call    put_char
    call    put_char
    call    put_char
    mov     al, ' '
    call    put_char
    mov     rsi, [labelA + rbx*8]
    cmp     rbx, [nlabels]
    jb      .label
    mov     rsi, r12
    call    put_escaped
    mov     al, 9
    call    put_char
    mov     rdi, r13
    call    print_time
    jmp     .end
.label:
    call    put_str
.end:
    mov     al, 10
    call    put_char
    pop     r13
    pop     r12
    pop     rbx
    ret

; print_time: when the file with the status rdi was changed
print_time:
    push    rbx
    mov     rbx, rdi
    cmp     byte [tz_ready], 0
    jne     .ready
    mov     byte [tz_ready], 1
    mov     rdi, [opt_envp]
    call    tz_init
.ready:
    mov     rdi, [rbx + ST_MTIME]
    call    local_time
    cmp     byte [format], F_CONTEXT
    je      .words
    mov     rax, [cv_year]
    mov     ecx, 4
    call    put_padded
    mov     al, '-'
    call    put_char
    mov     rax, [cv_mon]
    call    put_two
    mov     al, '-'
    call    put_char
    mov     rax, [cv_day]
    call    put_two
    call    .clock
    mov     al, '.'
    call    put_char
    mov     rax, [rbx + ST_MTIME + 8]
    mov     ecx, 9
    call    put_padded
    mov     al, ' '
    call    put_char
    mov     al, '+'
    mov     rbx, [cur_off]
    test    rbx, rbx
    jns     .offset
    neg     rbx
    mov     al, '-'
.offset:
    call    put_char
    mov     rax, rbx
    xor     edx, edx
    mov     ecx, 3600
    div     rcx
    mov     rbx, rdx
    call    put_two
    mov     rax, rbx
    xor     edx, edx
    mov     ecx, 60
    div     rcx
    call    put_two
    pop     rbx
    ret
.words:                                 ;as ctime(3) does
    mov     rax, [cv_wday]
    lea     rsi, [rax + rax*2]
    add     rsi, days
    mov     edx, 3
    call    put_bytes
    mov     al, ' '
    call    put_char
    mov     rax, [cv_mon]
    lea     rsi, [rax + rax*2]
    add     rsi, months - 3
    mov     edx, 3
    call    put_bytes
    mov     al, ' '
    call    put_char
    cmp     qword [cv_day], 10
    jae     .day
    mov     al, ' '
    call    put_char
.day:
    mov     rax, [cv_day]
    call    put_num
    call    .clock
    mov     al, ' '
    call    put_char
    mov     rax, [cv_year]
    call    put_num
    pop     rbx
    ret
.clock:
    mov     al, ' '
    call    put_char
    mov     rax, [cv_hour]
    call    put_two
    mov     al, ':'
    call    put_char
    mov     rax, [cv_min]
    call    put_two
    mov     al, ':'
    call    put_char
    mov     rax, [cv_sec]
put_two:
    mov     ecx, 2
; put_padded: rax with zeros to ecx digits
put_padded:
    push    rbx
    push    r12
    mov     r12d, ecx
    mov     rdi, numbuf
    call    u64_to_dec
    mov     rbx, rdi
    sub     rbx, numbuf
.zero:
    cmp     rbx, r12
    jae     .digits
    dec     r12
    mov     al, '0'
    call    put_char
    jmp     .zero
.digits:
    mov     rsi, numbuf
    mov     rdx, rbx
    call    put_bytes
    pop     r12
    pop     rbx
    ret

; next_hunk: find the runs from rbx on that share their context, up to
; [hunk_end], and set the lines. CF set when there are no more.
next_hunk:
    mov     r8, [run_count]
    imul    r8, run.size_of
    add     r8, [runs]
.again:
    cmp     rbx, r8
    jae     .none
    mov     r9, rbx
    xor     r10d, r10d                  ;1 when one counts
.run:
    cmp     qword [r9 + run.ignore], 0
    jne     .ignored
    mov     r10d, 1
.ignored:
    mov     r11, r9                     ;the last one
    add     r9, run.size_of
    cmp     r9, r8
    jae     .end
    mov     rcx, [ctxlines]             ;how far may the next one be?
    mov     rax, [r11 + run.ignore]
    or      rax, [r9 + run.ignore]
    jnz     .near
    lea     rcx, [rcx*2 + 1]
.near:
    mov     rax, [r9 + run.a]
    sub     rax, [r11 + run.a]
    sub     rax, [r11 + run.dels]
    cmp     rax, rcx
    jb      .run
.end:
    test    r10d, r10d
    jnz     .found
    mov     rbx, r9
    jmp     .again
.found:
    mov     [hunk_end], r9
    mov     rcx, [ctxlines]
    mov     rax, [rbx + run.a]
    cmp     rcx, rax
    cmova   rcx, rax
    sub     rax, rcx
    mov     [hunk_a], rax
    mov     rdx, [rbx + run.b]
    sub     rdx, rcx
    mov     [hunk_b], rdx
    mov     rcx, [r11 + run.a]
    add     rcx, [r11 + run.dels]
    mov     rsi, [sideA + side.lines]
    sub     rsi, rcx
    cmp     rsi, [ctxlines]
    cmova   rsi, [ctxlines]
    add     rcx, rsi
    sub     rcx, rax
    mov     [hunk_na], rcx
    mov     rcx, [r11 + run.b]
    add     rcx, [r11 + run.inss]
    add     rcx, rsi
    sub     rcx, rdx
    mov     [hunk_nb], rcx
    clc
    ret
.none:
    stc
    ret

; unified_hunk: that of the runs from rbx on. r12 and r13 = the next lines
unified_hunk:
    push    rbx
    push    r12
    push    r13
    push    r14
    mov     rsi, s_at
    call    put_str
    mov     rax, [hunk_a]
    mov     rcx, [hunk_na]
    call    out_range
    mov     al, ' '
    call    put_char
    mov     al, '+'
    call    put_char
    mov     rax, [hunk_b]
    mov     rcx, [hunk_nb]
    call    out_range
    mov     rsi, s_atend
    call    put_str
    mov     rdi, [hunk_a]
    call    function_line
    mov     al, 10
    call    put_char
    mov     r12, [hunk_a]
    mov     r13, [hunk_b]
.run:
    mov     r14, [hunk_a]               ;where the lines in common end
    add     r14, [hunk_na]
    cmp     rbx, [hunk_end]
    jae     .common
    mov     r14, [rbx + run.a]
.common:
    cmp     r12, r14
    jae     .changes
    mov     al, ' '
    cmp     byte [opt_tab], 0
    je      .flag
    mov     al, 9
.flag:
    call    put_char
    mov     rdi, r12
    call    out_lineA
    inc     r12
    inc     r13
    jmp     .common
.changes:
    cmp     rbx, [hunk_end]
    jae     .out
    add     r14, [rbx + run.dels]
.old:
    cmp     r12, r14
    jae     .old_done
    mov     al, '-'
    call    .sign
    mov     rdi, r12
    call    out_lineA
    inc     r12
    jmp     .old
.old_done:
    mov     r14, [rbx + run.b]
    add     r14, [rbx + run.inss]
.new:
    cmp     r13, r14
    jae     .new_done
    mov     al, '+'
    call    .sign
    mov     rdi, r13
    call    out_lineB
    inc     r13
    jmp     .new
.new_done:
    add     rbx, run.size_of
    jmp     .run
.out:
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret
.sign:
    call    put_char
    cmp     byte [opt_tab], 0
    je      .signed
    mov     al, 9
    jmp     put_char
.signed:
    ret

; context_hunk: that of the runs from rbx on, first the old lines, then the new
context_hunk:
    mov     rsi, s_stars
    call    put_str
    mov     rdi, [hunk_a]
    call    function_line
    mov     al, 10
    call    put_char
    mov     al, '*'
    mov     rdi, [hunk_a]
    mov     rcx, [hunk_na]
    call    .range
    mov     rdi, sideA
    mov     rsi, [hunk_a]
    mov     rdx, [hunk_na]
    mov     ecx, run.a
    call    .side
    mov     al, '-'
    mov     rdi, [hunk_b]
    mov     rcx, [hunk_nb]
    call    .range
    mov     rdi, sideB
    mov     rsi, [hunk_b]
    mov     rdx, [hunk_nb]
    mov     ecx, run.b
    jmp     .side
.range:                                 ;in al, the rcx lines after rdi
    push    rbx
    push    r12
    push    r13
    mov     bl, al
    mov     r12, rdi
    lea     r13, [rdi + rcx]
    call    put_char
    call    put_char
    call    put_char
    mov     al, ' '
    call    put_char
    lea     rax, [r12 + 1]
    cmp     rax, r13
    jae     .last
    call    put_num
    mov     al, ','
    call    put_char
.last:
    mov     rax, r13
    call    put_num
    mov     al, ' '
    call    put_char
    mov     al, bl
    call    put_char
    call    put_char
    call    put_char
    call    put_char
    mov     al, 10
    call    put_char
    pop     r13
    pop     r12
    pop     rbx
    ret
.side:                                  ;rdi = side, rsi, rdx = its lines, ecx =
    push    rbx                         ;where a run has the place in it
    push    r12
    push    r13
    push    r14
    push    r15
    mov     r12, rsi
    lea     r13, [rsi + rdx]
    mov     r14, rdi
    mov     r15d, ecx
    mov     rax, rbx                    ;nothing if it has no changes
.any:
    cmp     rax, [hunk_end]
    jae     .side_out
    cmp     qword [rax + r15 + 16], 0
    jne     .line
    add     rax, run.size_of
    jmp     .any
.line:
    cmp     r12, r13
    jae     .side_out
    mov     al, ' '
.where:
    cmp     rbx, [hunk_end]
    jae     .print
    mov     rcx, [rbx + r15]
    cmp     r12, rcx
    jb      .print
    add     rcx, [rbx + r15 + 16]
    cmp     r12, rcx
    jb      .changed
    add     rbx, run.size_of
    jmp     .where
.changed:
    mov     al, '!'
    cmp     qword [rbx + run.inss], 0
    je      .deleted
    cmp     qword [rbx + run.dels], 0
    jne     .print
    mov     al, '+'
    jmp     .print
.deleted:
    mov     al, '-'
.print:
    call    print_flag
    mov     rdi, r12
    mov     rsi, r14
    call    out_line
    inc     r12
    jmp     .line
.side_out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; print_flag: al and a space, or a tab with -T
print_flag:
    call    put_char
    mov     al, ' '
    cmp     byte [opt_tab], 0
    je      put_char
    mov     al, 9
    jmp     put_char

; out_range: the "start,count" of a hunk side, where a count of one is left
; implicit and an empty side points at the line before it.
out_range:
    push    rbx
    mov     rbx, rcx
    cmp     rbx, 1
    cmc
    adc     rax, 0
    call    put_num
    cmp     rbx, 1
    je      .out
    mov     al, ','
    call    put_char
    mov     rax, rbx
    call    put_num
.out:
    pop     rbx
    ret

; function_line: add the last line before line rdi that matches -F or -p, but
; no more than 40 characters
function_line:
    push    rbx
    push    r12
    mov     rbx, rdi
    cmp     qword [funcs], 0
    je      .out
.scan:
    dec     rbx
    js      .out
    xor     r12d, r12d
.try:
    cmp     r12, [funcs]
    jae     .scan
    mov     rdi, [func + r12*8]
    inc     r12
    mov     rax, [sideA + side.offs]
    mov     rsi, [rax + rbx*8]
    mov     rax, [sideA + side.lens]
    mov     rdx, [rax + rbx*8]
    xor     ecx, ecx
    call    rx_search
    jc      .try
    mov     al, ' '
    call    put_char
    mov     rax, [sideA + side.offs]
    mov     rsi, [rax + rbx*8]
    mov     rax, [sideA + side.lens]
    mov     rdx, [rax + rbx*8]
.lead:
    test    rdx, rdx
    jz      .out
    mov     al, [rsi]
    call    .is_space
    jne     .cut
    inc     rsi
    dec     rdx
    jmp     .lead
.cut:
    mov     eax, 40
    cmp     rdx, rax
    cmova   rdx, rax
.trail:
    mov     al, [rsi + rdx - 1]
    call    .is_space
    jne     .print
    dec     rdx
    jmp     .trail
.print:
    call    put_bytes
.out:
    pop     r12
    pop     rbx
    ret
.is_space:                              ;ZF set when al is one
    cmp     al, ' '
    je      .space_out
    cmp     al, 9
    jb      .space_out
    cmp     al, 13
    ja      .space_out
    cmp     al, al
.space_out:
    ret

; ---------------------------------------------------------------------------
; The formats without context. rbx = run, r12 = the end of them
; ---------------------------------------------------------------------------
    %macro  each_run 1                  ;call it for all runs
    push    rbx
    push    r12
    mov     rbx, [runs]
    mov     r12, [run_count]
    imul    r12, run.size_of
    add     r12, rbx
%%next:
    cmp     rbx, r12
    jae     %%done
    call    %1
    add     rbx, run.size_of
    jmp     %%next
%%done:
    pop     r12
    pop     rbx
    ret
    %endmacro

print_normal:
    each_run .run
.run:
    mov     rax, [rbx + run.a]
    mov     rcx, [rbx + run.dels]
    mov     dl, ','
    call    span
    call    letter
    mov     rax, [rbx + run.b]
    mov     rcx, [rbx + run.inss]
    mov     dl, ','
    call    span
    mov     al, 10
    call    put_char
    mov     al, '<'
    call    old_lines
    cmp     qword [rbx + run.dels], 0
    je      .new
    cmp     qword [rbx + run.inss], 0
    je      .new
    mov     rsi, s_sep3
    call    put_str
.new:
    mov     al, '>'
    jmp     new_lines

; letter: print a, c or d for the run rbx
letter:
    mov     al, 'a'
    cmp     qword [rbx + run.dels], 0
    je      put_char
    mov     al, 'c'
    cmp     qword [rbx + run.inss], 0
    jne     put_char
    mov     al, 'd'
    jmp     put_char

; span: the rcx lines after line rax, as one or two numbers with dl between
span:
    push    rbx
    push    r12
    mov     bl, dl
    lea     r12, [rax + rcx]
    inc     rax
    cmp     rax, r12
    jae     .last
    call    put_num
    mov     al, bl
    call    put_char
.last:
    mov     rax, r12
    call    put_num
    pop     r12
    pop     rbx
    ret

; old_lines, new_lines: those of the run rbx, after al if that is not 0
old_lines:
    mov     rdi, [rbx + run.a]
    mov     rcx, [rbx + run.dels]
    mov     rsi, sideA
    jmp     lines
new_lines:
    mov     rdi, [rbx + run.b]
    mov     rcx, [rbx + run.inss]
    mov     rsi, sideB
lines:                                  ;rcx lines from rdi on of the side rsi
    push    rbx
    push    r12
    push    r13
    push    r14
    mov     r12, rdi
    lea     r13, [rdi + rcx]
    mov     r14, rsi
    mov     bl, al
.next:
    cmp     r12, r13
    jae     .out
    mov     al, bl
    test    al, al
    jz      .text
    call    print_flag
.text:
    mov     rdi, r12
    mov     rsi, r14
    call    out_line
    inc     r12
    jmp     .next
.out:
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; print_ed: from the end to the beginning, so that the numbers stay right
print_ed:
    push    rbx
    push    r12
    push    r13
    mov     rbx, [run_count]
    imul    rbx, run.size_of
    add     rbx, [runs]
.next:
    sub     rbx, run.size_of
    cmp     rbx, [runs]
    jb      .done
    mov     rax, [rbx + run.a]
    mov     rcx, [rbx + run.dels]
    mov     dl, ','
    call    span
    call    letter
    mov     al, 10
    call    put_char
    cmp     qword [rbx + run.inss], 0
    je      .next
    mov     r12, [rbx + run.b]
    mov     r13, r12
    add     r13, [rbx + run.inss]
    mov     r8d, 1                      ;1 while ed takes in text
.line:
    cmp     r12, r13
    jae     .end
    test    r8d, r8d
    jnz     .text
    mov     al, 'a'
    call    put_char
    mov     al, 10
    call    put_char
.text:
    mov     rax, [sideB + side.lens]
    cmp     qword [rax + r12*8], 1
    jne     .plain
    mov     rax, [sideB + side.offs]
    mov     rax, [rax + r12*8]
    cmp     byte [rax], '.'             ;that would end the text
    jne     .plain
    mov     rsi, s_dot
    call    put_str
    inc     r12
    xor     r8d, r8d
    jmp     .line
.plain:
    mov     rdi, r12
    call    out_lineB
    inc     r12
    mov     r8d, 1
    jmp     .line
.end:
    test    r8d, r8d
    jz      .next
    mov     al, '.'
    call    put_char
    mov     al, 10
    call    put_char
    jmp     .next
.done:
    pop     r13
    pop     r12
    pop     rbx
; check_ends: these formats cannot say that a last line does not end
check_ends:
    push    rbx
    push    r12
    mov     rbx, sideA
    mov     r12, pathA
    cmp     qword [nlabels], 1
    cmovae  r12, [labelA]
    call    .check
    mov     rbx, sideB
    mov     r12, pathB
    cmp     qword [nlabels], 2
    cmovae  r12, [labelB]
    call    .check
    pop     r12
    pop     rbx
    ret
.check:
    cmp     byte [rbx + side.nonl], 0
    je      .fine
    call    put_flush
    or      byte [status], 2
    mov     rsi, util_prog
    call    err_str
    mov     rsi, util_colon
    call    err_str
    mov     rsi, r12
    call    err_str
    mov     rsi, s_unended
    jmp     err_str
.fine:
    ret

print_forward:
    call    .all
    jmp     check_ends
.all:
    each_run .run
.run:
    call    letter
    mov     rax, [rbx + run.a]
    mov     rcx, [rbx + run.dels]
    mov     dl, ' '
    call    span
    mov     al, 10
    call    put_char
    cmp     qword [rbx + run.inss], 0
    je      .out
    xor     eax, eax
    call    new_lines
    mov     al, '.'
    call    put_char
    mov     al, 10
    call    put_char
.out:
    ret

print_rcs:
    each_run .run
.run:
    mov     rcx, [rbx + run.dels]
    test    rcx, rcx
    jz      .add
    mov     al, 'd'
    mov     rdx, [rbx + run.a]
    inc     rdx
    call    .command
.add:
    mov     rcx, [rbx + run.inss]
    test    rcx, rcx
    jz      .out
    mov     al, 'a'
    mov     rdx, [rbx + run.a]
    add     rdx, [rbx + run.dels]
    call    .command
    xor     eax, eax
    jmp     new_lines
.command:
    push    rcx
    push    rdx
    call    put_char
    pop     rax
    call    put_num
    mov     al, ' '
    call    put_char
    pop     rax
    call    put_num
    mov     al, 10
    jmp     put_char
.out:
    ret

; common_lines: print those before the run rbx, or before the end if there is
; none, with r13 = the next line of A
common_lines:
    mov     rcx, [sideA + side.lines]
    cmp     rbx, r12
    jae     .count
    mov     rcx, [rbx + run.a]
.count:
    mov     rdi, r13
    sub     rcx, r13
    mov     rsi, sideA
    xor     eax, eax
    jmp     lines

print_ifdef:
    push    rbx
    push    r12
    push    r13
    mov     rbx, [runs]
    mov     r12, [run_count]
    imul    r12, run.size_of
    add     r12, rbx
    xor     r13d, r13d
.next:
    call    common_lines
    cmp     rbx, r12
    jae     .out
    mov     rsi, s_ifndef
    cmp     qword [rbx + run.dels], 0
    jne     .old
    mov     rsi, s_ifdef
    call    .open
    jmp     .new
.old:
    call    .open
    xor     eax, eax
    call    old_lines
    mov     rsi, s_endif_not
    cmp     qword [rbx + run.inss], 0
    je      .end
    mov     rsi, s_else
    call    .close
.new:
    xor     eax, eax
    call    new_lines
    mov     rsi, s_endif
.end:
    call    .close
    mov     r13, [rbx + run.a]
    add     r13, [rbx + run.dels]
    add     rbx, run.size_of
    jmp     .next
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret
.open:
    call    put_str
    mov     rsi, [ifdef_name]
    call    put_str
    mov     al, 10
    jmp     put_char
.close:
    call    put_str
    mov     rsi, [ifdef_name]
    call    put_str
    mov     rsi, s_comment
    jmp     put_str

; ---------------------------------------------------------------------------
; print_sides: both files side by side. r13, r14 = the next lines
; ---------------------------------------------------------------------------
print_sides:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    mov     rcx, [columns]              ;where does the second one begin?
    mov     r8d, 8
    cmp     byte [opt_tabs], 0
    je      .tabs
    mov     r8d, 1
.tabs:
    lea     rax, [rcx + r8 + 3]
    lea     r9, [r8 + r8]
    xor     edx, edx
    div     r9
    mul     r8
    lea     r10, [rax - 3]              ;and how wide is each?
    mov     r11, rcx
    sub     r11, rax
    cmp     r10, r11
    cmovg   r10, r11
    test    r10, r10
    jg      .wide
    xor     r10d, r10d
    mov     rax, rcx
.wide:
    mov     [half_width], r10
    mov     [second_at], rax
    mov     rbx, [runs]
    mov     r12, [run_count]
    imul    r12, run.size_of
    add     r12, rbx
    xor     r13d, r13d
    xor     r14d, r14d
.next:
    mov     r15, [sideA + side.lines]   ;what is in common ends here
    mov     r8, [sideB + side.lines]
    cmp     rbx, r12
    jae     .common
    mov     r15, [rbx + run.a]
    mov     r8, [rbx + run.b]
.common:                                ;with -B or -I that can be different, too
    mov     dl, ' '
    mov     rdi, r13
    mov     rsi, r14
    cmp     r13, r15
    jb      .left
    cmp     r14, r8
    jae     .changes
    cmp     byte [opt_left], 0
    jne     .one
    mov     rdi, -1
    mov     dl, ')'
    jmp     .one
.left:
    cmp     byte [opt_left], 0
    jne     .only
    cmp     r14, r8
    jb      .one
.only:
    mov     dl, '('
    mov     rsi, -1
.one:
    push    r8
    cmp     byte [opt_changes], 0
    jne     .printed
    cmp     r13, r15
    jb      .show
    cmp     byte [opt_left], 0
    jne     .printed
.show:
    call    print_pair
.printed:
    pop     r8
    cmp     r13, r15
    adc     r13, 0
    cmp     r14, r8
    adc     r14, 0
    jmp     .common
.changes:
    cmp     rbx, r12
    jae     .out
    mov     r15, [rbx + run.a]
    add     r15, [rbx + run.dels]
.change:
    mov     rax, [rbx + run.b]
    add     rax, [rbx + run.inss]
    cmp     r13, r15
    jae     .new
    cmp     r14, rax
    jae     .old
    mov     rdi, r13
    mov     rsi, r14
    mov     dl, '|'
    call    print_pair
    inc     r13
    inc     r14
    jmp     .change
.old:
    mov     rdi, r13
    mov     rsi, -1
    mov     dl, '<'
    call    print_pair
    inc     r13
    jmp     .change
.new:
    cmp     r14, rax
    jae     .changed
    mov     rdi, -1
    mov     rsi, r14
    mov     dl, '>'
    call    print_pair
    inc     r14
    jmp     .change
.changed:
    add     rbx, run.size_of
    jmp     .next
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; print_pair: line rdi of A and rsi of B, -1 for none, with dl between them.
; r12 = column, r13b = the sign, r14 = line of B, r15b = 1 for a newline
print_pair:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    mov     r13d, edx
    mov     r14, rsi
    xor     r12d, r12d
    xor     r15d, r15d
    cmp     rdi, -1
    je      .sign
    mov     rsi, sideA
    call    ends
    mov     r15b, al
    mov     rsi, sideA
    xor     edx, edx
    call    half_line
    mov     r12, rax
.sign:
    cmp     r13b, ' '
    je      .second
    mov     rcx, [half_width]
    add     rcx, [second_at]
    dec     rcx
    shr     rcx, 1
    mov     rax, r12
    call    move_to
    lea     r12, [rax + 1]
    cmp     r13b, '|'
    jne     .put
    mov     rdi, r14
    mov     rsi, sideB
    call    ends
    cmp     al, r15b
    je      .put
    mov     r13b, '/'
    test    r15b, r15b
    jnz     .put
    mov     r13b, '\'
.put:
    mov     al, r13b
    call    put_char
.second:
    cmp     r14, -1
    je      .end
    mov     rdi, r14
    mov     rsi, sideB
    call    ends
    or      r15b, al
    mov     rcx, [sideB + side.lens]
    cmp     qword [rcx + r14*8], 0
    je      .end
    mov     rax, r12
    mov     rcx, [second_at]
    call    move_to
    mov     rdi, r14
    mov     rsi, sideB
    mov     rdx, rax
    call    half_line
.end:
    test    r15b, r15b
    jz      .out
    mov     al, 10
    call    put_char
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; ends: al = 1 when line rdi of the side rsi has a newline
ends:
    inc     rdi
    cmp     rdi, [rsi + side.lines]
    setne   al
    jne     .out
    mov     al, [rsi + side.nonl]
    xor     al, 1
.out:
    dec     rdi
    ret

; move_to: from column rax to rcx, with tabs if that is allowed. rax = there
move_to:
    push    rbx
    push    r12
    mov     rbx, rax
    mov     r12, rcx
    cmp     byte [opt_tabs], 0
    jne     .spaces
.tab:
    mov     rax, rbx
    or      rax, 7
    inc     rax
    cmp     rax, r12
    ja      .spaces
    mov     rbx, rax
    mov     al, 9
    call    put_char
    jmp     .tab
.spaces:
    cmp     rbx, r12
    jae     .out
    mov     al, ' '
    call    put_char
    inc     rbx
    jmp     .spaces
.out:
    mov     rax, rbx
    pop     r12
    pop     rbx
    ret

; half_line: line rdi of the side rsi, as far as it fits. rdx = the column where
; it begins; rax = the last one relative to that. r12, r13 = the text, r14 =
; column in the line, r15 = column on the paper
half_line:
    push    rbx
    push    rbp
    push    r12
    push    r13
    push    r14
    push    r15
    mov     rbp, rdx
    mov     rax, [rsi + side.offs]
    mov     r12, [rax + rdi*8]
    mov     rax, [rsi + side.lens]
    mov     r13, [rax + rdi*8]
    add     r13, r12
    xor     r14d, r14d
    xor     r15d, r15d
.next:
    cmp     r12, r13
    jae     .out
    movzx   ebx, byte [r12]
    inc     r12
    cmp     bl, 9
    je      .tab
    cmp     bl, 13
    je      .return
    cmp     bl, 8
    je      .back
    cmp     bl, 32                      ;control characters have no width
    jb      .narrow
    cmp     bl, 127
    je      .narrow
    mov     al, bl                      ;the rest of a UTF-8 character
    and     al, 0xc0
    cmp     al, 0x80
    jne     .wide
    cmp     r14, [half_width]
    jbe     .write
    jmp     .next
.wide:
    inc     r14
    cmp     r14, [half_width]
    ja      .next
    mov     r15, r14
.write:
    mov     al, bl
    call    put_char
    jmp     .next
.narrow:
    cmp     r14, [half_width]
    jb      .write
    jmp     .next
.tab:
    mov     rcx, r14
    or      rcx, 7
    inc     rcx
    sub     rcx, r14                    ;how far
    cmp     r14, r15
    jne     .tabbed
    lea     rax, [r15 + rcx]
    cmp     byte [opt_tabs], 0
    jne     .expand
    cmp     rax, [half_width]
    jae     .tabbed
    mov     r15, rax
    push    rcx
    mov     al, 9
    call    put_char
    pop     rcx
    jmp     .tabbed
.expand:
    cmp     rax, [half_width]
    cmova   rax, [half_width]
.space:
    cmp     r15, rax
    jae     .tabbed
    push    rax
    mov     al, ' '
    call    put_char
    pop     rax
    inc     r15
    jmp     .space
.tabbed:
    add     r14, rcx
    jmp     .next
.return:
    mov     al, 13
    call    put_char
    xor     eax, eax
    mov     rcx, rbp
    call    move_to
    xor     r14d, r14d
    xor     r15d, r15d
    jmp     .next
.back:
    test    r14, r14
    jz      .next
    dec     r14
    cmp     r14, [half_width]
    jae     .next
    mov     r15, r14
    jmp     .write
.out:
    mov     rax, r15
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbp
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
    push    r14
    mov     rbx, [runs]
    mov     r12, [run_count]
    imul    r12, run.size_of
    add     r12, rbx
    xor     r13d, r13d
.next:
    mov     r14, [sideA + side.lines]
    cmp     rbx, r12
    jae     .same
    mov     r14, [rbx + run.a]
.same:
    mov     rax, [fmt_same]
    mov     ecx, s_plain
    test    rax, rax
    cmovz   rax, rcx
    xor     edx, edx
    call    .lines
    cmp     rbx, r12
    jae     .out
    mov     r14, [rbx + run.a]
    add     r14, [rbx + run.dels]
    mov     rax, [fmt_old]
    mov     ecx, s_plain
    test    rax, rax
    cmovz   rax, rcx
    xor     edx, edx
    call    .lines
    mov     r13, [rbx + run.b]
    mov     r14, r13
    add     r14, [rbx + run.inss]
    mov     rax, [fmt_new]
    mov     ecx, s_plain
    test    rax, rax
    cmovz   rax, rcx
    mov     edx, 1
    call    .lines
    mov     r13, [rbx + run.a]
    add     r13, [rbx + run.dels]
    add     rbx, run.size_of
    jmp     .next
.out:
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret
.lines:                                 ;r13 to r14 of side rdx in format rax
    cmp     r13, r14
    jae     .printed
    push    rax
    push    rdx
    mov     rsi, rax
    mov     rdi, r13
    call    emit_format
    pop     rdx
    pop     rax
    inc     r13
    jmp     .lines
.printed:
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
    test    byte [opt_new], 2           ;compare it with an empty file
    jnz     both_sides
    test    byte [opt_new], 1
    jz      .say
    cmp     rdi, pathB
    je      both_sides
.say:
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
    xor     eax, eax                    ;one that is not there is empty
    cmp     rdi, pathB
    sete    al
    cmp     byte [absentA + rax], 0
    jne     .out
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
    call    left_out
    je      .entry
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

; left_out: ZF set when -x or -S leave out the name rsi
left_out:
    push    rbx
    push    rsi
    mov     rdi, [from_name]
    test    rdi, rdi
    jz      .patterns
    cmp     byte [in_dir], 0            ;-S is for the first directory
    jne     .patterns
    call    strcmp_z
    cmp     rax, 1                      ;[from_name] is after it
    je      .out
.patterns:
    xor     ebx, ebx
.next:
    cmp     rbx, [excludes]
    jae     .keep
    mov     rdi, [excluded + rbx*8]
    mov     rsi, [rsp]
    inc     rbx
    call    glob
    jne     .next
    jmp     .out
.keep:
    or      ebx, -1                     ;ZF clear
.out:
    pop     rsi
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
    cmp     byte [format], F_ED
    je      .newline
    cmp     byte [format], F_FORWARD
    je      .newline
    cmp     byte [format], F_IFDEF
    je      .newline
    cmp     byte [format], F_LINES
    je      .out
    cmp     byte [format], F_RCS
    je      .out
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
    cmp     byte [opt_tabs], 0
    je      put_bytes
    push    rbx
    push    r12
    push    r13
    mov     rbx, rsi
    lea     r12, [rsi + rdx]
    xor     r13d, r13d                  ;column
.next:
    cmp     rbx, r12
    jae     .done
    mov     al, [rbx]
    inc     rbx
    cmp     al, 9
    je      .tab
    call    put_char
    inc     r13
    jmp     .next
.tab:
    mov     al, ' '
    call    put_char
    inc     r13
    test    r13, 7
    jnz     .tab
    jmp     .next
.done:
    pop     r13
    pop     r12
    pop     rbx
    ret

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
    mov     edi, 2
    mov     eax, SYS_EXIT
    syscall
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
