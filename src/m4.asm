; src/m4.asm -- m4(1): a macro processor.
; Usage: m4 [OPTION...] [FILE...]
;
;   -D NAME[=TEXT]  define a macro
;   -d[FLAGS]       what to show about macros that are traced, see debugmode
;   -E              messages make the exit status 1; twice: stop at the first
;   -F FILE         write all definitions to a file at the end
;   -G, -g          without what GNU m4 adds, or with it
;   -I DIR          look for included files in DIR, before those in $M4PATH
;   -L NUMBER       how deep macros can be nested
;   -l NUMBER       show no more of an argument in a trace
;   -o FILE         where traces go
;   -P              put m4_ in front of the names of the builtins
;   -Q              no warnings about the number of arguments
;   -R FILE         begin with the definitions that -F has written
;   -s              write #line lines for cc
;   -t NAME         trace a macro
;   -U NAME         undefine a macro
;
; The long names of GNU m4 are there as well; -B, -H, -i, -N, -S, -T and
; --warn-macro-sequence are accepted and do nothing.
; No FILE or "-" is standard input. Has all builtins of GNU m4 1.4 but
; changeword, which that has only as an experiment, and the conversions a and A
; of format. The others for floating point numbers work on the decimal number
; that was given, not on the nearest binary one.
;
; What a macro stands for goes in front of the rest of the input, so that is a
; stack: files, and texts that are to be scanned again. All of the macros that
; are called while the arguments of another one are read leave their arguments
; on a stack as well.

    %include "include/sysdefs.inc"

    %define PROG "m4"

    %include "include/util.inc"
    %include "include/permute.inc"
    %include "include/slurp.inc"
    %include "include/msort.inc"
    %include "include/longopts.inc"
    %include "include/regex.inc"
    %include "include/numformat.inc"

    %define SYS_PIPE 22
    %define SYS_GETPID 39
    %define SYS_FORK 57
    %define SYS_EXECVE 59
    %define SYS_WAIT4 61
    %define MAP_NORESERVE 0x4000
    %define ARENA (1 << 30)             ;address space only, until it is used
    %define MAX_DEPTH 30000             ;of calls inside of arguments
    %define SYMBOLS (1 << 20)

; an entry of the input; r15 is the current one throughout
    %define F_CUR 0
    %define F_END 8
    %define F_KIND 16
    %define F_BASE 24                   ;start of a text, or the mapping
    %define F_MAPPED 32
    %define F_NAME 40                   ;for files
    %define F_LINE 48
    %define F_SIZE 56

    %define K_TEXT 0
    %define K_FILE 1
    %define K_DEF 2                     ;a builtin, F_CUR is its number + 1
    %define K_BOTTOM 3
    %define K_WRAP 4                    ;from m4wrap, F_NAME and F_LINE say where

    %ifndef SYS_DUP
    %define SYS_DUP 32
    %endif
; what debugmode, -d and traces show
    %define DB_ARGS 1                   ;a
    %define DB_CALL 2                   ;c
    %define DB_EXPANSION 4              ;e
    %define DB_FILE 8                   ;f
    %define DB_INPUT 16                 ;i
    %define DB_LINE 32                  ;l
    %define DB_PATH 64                  ;p
    %define DB_QUOTE 128                ;q
    %define DB_ALL 256                  ;t
    %define DB_ID 512                   ;x
    %define DB_DEFAULT (DB_ARGS | DB_EXPANSION | DB_QUOTE)
    %define DB_EVERY 1023

    %define PATTERNS 64                 ;expressions that are kept, a power of 2

; what next_token finds
    %define T_EOF 0
    %define T_TEXT 1                    ;something quoted or a comment
    %define T_WORD 2
    %define T_CHAR 3
    %define T_DEF 4

; a definition, followed by the text
    %define D_PREV 0                    ;the one that pushdef has hidden
    %define D_BUILTIN 8                 ;number + 1, or 0 for a text
    %define D_LEN 16
    %define D_BUSY 24                   ;calls that are under way
    %define D_DEAD 28                   ;1 when it is to be freed after them
    %define D_TEXT 32

; a name, followed by its bytes
    %define S_DEF 0                     ;the definition, or 0
    %define S_LEN 8
    %define S_HASH 16
    %define S_TRACED 20
    %define S_NAME 24

; an argument
    %define A_TEXT 0
    %define A_LEN 8
    %define A_BUILTIN 16                ;like D_BUILTIN
    %define A_SIZE 24

; a diversion
    %define V_NUMBER 0
    %define V_TEXT 8
    %define V_LEN 16
    %define V_CAP 24
    %define V_SIZE 32

section .bss
    frames      resq 1
    texts       resq 1                  ;the texts on the input stack
    texts_end   resq 1                  ;after the last one
    result      resq 1                  ;after what the current macro gives
    token       resq 1
    token_len   resq 1
    token_line  resq 1
    token_def   resq 1
    arg_table   resq 1
    arg_next    resq 1                  ;after the last entry
    arg_text    resq 1
    arg_end     resq 1                  ;after the last text
    diversions  resq 1
    div_count   resq 1
    div_now     resq 1                  ;its number
    div_entry   resq 1                  ;and where it is, unless it is 0
    symbols     resq SYMBOLS
    symbol_n    resq 1
    last_name   resq 1                  ;the file that ended last
    free_lists  resq 20                 ;blocks of 32 bytes, 64, ...
    chunk       resq 1
    chunk_left  resq 1
    lquote      resq 2                  ;address and length
    rquote      resq 2
    lcomment    resq 2
    rcomment    resq 2
    wraps       resq 1                  ;a list, last first: next, length, file, line, text
    collecting  resq 1                  ;not 0 while arguments are read
    depth       resq 1
    abase       resq 1                  ;arguments of the current macro
    argc        resq 1
    call_line   resq 1                  ;for messages
    call_name   resq 1                  ;the file, for traces
    pend_mem    resq 1                  ;a trace that waits for its result
    pend_end    resq 1
    builtin_now resq 1
    sysval      resq 1
    dirs        resq 1                  ;entries of 8 bytes, for -I
    dir_count   resq 1
    m4path      resq 1
    ev_stack    resq 1
    ev_quiet    resq 1                  ;not 0 when the value is not needed
    ev_depth    resq 1
    itoa_mem    resb 80
    one_byte    resb 8
    mapping     resb 256
    wait_status resd 1
    pipe_fds    resd 2
    opt_P       resb 1
    status      resb 1
    found_name  resq 1
    path_mem    resb 8192
    debug       resd 1                  ;DB_...
    debug_fd    resq 1                  ;-1 for nowhere
    debug_end   resq 1                  ;of what is to be written there
    debug_mem   resq 1
    arg_length  resq 1                  ;-l
    call_id     resq 1
    limit       resq 1                  ;-L
    fatal_level resq 1                  ;-E
    is_fatal    resb 1
    opt_G       resb 1
    opt_Q       resb 1
    opt_s       resb 1
    in_line     resb 1                  ;-s: not at the start of a line
    warned_0    resb 1                  ;about "\0"
    out_line    resq 1                  ;-s: the line that the output is in
    freeze_to   resq 1
    freeze_from resq 1
    patterns    resq 4 * PATTERNS       ;groups, text, length, program
    rx_now      resq 1
    rx_now_groups resq 1

section .rodata
    optstring   db "B:D:d:EeF:GgH:I:iL:l:N:o:PQR:S:sT:t:U:12:3", 0
    long_names  db "define", 0, "D", "debug", 0, "d", "fatal-warnings", 0, "E"
    db "interactive", 0, "i", "freeze-state", 0, "F"
    db "traditional", 0, "G", "gnu", 0, "g", "hashsize", 0, "H"
    db "include", 0, "I", "nesting-limit", 0, "L", "arglength", 0, "l"
    db "error-output", 0, "o", "debugfile", 0, "o"
    db "prefix-builtins", 0, "P", "quiet", 0, "Q", "silent", 0, "Q"
    db "reload-state", 0, "R", "synclines", 0, "s", "trace", 0, "t"
    db "undefine", 0, "U", "warn-macro-sequence", 0, "1", "help", 0, "3", 0
    debug_flags db "acefilpqtx"         ;the bits in the order of DB_...
    s_help      db "Usage: m4 [OPTION...] [FILE...]", 10
    db "Expand the macros in the files, or in standard input.", 10, 10
    db "  -D, --define=NAME[=TEXT]    define a macro", 10
    db "  -d, --debug[=FLAGS]         what traces show: a, c, e, f, i, l, p, q, t, x, V", 10
    db "  -E, --fatal-warnings        messages are errors; twice: stop at the first", 10
    db "  -F, --freeze-state=FILE     write all definitions to FILE at the end", 10
    db "  -G, --traditional           without the GNU extensions; -g, --gnu: with them", 10
    db "  -I, --include=DIR           look for included files in DIR", 10
    db "  -L, --nesting-limit=NUMBER  how deep macros can be nested", 10
    db "  -l, --arglength=NUMBER      show no more of an argument in traces", 10
    db "  -o, --debugfile[=FILE]      where traces go", 10
    db "  -P, --prefix-builtins       put m4_ in front of all builtins", 10
    db "  -Q, --quiet, --silent       no warnings about the number of arguments", 10
    db "  -R, --reload-state=FILE     begin with what -F has written", 10
    db "  -s, --synclines             write #line lines", 10
    db "  -t, --trace=NAME            trace a macro", 10
    db "  -U, --undefine=NAME         undefine a macro", 10
    db "  -i, -B, -H, -N, -S, -T, --warn-macro-sequence  do nothing", 10, 0
    s_gnu       db "__gnu__"
    s_program   db "m4", 0
    s_line      db "#line ", 0
    s_dots      db "...", 0
    s_arrow     db " -> ", 0
    s_unknown   db "???", 0
    s_args      db "(...)", 0
    s_id        db "id ", 0
    s_comma     db ", ", 0
    msg_debug   db "m4debug:", 0
    msg_from    db "input read from ", 0
    msg_back    db "input reverted to ", 0
    msg_at_line db ", line ", 0
    msg_ended   db "input exhausted", 0
    msg_search  db "path search for `", 0
    msg_found   db "' found `", 0
    msg_flags   db "Debugmode: bad debug flags: `", 0
    msg_trace_to db "cannot set debug file `", 0
    msg_limit1  db "recursion limit of ", 0
    msg_limit2  db " exceeded, use -L<N> to change it", 0
    msg_regex   db "bad regular expression: `", 0
    msg_regex2  db "': ", 0
    msg_zero    db "Warning: \0 will disappear, use \& instead in replacements", 0
    msg_sub     db "Warning: sub-expression ", 0
    msg_sub2    db " not present", 0
    msg_trail   db "Warning: trailing \ ignored in replacement", 0
    msg_spec    db "Warning: unrecognized specifier in `", 0
    f_head      db "# This is a frozen state file generated by Baloo m4", 10, "V1", 10, 0
    f_tail      db "# End of frozen state file", 10, 0
    dash        db "-", 0
    s_stdin     db "stdin", 0
    s_m4path    db "M4PATH=", 0
    s_sh        db "/bin/sh", 0
    s_sh0       db "sh", 0
    s_c         db "-c", 0
    prefix_m4   db "m4_"
    d_lquote    db "`"
    d_rquote    db "'"
    d_comment   db "#"
    d_newline   db 10
    msg_m4      db "m4:", 0
    msg_colon   db ":", 0
    msg_space   db ": ", 0
    msg_blank   db " ", 0
    msg_nl      db 10, 0
    msg_bi      db " builtin `", 0
    msg_quote   db "'", 0
    msg_ignored db "' ignored", 0
    msg_undef   db "undefined macro `", 0
    msg_unknown db "undefined builtin `", 0
    msg_open    db "cannot open `", 0
    msg_why     db "': ", 0
    msg_few     db "Warning: too few arguments to", 0
    msg_many    db "Warning: excess arguments to", 0
    msg_empty   db "empty string treated as 0 in", 0
    msg_number  db "non-numeric argument to", 0
    msg_eostr   db "ERROR: end of file in string", 0
    msg_eoarg   db "ERROR: end of file in argument list", 0
    msg_eocom   db "ERROR: end of file in comment", 0
    msg_deep    db "ERROR: macros are nested too deeply", 0
    msg_eval    db "bad expression in eval: ", 0
    msg_operator db "invalid operator in eval: ", 0
    msg_excess  db "bad expression in eval (excess input): ", 0
    msg_div0    db "divide by zero in eval: ", 0
    msg_negexp  db "negative exponent in eval: ", 0
    msg_radix   db "radix out of range in", 0
    msg_exit    db "status out of range in", 0
    msg_width   db "negative width to", 0
    sixty_x     times 60 db "X"
    msg_temp    db "cannot create a file from `", 0
    msg_trace   db "m4trace: -", 0
    msg_trace2  db "- ", 0
    msg_define  db ":", 9, 0
    msg_lt      db "<", 0
    msg_gt      db ">", 0

; builtin NAME, HANDLER, MIN, MAX, BLIND: the numbers of arguments count the
; name; 0 is any maximum. With 1 in BLIND the name alone is just text, and with 2
; it is not there with -G.
    %macro builtin 5
    [section .rodata]
%%name:
    db %1, 0
    %%len equ $ - %%name - 1
    align 8
    __SECT__
    dq %%name, %2
    dw %%len, %3, %4, %5
    %endmacro
    %define BI_NAME 0
    %define BI_CODE 8
    %define BI_LEN 16
    %define BI_MIN 18
    %define BI_MAX 20
    %define BI_BLIND 22
    %define BI_SIZE 24

section .data
    align 8
builtins:
    builtin "__file__", do_file, 1, 1, 2
    builtin "__program__", do_program, 1, 1, 2
    builtin "__line__", do_line, 1, 1, 2
    builtin "builtin", do_builtin, 2, 0, 3
    builtin "changecom", do_changecom, 1, 3, 0
    builtin "changequote", do_changequote, 1, 3, 0
    builtin "debugfile", do_debugfile, 1, 2, 2
    builtin "debugmode", do_debugmode, 1, 2, 2
    builtin "decr", do_decr, 2, 2, 1
    builtin "define", do_define, 2, 3, 1
    builtin "defn", do_defn, 2, 0, 1
    builtin "divert", do_divert, 1, 2, 0
    builtin "divnum", do_divnum, 1, 1, 0
    builtin "dnl", do_dnl, 1, 1, 0
    builtin "dumpdef", do_dumpdef, 1, 0, 0
    builtin "errprint", do_errprint, 2, 0, 1
    builtin "esyscmd", do_esyscmd, 2, 2, 3
    builtin "eval", do_eval, 2, 4, 1
    builtin "format", do_format, 2, 0, 3
    builtin "ifdef", do_ifdef, 3, 4, 1
    builtin "ifelse", do_ifelse, 1, 0, 1
    builtin "include", do_include, 2, 2, 1
    builtin "incr", do_incr, 2, 2, 1
    builtin "index", do_index, 2, 3, 1
    builtin "indir", do_indir, 2, 0, 3
    builtin "len", do_len, 2, 2, 1
    builtin "m4exit", do_m4exit, 1, 2, 0
    builtin "m4wrap", do_m4wrap, 2, 0, 1
    builtin "maketemp", do_mkstemp, 2, 2, 1
    builtin "mkstemp", do_mkstemp, 2, 2, 1
    builtin "patsubst", do_patsubst, 2, 4, 3
    builtin "popdef", do_popdef, 2, 0, 1
    builtin "pushdef", do_pushdef, 2, 3, 1
    builtin "regexp", do_regexp, 2, 4, 3
    builtin "shift", do_shift, 1, 0, 1
    builtin "sinclude", do_sinclude, 2, 2, 1
    builtin "substr", do_substr, 2, 4, 1
    builtin "syscmd", do_syscmd, 2, 2, 1
    builtin "sysval", do_sysval, 1, 1, 0
    builtin "traceoff", do_traceoff, 1, 0, 0
    builtin "traceon", do_traceon, 1, 0, 0
    builtin "translit", do_translit, 2, 4, 1
    builtin "undefine", do_undefine, 2, 0, 1
    builtin "undivert", do_undivert, 1, 0, 0
    builtins_n  equ ($ - builtins) / BI_SIZE
    s_unix      db "__unix__"

section .text
global _start

; arg N, PTR, LEN: argument N of the current macro
    %macro arg 1
    mov     edi, %1
    call    get_arg
    %endmacro

_start:
    args_init
    mov     rdi, optstring
    mov     rsi, long_names
    xor     edx, edx
    mov     ecx, 1
    call    fix_debug_option
    call    long_args
    mov     qword [debug_fd], STDERR_FILENO
    mov     qword [out_line], -1
    call    arena
    mov     [debug_mem], rax
    mov     [debug_end], rax
    call    arena
    mov     [pend_mem], rax
    mov     [pend_end], rax
    call    arena
    mov     [frames], rax
    mov     r15, rax
    mov     qword [r15 + F_KIND], K_BOTTOM
    call    arena
    mov     [texts], rax
    mov     [texts_end], rax
    call    arena
    mov     [token], rax
    call    arena
    mov     [arg_table], rax
    mov     [arg_next], rax
    call    arena
    mov     [arg_text], rax
    mov     [arg_end], rax
    call    arena
    mov     [diversions], rax
    mov     rdi, [opt_argc]
    shl     rdi, 3
    call    xalloc
    mov     [dirs], rax
    call    default_quotes
    mov     rdi, lcomment
    mov     rsi, d_comment
    mov     edx, 1
    call    set_delimiter
    mov     rdi, rcomment
    mov     rsi, d_newline
    mov     edx, 1
    call    set_delimiter

; some have to be known before the others
.first:
    mov     rdi, optstring
    call    getopt_any
    mov     rsi, [opt_arg]
    test    al, al
    jz      .install
    cmp     al, '?'
    je      .usage
    cmp     al, '3'
    je      .help
    cmp     al, 'P'
    je      .prefix
    cmp     al, 'I'
    je      .directory
    cmp     al, 'E'
    je      .fatal
    cmp     al, 'F'
    je      .freeze
    cmp     al, 'R'
    je      .reload
    cmp     al, 'G'
    je      .traditional
    cmp     al, 'g'
    je      .gnu
    cmp     al, 'L'
    je      .limit
    cmp     al, 'l'
    je      .arg_length
    cmp     al, 'Q'
    je      .quiet
    cmp     al, 's'
    je      .synclines
    cmp     al, 'd'
    jne     .first
    call    debug_bits
    jc      .bad_flags
    mov     [debug], eax
    jmp     .first
.bad_flags:
    die     1, "bad debug flags"
.help:
    mov     rsi, s_help
    call    out_str
    finish  0
.prefix:
    mov     byte [opt_P], 1
    jmp     .first
.fatal:
    inc     qword [fatal_level]
    jmp     .first
.freeze:
    mov     [freeze_to], rsi
    jmp     .first
.reload:
    mov     [freeze_from], rsi
    jmp     .first
.traditional:
    mov     byte [opt_G], 1
    jmp     .first
.gnu:
    mov     byte [opt_G], 0
    jmp     .first
.quiet:
    mov     byte [opt_Q], 1
    jmp     .first
.synclines:
    mov     byte [opt_s], 1
    jmp     .first
.limit:
    mov     rdi, rsi
    call    parse_uint
    jc      .usage
    mov     [limit], rax
    jmp     .first
.arg_length:
    mov     rdi, rsi
    call    parse_uint
    jc      .usage
    mov     [arg_length], rax
    jmp     .first
.directory:
    mov     rcx, [dir_count]
    mov     rdx, [dirs]
    mov     [rdx + rcx*8], rsi
    inc     qword [dir_count]
    jmp     .first
.install:
    mov     rsi, s_m4path
    call    getenv
    mov     [m4path], rax
    mov     rsi, [freeze_from]
    test    rsi, rsi
    jz      .builtins
    call    reload_state
    jmp     .reloaded
.builtins:
    call    install_builtins
.reloaded:

; options have been moved to the front by now, so go over them once more
    mov     r12, [opt_idx]
    mov     qword [opt_idx], 1
    mov     qword [opt_pos], 0
.second:
    mov     rax, [opt_idx]
    cmp     rax, r12
    jb      .again
    cmp     qword [opt_pos], 0
    je      .files
.again:
    mov     rdi, optstring
    call    getopt
    cmp     al, 'D'
    je      .define
    cmp     al, 'U'
    je      .undefine
    cmp     al, 't'
    je      .trace
    cmp     al, 'o'
    je      .debug_file
    test    al, al
    jnz     .second
    jmp     .files
.define:
    mov     rsi, [opt_arg]
    xor     edx, edx
.name:
    mov     al, [rsi + rdx]
    test    al, al
    jz      .named
    cmp     al, '='
    je      .named
    inc     rdx
    jmp     .name
.named:
    lea     r8, [rsi + rdx]
    cmp     byte [r8], 0
    je      .text
    inc     r8
.text:
    push    r8
    call    symbol
    mov     rbx, rax
    pop     rsi
    call    length
    mov     rdi, rbx
    xor     ecx, ecx
    call    define
    jmp     .second
.trace:
    mov     rsi, [opt_arg]
    call    length
    call    symbol
    mov     dword [rax + S_TRACED], 1
    jmp     .second
.debug_file:
    mov     rsi, [opt_arg]
    call    set_debug_file
    jnc     .second
    mov     rdi, [opt_arg]
    call    warn_errno
    mov     byte [status], 1
    jmp     .second
.undefine:
    mov     rsi, [opt_arg]
    call    length
    call    find_symbol
    test    rax, rax
    jz      .second
    mov     rdi, rax
    call    undefine
    jmp     .second

.files:
    mov     [opt_idx], r12
    call    next_arg
    test    rax, rax
    jnz     .file
    mov     rax, dash
.file:
    mov     rbx, rax
    mov     rdi, rax
    mov     rsi, dash
    call    streq
    jne     .open
    xor     edi, edi
    mov     rsi, s_stdin
    call    push_file
    jmp     .expand
.open:
    mov     rdi, rbx
    call    open_read
    jnc     .opened
    mov     rdi, rbx
    call    warn_errno
    mov     byte [status], 1
    jmp     .next
.opened:
    mov     rdi, rax
    mov     rsi, rbx
    call    push_file
.expand:
    call    expand_all
.next:
    call    next_arg
    test    rax, rax
    jnz     .file

; what m4wrap has kept, which can call it again
.wrapped:
    mov     rbx, [wraps]
    test    rbx, rbx
    jz      .end
    mov     qword [wraps], 0
    xor     ebp, ebp                    ;turn the list around, as the one that is
.turn:                                  ;pushed last is read first
    mov     rax, [rbx]
    mov     [rbx], rbp
    mov     rbp, rbx
    mov     rbx, rax
    test    rbx, rbx
    jnz     .turn
.wrap:
    mov     rsi, [texts_end]            ;where pop_input puts it
    mov     eax, K_WRAP
    call    push_input
    lea     rax, [rbp + 32]
    mov     [r15 + F_CUR], rax
    add     rax, [rbp + 8]
    mov     [r15 + F_END], rax
    mov     rax, [rbp + 16]
    mov     [r15 + F_NAME], rax
    mov     rax, [rbp + 24]
    mov     [r15 + F_LINE], rax
    mov     rbp, [rbp]
    test    rbp, rbp
    jnz     .wrap
    call    expand_all
    jmp     .wrapped
.end:
    cmp     qword [freeze_to], 0
    je      .no_freeze
    call    write_state
    jmp     .done
.no_freeze:
    mov     qword [div_now], 0
    mov     qword [out_line], -1
    call    undivert_all
.done:
    movzx   edi, byte [status]
    jmp     finish_rdi
.usage:
    usage   1, "m4 [-EeGgiPQs] [-D NAME[=TEXT]] [-d[FLAGS]] [-F FILE] [-I DIR] [-L N] [-l N] [-o FILE] [-R FILE] [-t NAME] [-U NAME] [FILE...]"

; ---------------------------------------------------------------------------
; Memory
; ---------------------------------------------------------------------------

; arena: rax = ARENA bytes of address space
arena:
    mov     eax, SYS_MMAP
    xor     edi, edi
    mov     esi, ARENA
    mov     edx, 3
    mov     r10d, 0x22 | MAP_NORESERVE
    mov     r8, -1
    xor     r9d, r9d
    syscall
    cmp     rax, -4095
    jae     slurp_oom
    ret

; block_class: rcx = which list blocks of rdi bytes are on, rdi = their size
block_class:
    xor     ecx, ecx
    mov     eax, 32
.double:
    cmp     rax, rdi
    jae     .out
    add     rax, rax
    inc     ecx
    jmp     .double
.out:
    mov     rdi, rax
    ret

; alloc: rax = rdi bytes
alloc:
    call    block_class
    cmp     ecx, 15
    ja      xalloc
    mov     rax, [free_lists + rcx*8]
    test    rax, rax
    jz      .fresh
    mov     rdx, [rax]
    mov     [free_lists + rcx*8], rdx
    ret
.fresh:
    cmp     rdi, [chunk_left]
    jbe     .take
    push    rdi
    mov     edi, 1 << 21
    call    xalloc
    mov     [chunk], rax
    mov     qword [chunk_left], 1 << 21
    pop     rdi
.take:
    mov     rax, [chunk]
    add     [chunk], rdi
    sub     [chunk_left], rdi
    ret

; release: give back rsi, which is rdi bytes
release:
    call    block_class
    cmp     ecx, 15
    ja      .large
    mov     rax, [free_lists + rcx*8]
    mov     [rsi], rax
    mov     [free_lists + rcx*8], rsi
    ret
.large:
    xchg    rdi, rsi
    mov     eax, SYS_MUNMAP
    syscall
    ret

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

; getenv: rax = the value of the variable that rsi, with a "=", names, or 0
getenv:
    mov     r8, [opt_envp]
.variable:
    mov     rax, [r8]
    add     r8, 8
    test    rax, rax
    jz      .out
    xor     ecx, ecx
.byte:
    mov     dl, [rsi + rcx]
    test    dl, dl
    jz      .found
    cmp     dl, [rax + rcx]
    jne     .variable
    inc     ecx
    jmp     .byte
.found:
    add     rax, rcx
.out:
    ret

; ---------------------------------------------------------------------------
; Names and definitions
; ---------------------------------------------------------------------------

; find_symbol: rax = the name of rdx bytes at rsi, or 0 if there is none; also
; rcx = where it would go and r9d = its hash
find_symbol:
    mov     r9d, 2166136261
    xor     ecx, ecx
.hash:
    cmp     rcx, rdx
    jae     .hashed
    movzx   eax, byte [rsi + rcx]
    xor     r9d, eax
    imul    r9d, r9d, 16777619
    inc     rcx
    jmp     .hash
.hashed:
    mov     ecx, r9d
.probe:
    and     ecx, SYMBOLS - 1
    mov     rax, [symbols + rcx*8]
    test    rax, rax
    jz      .out
    cmp     [rax + S_HASH], r9d
    jne     .next
    cmp     [rax + S_LEN], rdx
    jne     .next
    push    rcx
    push    rsi
    lea     rdi, [rax + S_NAME]
    mov     rcx, rdx
    cmp     al, al
    repe    cmpsb
    pop     rsi
    pop     rcx
    je      .out
.next:
    inc     ecx
    jmp     .probe
.out:
    ret

; symbol: rax = the name of rdx bytes at rsi, which is made if necessary
symbol:
    call    find_symbol
    test    rax, rax
    jnz     .out
    push    rcx
    push    r9
    push    rsi
    push    rdx
    inc     qword [symbol_n]
    cmp     qword [symbol_n], SYMBOLS / 2
    ja      .many
    lea     rdi, [rdx + S_NAME]
    call    alloc
    pop     rcx
    pop     rsi
    pop     r9
    pop     rdx
    mov     [symbols + rdx*8], rax
    mov     qword [rax + S_DEF], 0
    mov     [rax + S_LEN], rcx
    mov     [rax + S_HASH], r9d
    mov     dword [rax + S_TRACED], 0
    lea     rdi, [rax + S_NAME]
    rep     movsb
.out:
    ret
.many:
    die     1, "too many macros"

; define: name rdi stands for the rdx bytes at rsi or, when rcx is not 0, for
; builtin rcx. push_definition keeps the old one behind it.
define:
    push    rdi
    push    rsi
    push    rdx
    push    rcx
    cmp     qword [rdi + S_DEF], 0
    je      .new
    call    pop_definition
.new:
    pop     rcx
    pop     rdx
    pop     rsi
    pop     rdi
push_definition:
    push    rbx
    mov     rbx, rdi
    push    rsi
    push    rcx
    push    rdx
    lea     rdi, [rdx + D_TEXT]
    call    alloc
    pop     rcx
    pop     rdx
    pop     rsi
    mov     [rax + D_BUILTIN], rdx
    mov     [rax + D_LEN], rcx
    mov     qword [rax + D_BUSY], 0
    lea     rdi, [rax + D_TEXT]
    rep     movsb
    mov     rdx, [rbx + S_DEF]
    mov     [rax + D_PREV], rdx
    mov     [rbx + S_DEF], rax
    pop     rbx
    ret

; pop_definition: drop the last definition of the name rdi
pop_definition:
    mov     rsi, [rdi + S_DEF]
    test    rsi, rsi
    jz      .out
    mov     rax, [rsi + D_PREV]
    mov     [rdi + S_DEF], rax
    mov     dword [rsi + D_DEAD], 1
    cmp     dword [rsi + D_BUSY], 0
    je      free_definition
.out:
    ret

free_definition:
    mov     rdi, [rsi + D_LEN]
    add     rdi, D_TEXT
    jmp     release

; undefine: drop all the definitions of the name rdi
undefine:
    cmp     qword [rdi + S_DEF], 0
    je      .out
    push    rdi
    call    pop_definition
    pop     rdi
    jmp     undefine
.out:
    ret

install_builtins:
    push    rbx
    push    r12
    mov     ebx, 1
.each:
    lea     r12, [rbx + rbx*2 - 3]
    lea     r12, [builtins + r12*8]     ;BI_SIZE is 24
    cmp     byte [opt_G], 0
    je      .wanted
    test    word [r12 + BI_BLIND], 2
    jnz     .skip
.wanted:
    mov     rdi, path_mem
    cmp     byte [opt_P], 0
    je      .plain
    mov     rsi, prefix_m4
    mov     ecx, 3
    rep     movsb
.plain:
    mov     rsi, [r12 + BI_NAME]
    movzx   ecx, word [r12 + BI_LEN]
    rep     movsb
    mov     rsi, path_mem
    mov     rdx, rdi
    sub     rdx, rsi
    call    symbol
    mov     rdi, rax
    xor     edx, edx
    mov     ecx, ebx
    call    push_definition
.skip:
    inc     ebx
    cmp     ebx, builtins_n
    jbe     .each
    mov     rsi, s_unix + 2             ;unix
    mov     edx, 4
    cmp     byte [opt_G], 0
    jne     .system
    mov     rsi, s_gnu
    mov     edx, 7
    call    symbol
    mov     rdi, rax
    xor     edx, edx
    xor     ecx, ecx
    call    push_definition
    mov     rsi, s_unix
    mov     edx, 8
.system:
    call    symbol
    mov     rdi, rax
    xor     edx, edx
    xor     ecx, ecx
    call    push_definition
    pop     r12
    pop     rbx
    ret

; ---------------------------------------------------------------------------
; Input
; ---------------------------------------------------------------------------

; peek: eax = the next byte, -1 at the end, 256 for a builtin. Input that is
; used up is taken off the stack.
peek:
    mov     rax, [r15 + F_CUR]
    cmp     rax, [r15 + F_END]
    jae     .ended
    movzx   eax, byte [rax]
    ret
.ended:
    mov     rax, [r15 + F_KIND]
    cmp     eax, K_BOTTOM
    je      .bottom
    cmp     eax, K_DEF
    je      .builtin
    call    pop_input
    jmp     peek
.bottom:
    mov     eax, -1
    ret
.builtin:
    mov     eax, 256
    ret

; getc: the same, and go past it
getc:
    call    peek
    cmp     eax, 256
    jae     .out
    inc     qword [r15 + F_CUR]
    cmp     eax, 10
    je      .newline
.out:
    ret
.newline:
    cmp     qword [r15 + F_KIND], K_FILE
    jne     .out
    inc     qword [r15 + F_LINE]
    ret

pop_input:
    mov     rdi, [r15 + F_BASE]
    cmp     qword [r15 + F_KIND], K_FILE
    je      .file
    mov     [texts_end], rdi
    sub     r15, F_SIZE
    ret
.file:
    mov     rax, [r15 + F_NAME]
    mov     [last_name], rax
    mov     rsi, [r15 + F_MAPPED]
    mov     eax, SYS_MUNMAP
    syscall
    test    dword [debug], DB_INPUT
    jz      .popped
    call    input_ended
.popped:
    mov     qword [out_line], -1
    sub     r15, F_SIZE
    ret

; push_input: a new entry of kind rax, from rsi to rdx
push_input:
    add     r15, F_SIZE
    mov     rcx, [frames]
    add     rcx, ARENA - F_SIZE
    cmp     r15, rcx
    ja      slurp_oom
    mov     [r15 + F_CUR], rsi
    mov     [r15 + F_END], rdx
    mov     [r15 + F_KIND], rax
    mov     [r15 + F_BASE], rsi
    mov     rax, [call_line]            ;what a macro gives is all in its line
    mov     [r15 + F_LINE], rax
    ret

; push_file: put the contents of the descriptor rdi, called rsi, in front
push_file:
    push    rbx
    push    r12
    mov     rbx, rsi
    mov     r12, rdi
    mov     qword [slurp_ptr], 0
    call    slurp
    test    r12, r12
    jz      .read
    mov     eax, SYS_CLOSE
    mov     rdi, r12
    syscall
.read:
    test    dword [debug], DB_INPUT
    jz      .quiet
    call    input_begun
.quiet:
    mov     rax, [slurp_err]
    test    rax, rax
    jz      .push
    mov     rdi, rbx
    call    warn_errno
    mov     byte [status], 1
.push:
    mov     rsi, [slurp_ptr]
    mov     rdx, rsi
    add     rdx, [slurp_len]
    mov     eax, K_FILE
    call    push_input
    mov     rax, [slurp_cap]
    mov     [r15 + F_MAPPED], rax
    mov     [r15 + F_NAME], rbx
    mov     qword [r15 + F_LINE], 1
    mov     qword [out_line], -1
    pop     r12
    pop     rbx
    ret

; open_read: rax = a descriptor for the file rdi, or CF set and -errno
open_read:
    mov     eax, SYS_OPEN
    xor     esi, esi
    xor     edx, edx
    syscall
    cmp     rax, -4095
    cmc
    ret

; result_begin, result_byte, result_buf, result_push: what a macro gives is
; put together where it goes on the input stack
result_begin:
    cmp     qword [r15 + F_KIND], K_TEXT
    jne     .ready
    mov     rax, [r15 + F_CUR]
    cmp     rax, [r15 + F_END]
    jb      .ready
    call    pop_input                   ;so that recursion can go on forever
    jmp     result_begin
.ready:
    mov     rax, [texts_end]
    mov     [result], rax
    ret

result_byte:
    mov     [one_byte], al
    mov     rsi, one_byte
    mov     edx, 1
result_buf:
    mov     rdi, [result]
    lea     rax, [rdi + rdx]
    mov     rcx, [texts]
    add     rcx, ARENA
    cmp     rax, rcx
    ja      slurp_oom
    mov     [result], rax
    mov     rcx, rdx
    rep     movsb
    ret

result_push:
    mov     rsi, [texts_end]
    mov     rdx, [result]
    cmp     rsi, rdx
    jae     .out
    mov     [texts_end], rdx
    mov     eax, K_TEXT
    call    push_input
.out:
    ret

; result_quoted: the rdx bytes at rsi with quotes around them
result_quoted:
    push    rsi
    push    rdx
    mov     rsi, [lquote]
    mov     rdx, [lquote + 8]
    call    result_buf
    pop     rdx
    pop     rsi
    call    result_buf
    mov     rsi, [rquote]
    mov     rdx, [rquote + 8]
    jmp     result_buf

; result_int: the number rax
result_int:
    call    itoa
    jmp     result_buf

; itoa: rsi, rdx = the number rax in decimal
itoa:
    mov     r8, rax
    mov     rsi, itoa_mem + 40
    mov     ecx, 10
    test    rax, rax
    jns     .digit
    neg     rax
.digit:
    xor     edx, edx
    div     rcx
    add     dl, '0'
    dec     rsi
    mov     [rsi], dl
    test    rax, rax
    jnz     .digit
    test    r8, r8
    jns     .out
    dec     rsi
    mov     byte [rsi], '-'
.out:
    mov     edx, itoa_mem + 40
    sub     rdx, rsi
    mov     byte [itoa_mem + 40], 0
    ret

; set_delimiter: the delimiter rdi is now the rdx bytes at rsi
set_delimiter:
    push    rdi
    push    rsi
    push    rdx
    mov     rdi, rdx
    call    alloc
    pop     rcx
    pop     rsi
    pop     rdx
    push    qword [rdx]
    push    qword [rdx + 8]
    mov     [rdx], rax
    mov     [rdx + 8], rcx
    mov     rdi, rax
    rep     movsb
    pop     rdi
    pop     rsi
    test    rsi, rsi
    jnz     release
    ret

default_quotes:
    mov     rdi, lquote
    mov     rsi, d_lquote
    mov     edx, 1
    call    set_delimiter
default_rquote:
    mov     rdi, rquote
    mov     rsi, d_rquote
    mov     edx, 1
    jmp     set_delimiter

; match: is the delimiter rdi next? Then go past it and set CF.
match:
    cmp     qword [rdi + 8], 0
    je      .no
    push    rdi
    call    peek
    pop     rdi
    mov     rcx, [rdi]
    cmp     eax, 256
    jae     .no
    cmp     al, [rcx]
    jne     .no
    push    rbx
    push    r12
    mov     rbx, rdi
    xor     r12d, r12d
.byte:
    call    getc
    inc     r12
    cmp     r12, [rbx + 8]
    jae     .yes
    call    peek
    mov     rcx, [rbx]
    cmp     eax, 256
    jae     .differs
    cmp     al, [rcx + r12]
    je      .byte
.differs:                               ;put it back
    call    result_begin
    mov     rsi, [rbx]
    mov     rdx, r12
    call    result_buf
    call    result_push
    pop     r12
    pop     rbx
.no:
    clc
    ret
.yes:
    pop     r12
    pop     rbx
    stc
    ret

; token_byte, token_buf: add to the token
token_byte:
    mov     rcx, [token_len]
    cmp     rcx, ARENA
    jae     slurp_oom
    mov     rdx, [token]
    mov     [rdx + rcx], al
    inc     qword [token_len]
    ret
token_buf:
    mov     rcx, rdx
    mov     rdi, [token_len]
    add     rdx, rdi
    cmp     rdx, ARENA
    ja      slurp_oom
    mov     [token_len], rdx
    add     rdi, [token]
    rep     movsb
    ret

; word_char: CF set when eax can be in a name, ZF also when it is a digit
word_char:
    lea     ecx, [rax - '0']
    cmp     ecx, 10
    jb      .digit
    cmp     eax, '_'
    je      .letter
    mov     ecx, eax
    or      ecx, 0x20
    sub     ecx, 'a'
    cmp     ecx, 26
    jae     .no
.letter:
    or      ecx, 1
    stc
    ret
.digit:
    cmp     eax, eax
    stc
    ret
.no:
    clc
    ret

; next_token: eax = what comes next, and [token] holds it
next_token:
    mov     qword [token_len], 0
    call    peek
    mov     rcx, [r15 + F_LINE]
    cmp     qword [r15 + F_KIND], K_BOTTOM
    je      .line_known
    mov     [token_line], rcx
.line_known:
    cmp     eax, 256
    je      .builtin
    ja      .eof
    push    rax
    mov     rdi, lcomment
    call    match
    pop     rax
    jc      .comment
    call    word_char
    jnc     .no_word
    jz      .no_word
.word:
    call    getc
    call    token_byte
    call    peek
    cmp     eax, 256
    jae     .worded
    call    word_char
    jc      .word
.worded:
    mov     eax, T_WORD
    ret
.no_word:
    mov     rdi, lquote
    call    match
    jc      .string
    call    getc
    call    token_byte
    mov     eax, T_CHAR
    ret
.eof:
    mov     eax, T_EOF
    ret
.builtin:
    mov     rax, [r15 + F_CUR]
    mov     [token_def], rax
    call    pop_input
    mov     eax, T_DEF
    ret

.comment:
    mov     rsi, [lcomment]
    mov     rdx, [lcomment + 8]
    call    token_buf
.comment_byte:
    mov     rdi, rcomment
    call    match
    jc      .commented
    call    .inside
    mov     rsi, msg_eocom
    jnc     .comment_byte
    jmp     fatal
.commented:
    mov     rsi, [rcomment]
    mov     rdx, [rcomment + 8]
    call    token_buf
    mov     eax, T_TEXT
    ret

.string:
    push    rbx
    xor     ebx, ebx                    ;quotes inside
.string_byte:
    mov     rdi, rquote
    call    match
    jc      .close
    mov     rdi, lquote
    call    match
    jc      .open
    call    .inside
    mov     rsi, msg_eostr
    jnc     .string_byte
    jmp     fatal
.open:
    inc     rbx
    mov     rsi, [lquote]
    mov     rdx, [lquote + 8]
    call    token_buf
    jmp     .string_byte
.close:
    dec     rbx
    js      .closed
    mov     rsi, [rquote]
    mov     rdx, [rquote + 8]
    call    token_buf
    jmp     .string_byte
.closed:
    pop     rbx
    mov     eax, T_TEXT
    ret

.inside:                                ;add one byte; CF set at the end
    call    getc
    cmp     eax, 256
    je      .skip
    ja      .out
    call    token_byte
    clc
    ret
.skip:
    call    pop_input
    clc
    ret
.out:
    stc
    ret

; ---------------------------------------------------------------------------
; Output
; ---------------------------------------------------------------------------

; put: the rdx bytes at rsi go to the argument that is being read or, if there
; is none, to the output
put:
    cmp     qword [collecting], 0
    je      emit
    mov     rdi, [arg_end]
    lea     rax, [rdi + rdx + 1]
    mov     rcx, [arg_text]
    add     rcx, ARENA
    cmp     rax, rcx
    ja      slurp_oom
    dec     rax
    mov     [arg_end], rax
    mov     rcx, rdx
    rep     movsb
    ret

; emit: the rdx bytes at rsi go to the current diversion
emit:
    cmp     byte [opt_s], 0
    jne     emit_lines
emit_plain:
    cmp     qword [div_now], 0
    je      out_buf
    jl      .out
    mov     r8, [div_entry]
    mov     rax, [r8 + V_LEN]
    add     rax, rdx
    cmp     rax, [r8 + V_CAP]
    ja      .grow
.copy:
    mov     rdi, [r8 + V_TEXT]
    add     rdi, [r8 + V_LEN]
    mov     [r8 + V_LEN], rax
    mov     rcx, rdx
    rep     movsb
.out:
    ret
.grow:
    push    rsi
    push    rdx
    push    rax
    mov     rdi, [r8 + V_CAP]
    test    rdi, rdi
    jnz     .double
    mov     edi, 32768
.double:
    add     rdi, rdi
    cmp     rdi, rax
    jb      .double
    push    rdi
    mov     rdx, rdi
    mov     rdi, [r8 + V_TEXT]
    test    rdi, rdi
    jz      .first
    mov     rsi, [r8 + V_CAP]
    mov     r10d, SLURP_MAYMOVE
    mov     eax, SYS_MREMAP
    syscall
    cmp     rax, -4095
    jae     slurp_oom
    jmp     .grown
.first:
    mov     rdi, rdx
    call    xalloc
.grown:
    mov     r8, [div_entry]
    mov     [r8 + V_TEXT], rax
    pop     qword [r8 + V_CAP]
    pop     rax
    pop     rdx
    pop     rsi
    jmp     .copy

; emit_lines: the same with -s. A #line line goes in front of a line that is not
; the one after the last line.
emit_lines:
    push    rbx
    push    r12
    mov     rbx, rsi
    lea     r12, [rsi + rdx]
    cmp     qword [div_now], 0
    jl      .out
    cmp     byte [in_line], 0
    jne     .part
    mov     byte [in_line], 1
    inc     qword [out_line]
    mov     rax, [out_line]
    cmp     rax, [token_line]
    je      .part
    mov     rsi, s_line
    mov     edx, 6
    call    emit_plain
    mov     rax, [token_line]
    call    itoa
    call    emit_plain
    cmp     qword [out_line], 1
    jge     .known
    call    input_name
    test    rsi, rsi
    jz      .known
    push    rsi
    mov     rsi, .open
    mov     edx, 2
    call    emit_plain
    pop     rsi
    call    length
    call    emit_plain
    mov     rsi, .open + 1
    mov     edx, 1
    call    emit_plain
.known:
    mov     rsi, d_newline
    mov     edx, 1
    call    emit_plain
    mov     rax, [token_line]
    mov     [out_line], rax
.part:                                  ;one line of the text
    cmp     rbx, r12
    jae     .out
    cmp     byte [in_line], 0
    jne     .find
    mov     byte [in_line], 1
    inc     qword [out_line]
.find:
    mov     rdi, rbx
    mov     rcx, r12
    sub     rcx, rbx
    mov     al, 10
    repne   scasb
    jne     .print
    mov     byte [in_line], 0
.print:
    mov     rsi, rbx
    mov     rdx, rdi
    sub     rdx, rbx
    mov     rbx, rdi
    call    emit_plain
    jmp     .part
.out:
    pop     r12
    pop     rbx
    ret
section .rodata
.open:
    db      ' "'
section .text

; input_name: rsi = the file that is read, or 0
input_name:
    mov     rax, r15
.entry:
    cmp     qword [rax + F_KIND], K_FILE
    je      .found
    cmp     qword [rax + F_KIND], K_WRAP
    je      .found
    cmp     qword [rax + F_KIND], K_BOTTOM
    je      .none
    sub     rax, F_SIZE
    jmp     .entry
.found:
    mov     rsi, [rax + F_NAME]
    ret
.none:
    mov     rsi, [last_name]
    ret

; find_diversion: rax = the entry of diversion rdi, or CF set and the one that
; it would be in front of
find_diversion:
    mov     rax, [diversions]
    mov     rcx, [div_count]
    shl     rcx, 5                      ;V_SIZE
    add     rcx, rax
.next:
    cmp     rax, rcx
    jae     .none
    cmp     [rax + V_NUMBER], rdi
    jge     .here
    add     rax, V_SIZE
    jmp     .next
.here:
    je      .out
.none:
    stc
    ret
.out:
    clc
    ret

; undivert: add the diversion in the entry rdi to the current one
undivert:
    cmp     rdi, [div_entry]
    jne     .other
    cmp     qword [div_now], 0
    jg      .out
.other:
    mov     rsi, [rdi + V_TEXT]
    mov     rdx, [rdi + V_LEN]
    mov     qword [rdi + V_LEN], 0
    mov     qword [out_line], -1
    test    rdx, rdx
    jnz     emit_plain
.out:
    ret

undivert_all:
    push    rbx
    push    r12
    mov     rbx, [diversions]
    mov     r12, [div_count]
.next:
    test    r12, r12
    jz      .out
    mov     rdi, rbx
    call    undivert
    add     rbx, V_SIZE
    dec     r12
    jmp     .next
.out:
    pop     r12
    pop     rbx
    ret

; ---------------------------------------------------------------------------
; Messages
; ---------------------------------------------------------------------------

; where: "m4:FILE:LINE: "
where:
    call    out_flush
    cmp     qword [fatal_level], 0
    je      .harmless
    mov     byte [status], 1
.harmless:
    mov     rsi, msg_m4
    call    err_str
    mov     rbx, r15
.file:
    mov     rax, [rbx + F_KIND]
    cmp     eax, K_FILE
    je      .found
    cmp     eax, K_WRAP
    je      .found
    cmp     eax, K_BOTTOM
    je      .bottom
    sub     rbx, F_SIZE
    jmp     .file
.bottom:                                ;it has just ended
    mov     rsi, [last_name]
    test    rsi, rsi
    jnz     .name
    jmp     .none
.found:
    mov     rsi, [rbx + F_NAME]
.name:
    call    err_str
    mov     rsi, msg_colon
    call    err_str
    mov     rax, [call_line]
    call    itoa
    call    err_str
    mov     rsi, msg_colon
    call    err_str
.none:
    mov     rsi, msg_blank
    jmp     err_str

fatal:
    push    rsi
    mov     rax, [token_line]
    mov     [call_line], rax
    call    where
    pop     rsi
    call    err_str
    mov     rsi, msg_nl
    call    err_str
    finish  1

; complain: message rsi about the current builtin
complain:
    cmp     byte [opt_Q], 0
    je      .wanted
    cmp     rsi, msg_few
    je      unwanted
    cmp     rsi, msg_many
    je      unwanted
.wanted:
    push    rbx
    push    rsi
    call    where
    mov     rsi, [rsp]
    call    err_str
    mov     rsi, msg_bi
    call    err_str
    mov     rax, [builtin_now]
    mov     rsi, [rax + BI_NAME]
    call    err_str
    mov     rsi, msg_quote
    cmp     qword [rsp], msg_many
    jne     .end
    mov     rsi, msg_ignored
.end:
    call    err_str
    mov     rsi, msg_nl
    call    err_str
    pop     rsi
    pop     rbx
warned:                                 ;after a message
    cmp     qword [fatal_level], 2
    jae     .stop
    ret
.stop:
    finish  1

unwanted:
    ret

; complain_of: message rsi, the string rdx, and rcx
complain_of:
    push    rbx
    push    rcx
    push    rdx
    push    rsi
    call    where
    pop     rsi
    call    err_str
    pop     rsi
    call    err_str
    pop     rsi
    call    err_str
    mov     rsi, msg_nl
    call    err_str
    pop     rbx
    jmp     warned

; err_buf: the rdx bytes at rsi to standard error
err_buf:
    mov     edi, STDERR_FILENO
    jmp     write_all

; ---------------------------------------------------------------------------
; Expansion
; ---------------------------------------------------------------------------

expand_all:
    call    next_token
    test    eax, eax
    jz      .out
    call    expand
    jmp     expand_all
.out:
    ret

; expand: deal with the token of kind eax
expand:
    cmp     eax, T_DEF                  ;only as an argument
    je      .out
    mov     rsi, [token]
    mov     rdx, [token_len]
    cmp     eax, T_WORD
    jne     put
    call    find_symbol
    test    rax, rax
    jz      .text
    mov     rdi, [rax + S_DEF]
    test    rdi, rdi
    jz      .text
    mov     rcx, [rdi + D_BUILTIN]
    test    rcx, rcx
    jz      .call
    lea     rcx, [rcx + rcx*2 - 3]
    test    word [builtins + rcx*8 + BI_BLIND], 1
    jz      .call
    push    rax
    call    peek
    cmp     eax, '('
    pop     rax
    je      .call
.text:
    mov     rsi, [token]
    mov     rdx, [token_len]
    jmp     put
.call:
    mov     rdi, rax
    jmp     call_macro
.out:
    ret

; call_macro: read the arguments of the macro with the name rdi, and put what
; it gives in front of the input
call_macro:
    push    rbx
    push    rbp
    push    r12
    push    r13
    push    r14
    push    qword [call_line]
    push    qword [call_name]
    push    qword [abase]
    push    qword [argc]
    mov     rbx, rdi
    mov     r12, [rdi + S_DEF]
    inc     dword [r12 + D_BUSY]
    mov     r13, [arg_next]
    mov     r14, [arg_end]
    mov     rax, [token_line]
    mov     [call_line], rax
    call    input_name
    mov     [call_name], rsi
    inc     qword [depth]
    cmp     qword [depth], MAX_DEPTH
    mov     rsi, msg_deep
    ja      fatal
    mov     rax, [limit]
    test    rax, rax
    jz      .unlimited
    cmp     [depth], rax
    ja      too_deep
.unlimited:
    inc     qword [call_id]
    push    qword [call_id]
    mov     eax, [rbx + S_TRACED]
    mov     ebp, [debug]
    and     ebp, DB_ALL
    or      ebp, eax                    ;not 0 when it is traced
    jz      .untraced
    test    dword [debug], DB_CALL
    jz      .untraced
    mov     rdi, [rsp]
    call    trace_before
.untraced:
    lea     rax, [rbx + S_NAME]
    mov     [r13 + A_TEXT], rax
    mov     rax, [rbx + S_LEN]
    mov     [r13 + A_LEN], rax
    mov     qword [r13 + A_BUILTIN], 0
    add     qword [arg_next], A_SIZE
    call    peek
    cmp     eax, '('
    jne     .collected
    call    getc
    inc     qword [collecting]
.argument:
    call    read_argument
    cmp     al, ','
    je      .argument
    dec     qword [collecting]
.collected:
    mov     [abase], r13
    mov     rax, [arg_next]
    sub     rax, r13
    xor     edx, edx
    mov     ecx, A_SIZE
    div     rcx
    mov     [argc], rax
    test    ebp, ebp
    jz      .run
    mov     rdi, [rsp]
    call    trace_call
.run:
    push    r12
    push    r13
    push    r14
    call    result_begin
    push    rbp
    mov     rdi, r12
    call    run_definition
    pop     rbp
    test    ebp, ebp
    jz      .push
    mov     rdi, [rsp + 24]
    call    trace_after
.push:
    call    result_push
    pop     r14
    pop     r13
    pop     r12
    add     rsp, 8                      ;its number
    mov     [arg_next], r13
    mov     [arg_end], r14
    dec     qword [depth]
    dec     dword [r12 + D_BUSY]
    jnz     .out
    cmp     dword [r12 + D_DEAD], 0
    je      .out
    mov     rsi, r12
    call    free_definition
.out:
    pop     qword [argc]
    pop     qword [abase]
    pop     qword [call_name]
    pop     qword [call_line]
    pop     r14
    pop     r13
    pop     r12
    pop     rbp
    pop     rbx
    ret

too_deep:
    push    rax
    call    where
    mov     rsi, msg_limit1
    call    err_str
    pop     rax
    call    itoa
    call    err_str
    mov     rsi, msg_limit2
    call    err_str
    mov     rsi, msg_nl
    call    err_str
    finish  1

; ---------------------------------------------------------------------------
; Traces
; ---------------------------------------------------------------------------

; debug_str, debug_buf: add the string rsi, or the rdx bytes there, to the trace
debug_str:
    call    length
debug_buf:
    mov     rdi, [debug_end]
    mov     rcx, [debug_mem]
    add     rcx, ARENA
    sub     rcx, rdi
    cmp     rdx, rcx
    ja      slurp_oom
    mov     rcx, rdx
    rep     movsb
    mov     [debug_end], rdi
    ret

; debug_write: end the line and write it
debug_write:
    mov     rsi, d_newline
    mov     edx, 1
    call    debug_buf
debug_flush:
    call    out_flush
    mov     rsi, [debug_mem]
    mov     rdx, [debug_end]
    mov     [debug_end], rsi
    sub     rdx, rsi
    mov     rdi, [debug_fd]
    test    rdi, rdi
    js      .out
    jmp     write_all
.out:
    ret

; debug_head: string rsi, and with the flags f and l the place
debug_head:
    call    debug_str
    mov     rsi, [call_name]
    test    rsi, rsi
    jz      .out
    test    dword [debug], DB_FILE
    jz      .line
    call    debug_str
    mov     rsi, msg_colon
    call    debug_str
.line:
    test    dword [debug], DB_LINE
    jz      .out
    mov     rax, [call_line]
    call    itoa
    call    debug_buf
    mov     rsi, msg_colon
    call    debug_str
.out:
    ret

; debug_text: the rdx bytes at rsi with quotes, as the flags and -l say
debug_text:
    push    rsi
    push    rdx
    test    dword [debug], DB_QUOTE
    jz      .plain
    mov     rsi, [lquote]
    mov     rdx, [lquote + 8]
    call    debug_buf
.plain:
    mov     rdx, [rsp]
    mov     rsi, [rsp + 8]
    mov     rax, [arg_length]
    test    rax, rax
    jz      .whole
    cmp     rdx, rax
    jb      .whole
    mov     rdx, rax
    call    debug_buf
    mov     rsi, s_dots
    call    debug_str
    jmp     .close
.whole:
    call    debug_buf
.close:
    test    dword [debug], DB_QUOTE
    jz      .out
    mov     rsi, [rquote]
    mov     rdx, [rquote + 8]
    call    debug_buf
.out:
    pop     rdx
    pop     rsi
    ret

; trace_head: "m4trace: -1- id 5: name" with rdi = its number, rbx = name
trace_head:
    push    rdi
    mov     rsi, .name
    call    debug_head
    mov     rsi, .open
    call    debug_str
    mov     rax, [depth]
    call    itoa
    call    debug_buf
    mov     rsi, msg_trace2
    call    debug_str
    test    dword [debug], DB_ID
    jz      .no_id
    mov     rsi, s_id
    call    debug_str
    mov     rax, [rsp]
    call    itoa
    call    debug_buf
    mov     rsi, msg_space
    call    debug_str
.no_id:
    pop     rdi
    lea     rsi, [rbx + S_NAME]
    mov     rdx, [rbx + S_LEN]
    jmp     debug_buf
section .rodata
.name:
    db      "m4trace:", 0
.open:
    db      " -", 0
section .text

trace_before:
    call    trace_head
    mov     rsi, .dots
    call    debug_str
    jmp     debug_write
section .rodata
.dots:
    db      " ...", 0
section .text

trace_call:
    push    r12
    call    trace_head
    test    dword [debug], DB_ARGS
    jz      .no_args
    cmp     qword [argc], 1
    jbe     .no_args
    mov     rsi, .open
    call    debug_str
    mov     r12d, 1
.arg:
    mov     edi, r12d
    call    get_arg
    test    rcx, rcx
    jnz     .builtin
    call    debug_text
    jmp     .next
.builtin:
    lea     rcx, [rcx + rcx*2 - 3]
    push    qword [builtins + rcx*8 + BI_NAME]
    mov     rsi, msg_lt
    call    debug_str
    pop     rsi
    call    debug_str
    mov     rsi, msg_gt
    call    debug_str
.next:
    inc     r12
    cmp     r12, [argc]
    jae     .close
    mov     rsi, s_comma
    call    debug_str
    jmp     .arg
.close:
    mov     rsi, .open + 2
    call    debug_str
.no_args:
    pop     r12
    test    dword [debug], DB_CALL
    jz      .out
    mov     rsi, s_arrow
    call    debug_str
    mov     rsi, s_unknown
    call    debug_str
    jmp     debug_write
.out:                                   ;the rest comes with the result
    jmp     debug_swap
section .rodata
.open:
    db      "(", 0, ")", 0
section .text

; debug_swap: put the trace that waits away, or get it back
debug_swap:
    mov     rax, [debug_mem]
    xchg    rax, [pend_mem]
    mov     [debug_mem], rax
    mov     rax, [debug_end]
    xchg    rax, [pend_end]
    mov     [debug_end], rax
    ret

trace_after:
    mov     rax, [pend_end]
    cmp     rax, [pend_mem]
    je      .no_wait
    push    rdi
    call    debug_swap
    pop     rdi
.no_wait:
    test    dword [debug], DB_CALL
    jz      .expansion
    mov     rax, [debug_mem]            ;debugmode has only now set it
    mov     [debug_end], rax
    call    trace_head
    cmp     qword [argc], 1
    jbe     .expansion
    mov     rsi, s_args
    call    debug_str
.expansion:
    test    dword [debug], DB_EXPANSION
    jz      .end
    mov     rsi, [texts_end]
    mov     rdx, [result]
    sub     rdx, rsi
    jbe     .end
    push    rsi
    push    rdx
    mov     rsi, s_arrow
    call    debug_str
    pop     rdx
    pop     rsi
    call    debug_text
.end:
    jmp     debug_write

; input_begun, input_ended: the messages for the flag i; rbx = the new file
input_begun:
    push    qword [call_name]
    call    input_name
    mov     [call_name], rsi
    mov     rsi, msg_debug
    call    debug_head
    mov     rsi, msg_blank
    call    debug_str
    mov     rsi, msg_from
    call    debug_str
    mov     rsi, rbx
    call    debug_str
    pop     qword [call_name]
    jmp     debug_write
input_ended:
    push    qword [call_name]
    mov     rsi, [r15 + F_NAME]
    mov     [call_name], rsi
    push    rbx
    push    qword [call_line]
    mov     rax, [r15 + F_LINE]
    mov     [call_line], rax
    mov     rsi, msg_debug
    call    debug_head
    mov     rsi, msg_blank
    call    debug_str
    lea     rbx, [r15 - F_SIZE]
.entry:
    cmp     qword [rbx + F_KIND], K_BOTTOM
    je      .none
    cmp     qword [rbx + F_KIND], K_FILE
    je      .file
    sub     rbx, F_SIZE
    jmp     .entry
.none:
    mov     rsi, msg_ended
    call    debug_str
    jmp     .end
.file:
    mov     rsi, msg_back
    call    debug_str
    mov     rsi, [rbx + F_NAME]
    call    debug_str
    mov     rsi, msg_at_line
    call    debug_str
    mov     rax, [rbx + F_LINE]
    call    itoa
    call    debug_buf
.end:
    pop     qword [call_line]
    pop     rbx
    pop     qword [call_name]
    jmp     debug_write

; debug_bits: eax = the flags in the string rsi; CF set when one is unknown
debug_bits:
    mov     eax, DB_DEFAULT
    cmp     byte [rsi], 0
    je      .good
    xor     eax, eax
.next:
    mov     dl, [rsi]
    inc     rsi
    test    dl, dl
    jz      .good
    cmp     dl, 'V'
    je      .every
    xor     ecx, ecx
.look:
    cmp     dl, [debug_flags + rcx]
    je      .found
    inc     ecx
    cmp     ecx, 10
    jb      .look
    stc
    ret
.found:
    bts     eax, ecx
    jmp     .next
.every:
    mov     eax, DB_EVERY
    jmp     .next
.good:
    clc
    ret

; set_debug_file: traces go to the file rsi, or nowhere when it is ""; CF set and
; rax = -errno when that fails
set_debug_file:
    push    rsi
    mov     rdi, [debug_fd]
    cmp     rdi, STDERR_FILENO
    jbe     .closed
    mov     eax, SYS_CLOSE
    syscall
.closed:
    pop     rdi
    mov     qword [debug_fd], -1
    cmp     byte [rdi], 0
    je      .good
    mov     eax, SYS_OPEN
    mov     esi, O_WRONLY | O_CREAT | O_APPEND
    mov     edx, 0o666
    syscall
    test    rax, rax
    js      .failed
    mov     [debug_fd], rax
.good:
    clc
    ret
.failed:
    mov     qword [debug_fd], STDERR_FILENO
    stc
    ret

; fix_debug_option: "-d" and "--debug" alone are "-daeq", and "--debugfile" is
; "-o/dev/stderr", as getopt has no options with a value that can be missing.
; Preserves rsi, rdi, edx and ecx.
fix_debug_option:
    push    rsi
    push    rdi
    push    rdx
    push    rcx
    mov     rcx, [opt_argv]
.next:
    add     rcx, 8
    mov     rdi, [rcx]
    test    rdi, rdi
    jz      .out
    cmp     word [rdi], '--'
    jne     .short
    cmp     byte [rdi + 2], 0
    je      .out
    mov     rsi, .debugfile
    push    rcx
    call    streq
    pop     rcx
    mov     rax, .stderr
    je      .set
    mov     rsi, .debug
    push    rcx
    call    streq
    pop     rcx
    mov     rax, .flags
    je      .set
    mov     rsi, .warn
    push    rcx
    call    streq
    pop     rcx
    mov     rax, .quiet
    je      .set
    jmp     .next
.short:
    cmp     word [rdi], '-d'
    jne     .next
    cmp     byte [rdi + 2], 0
    jne     .next
    mov     rax, .flags
.set:
    mov     [rcx], rax
    jmp     .next
.out:
    pop     rcx
    pop     rdx
    pop     rdi
    pop     rsi
    ret
section .rodata
.debugfile:
    db      "--debugfile", 0
.debug:
    db      "--debug", 0
.warn:
    db      "--warn-macro-sequence", 0
.stderr:
    db      "-o/dev/stderr", 0
.flags:
    db      "-daeq", 0
.quiet:
    db      "-1", 0
section .text

; read_argument: add an argument to the table; al = what ended it, "," or ")"
read_argument:
    push    rbx
    push    r12
    push    r13
    mov     r12, [arg_end]              ;where it begins
    xor     ebx, ebx                    ;parentheses that are open
    xor     r13d, r13d                  ;builtin
.white:                                 ;before the argument it is dropped
    call    next_token
    cmp     eax, T_CHAR
    jne     .token
    mov     rcx, [token]
    movzx   ecx, byte [rcx]
    cmp     ecx, ' '
    je      .white
    sub     ecx, 9
    cmp     ecx, 5
    jb      .white
.token:
    cmp     eax, T_CHAR
    je      .char
    cmp     eax, T_EOF
    je      .eof
    cmp     eax, T_DEF
    je      .builtin
    call    expand
.next:
    call    next_token
    jmp     .token
.builtin:
    cmp     r12, [arg_end]
    jne     .next
    mov     r13, [token_def]
    jmp     .next
.char:
    mov     rcx, [token]
    mov     cl, [rcx]
    cmp     cl, '('
    je      .open
    cmp     cl, ')'
    je      .close
    cmp     cl, ','
    jne     .put
    test    ebx, ebx
    jz      .end
.put:
    mov     rsi, [token]
    mov     edx, 1
    call    put
    jmp     .next
.open:
    inc     ebx
    jmp     .put
.close:
    dec     ebx
    jns     .put
.end:
    mov     rdx, [arg_next]
    mov     rax, [arg_table]
    add     rax, ARENA - A_SIZE * 2
    cmp     rdx, rax
    ja      slurp_oom
    mov     [rdx + A_TEXT], r12
    mov     rax, [arg_end]
    mov     byte [rax], 0
    inc     qword [arg_end]
    sub     rax, r12
    mov     [rdx + A_LEN], rax
    jz      .typed
    xor     r13d, r13d                  ;there is text as well
.typed:
    mov     [rdx + A_BUILTIN], r13
    add     qword [arg_next], A_SIZE
    mov     al, cl
    pop     r13
    pop     r12
    pop     rbx
    ret
.eof:
    mov     rsi, msg_eoarg
    jmp     fatal

; get_arg: rsi, rdx = argument edi, or an empty string when there is none
get_arg:
    cmp     rdi, [argc]
    jae     .none
    lea     rdi, [rdi + rdi*2]
    mov     rax, [abase]
    lea     rax, [rax + rdi*8]          ;A_SIZE is 24
    mov     rsi, [rax + A_TEXT]
    mov     rdx, [rax + A_LEN]
    mov     rcx, [rax + A_BUILTIN]
    ret
.none:
    mov     rsi, one_byte + 7           ;always 0
    xor     edx, edx
    xor     ecx, ecx
    ret

; run_definition: do what the definition rdi says with the current arguments
run_definition:
    mov     rax, [rdi + D_BUILTIN]
    test    rax, rax
    jnz     run_builtin
    push    rbx
    push    r12
    lea     rbx, [rdi + D_TEXT]
    mov     r12, [rdi + D_LEN]
    add     r12, rbx
.text:
    mov     rsi, rbx
.byte:                                  ;up to the next "$"
    cmp     rbx, r12
    jae     .last
    cmp     byte [rbx], '$'
    je      .dollar
    inc     rbx
    jmp     .byte
.last:
    mov     rdx, rbx
    sub     rdx, rsi
    call    result_buf
    pop     r12
    pop     rbx
    ret
.dollar:
    mov     rdx, rbx
    sub     rdx, rsi
    call    result_buf
    inc     rbx
    cmp     rbx, r12
    jae     .literal
    movzx   eax, byte [rbx]
    cmp     al, '#'
    je      .count
    cmp     al, '*'
    je      .all
    cmp     al, '@'
    je      .quoted
    sub     eax, '0'
    cmp     eax, 9
    ja      .literal
    xor     edi, edi
.number:
    lea     rdi, [rdi + rdi*4]
    lea     rdi, [rax + rdi*2]
    cmp     rdi, 1 << 30
    jb      .small
    mov     rdi, 1 << 30
.small:
    inc     rbx
    cmp     byte [opt_G], 0             ;then $10 is $1 and a 0
    jne     .numbered
    cmp     rbx, r12
    jae     .numbered
    movzx   eax, byte [rbx]
    sub     eax, '0'
    cmp     eax, 9
    jbe     .number
.numbered:
    call    get_arg
    call    result_buf
    jmp     .text
.literal:
    mov     al, '$'
    call    result_byte
    jmp     .text
.count:
    inc     rbx
    mov     rax, [argc]
    dec     rax
    call    result_int
    jmp     .text
.all:
    inc     rbx
    mov     edi, 1
    xor     ebp, ebp
    call    result_args
    jmp     .text
.quoted:
    inc     rbx
    mov     edi, 1
    mov     ebp, 1
    call    result_args
    jmp     .text

; result_args: the arguments from edi on with commas, and quotes when ebp is 1
result_args:
    push    rbx
    mov     ebx, edi
.each:
    cmp     rbx, [argc]
    jae     .out
    mov     edi, ebx
    call    get_arg
    test    ebp, ebp
    jnz     .quoted
    call    result_buf
    jmp     .next
.quoted:
    call    result_quoted
.next:
    inc     rbx
    cmp     rbx, [argc]
    jae     .out
    mov     al, ','
    call    result_byte
    jmp     .each
.out:
    pop     rbx
    ret

; run_builtin: builtin rax; its code can use all registers but r15
run_builtin:
    push    rbx
    lea     rax, [rax + rax*2 - 3]
    lea     rbx, [builtins + rax*8]
    mov     [builtin_now], rbx
    movzx   eax, word [rbx + BI_MIN]
    cmp     [argc], rax
    jb      .few
    movzx   eax, word [rbx + BI_MAX]
    test    eax, eax
    jz      .call
    cmp     [argc], rax
    jbe     .call
    mov     rsi, msg_many
    call    complain
.call:
    call    [rbx + BI_CODE]
    pop     rbx
    ret
.few:
    mov     rsi, msg_few
    call    complain
    pop     rbx
    ret

; ---------------------------------------------------------------------------
; The builtins
; ---------------------------------------------------------------------------

do_file:
    mov     rax, r15
.entry:
    cmp     qword [rax + F_KIND], K_FILE
    je      .found
    cmp     qword [rax + F_KIND], K_WRAP
    je      .found
    cmp     qword [rax + F_KIND], K_BOTTOM
    je      .none
    sub     rax, F_SIZE
    jmp     .entry
.found:
    mov     rsi, [rax + F_NAME]
    call    length
    jmp     result_quoted
.none:
    xor     edx, edx
    jmp     result_quoted

do_program:
    mov     rsi, s_program
    mov     edx, 2
    jmp     result_quoted

do_line:
    mov     rax, [call_line]
    jmp     result_int

; find_builtin: edi = the number of the builtin that the rdx bytes at rsi name, or
; CF set
find_builtin:
    mov     edi, 1
.each:
    lea     rax, [rdi + rdi*2 - 3]
    lea     rax, [builtins + rax*8]
    movzx   ecx, word [rax + BI_LEN]
    cmp     rcx, rdx
    jne     .next
    push    rsi
    push    rdi
    mov     rdi, [rax + BI_NAME]
    repe    cmpsb
    pop     rdi
    pop     rsi
    je      .found
.next:
    inc     edi
    cmp     edi, builtins_n
    jbe     .each
    stc
    ret
.found:
    clc
    ret

do_builtin:
    arg     1
    call    find_builtin
    jnc     .found
    mov     rdx, rsi
    mov     rsi, msg_unknown
    mov     rcx, msg_quote
    jmp     complain_of
.found:
    call    drop_name
    mov     eax, edi
    jmp     run_builtin

; drop_name: the first argument is the name now
drop_name:
    add     qword [abase], A_SIZE
    dec     qword [argc]
    ret

do_indir:
    arg     1
    call    find_symbol
    test    rax, rax
    jz      .unknown
    mov     rdi, [rax + S_DEF]
    test    rdi, rdi
    jz      .unknown
    call    drop_name
    push    rdi                         ;it can be redefined by itself
    inc     dword [rdi + D_BUSY]
    call    run_definition
    pop     rsi
    dec     dword [rsi + D_BUSY]
    jnz     .out
    cmp     dword [rsi + D_DEAD], 0
    jne     free_definition
.out:
    ret
.unknown:
    mov     rdx, rsi
    mov     rsi, msg_undef
    mov     rcx, msg_quote
    jmp     complain_of

do_changecom:
    arg     1
    mov     rdi, lcomment
    push    rdx
    call    set_delimiter               ;without an argument there are none
    pop     rax
    test    rax, rax
    jz      .out
    arg     2
    mov     rdi, rcomment
    test    rdx, rdx
    jnz     set_delimiter
    mov     rsi, d_newline
    mov     edx, 1
    jmp     set_delimiter
.out:
    ret

do_changequote:
    cmp     qword [argc], 1
    je      default_quotes
    arg     1
    mov     rdi, lquote
    push    rdx
    call    set_delimiter
    pop     rbp
    arg     2
    mov     rdi, rquote
    test    rdx, rdx
    jnz     set_delimiter
    cmp     qword [argc], 2
    je      default_rquote
    test    rbp, rbp
    jnz     default_rquote
    jmp     set_delimiter

do_define:
    mov     rbp, define
    jmp     definition
do_pushdef:
    mov     rbp, push_definition
definition:
    arg     1
    call    symbol
    mov     rbx, rax
    arg     2
    mov     rdi, rbx
    jmp     rbp

do_undefine:
    mov     rbp, undefine
    jmp     each_name
do_popdef:
    mov     rbp, pop_definition
; each_name: call rbp with each of the names in the arguments that are known
each_name:
    mov     ebx, 1
.next:
    cmp     rbx, [argc]
    jae     .out
    mov     edi, ebx
    inc     ebx
    call    get_arg
    call    find_symbol
    test    rax, rax
    jz      .next
    mov     rdi, rax
    call    rbp
    jmp     .next
.out:
    ret

do_defn:
    mov     ebx, 1
.each:
    cmp     rbx, [argc]
    jae     .out
    mov     edi, ebx
    inc     ebx
    call    get_arg
    call    find_symbol
    test    rax, rax
    jz      .each
    mov     rdi, [rax + S_DEF]
    test    rdi, rdi
    jz      .each
    cmp     qword [rdi + D_BUILTIN], 0
    jne     .builtin
    lea     rsi, [rdi + D_TEXT]
    mov     rdx, [rdi + D_LEN]
    call    result_quoted
    jmp     .each
.builtin:                               ;only on its own
    cmp     qword [argc], 2
    jne     .each
    mov     rbp, [rdi + D_BUILTIN]
    mov     rsi, [texts_end]
    mov     rdx, rsi
    mov     eax, K_DEF
    call    push_input
    mov     [r15 + F_CUR], rbp
    mov     qword [r15 + F_END], 0
.out:
    ret

; int_arg: rax = argument edi as a number; CF set when it is not one
int_arg:
    call    get_arg
    test    rdx, rdx
    jz      .empty
    mov     cl, [rsi]
    cmp     cl, '-'
    je      .sign
    cmp     cl, '+'
    jne     .digits
.sign:
    inc     rsi
.digits:
    xor     eax, eax
    movzx   edx, byte [rsi]
    sub     edx, '0'
    cmp     edx, 9
    ja      .bad
.digit:
    movzx   edx, byte [rsi]
    sub     edx, '0'
    cmp     edx, 9
    ja      .ended
    lea     rax, [rax + rax*4]
    lea     rax, [rdx + rax*2]
    inc     rsi
    jmp     .digit
.ended:
    cmp     byte [rsi], 0
    jne     .bad
    cmp     cl, '-'
    jne     .signed
    neg     rax
.signed:
    movsxd  rax, eax
    clc
    ret
.empty:
    mov     rsi, msg_empty
    call    complain
    xor     eax, eax
    ret
.bad:
    mov     rsi, msg_number
    call    complain
    stc
    ret

do_incr:
    mov     edi, 1
    call    int_arg
    jc      .out
    inc     eax
    movsxd  rax, eax
    jmp     result_int
.out:
    ret

do_decr:
    mov     edi, 1
    call    int_arg
    jc      .out
    dec     eax
    movsxd  rax, eax
    jmp     result_int
.out:
    ret

do_divert:
    xor     eax, eax
    cmp     qword [argc], 1
    je      .number
    mov     edi, 1
    call    int_arg
    jc      .out
.number:
    cmp     rax, [div_now]
    je      .out
    mov     qword [out_line], -1
    mov     [div_now], rax
    test    rax, rax
    jle     .out
    mov     rdi, rax
    call    find_diversion
    jnc     .found
    push    rax                         ;make room for it
    mov     rsi, [diversions]
    mov     rcx, [div_count]
    shl     rcx, 5
    lea     rdx, [rcx + V_SIZE]
    cmp     rdx, ARENA
    ja      slurp_oom
    add     rsi, rcx
    mov     rcx, rsi
    sub     rcx, rax
    shr     rcx, 3
    sub     rsi, 8
    lea     rdi, [rsi + V_SIZE]
    std
    rep     movsq
    cld
    pop     rax
    inc     qword [div_count]
    mov     rdx, [div_now]
    mov     [rax + V_NUMBER], rdx
    xor     edx, edx
    mov     [rax + V_TEXT], rdx
    mov     [rax + V_LEN], rdx
    mov     [rax + V_CAP], rdx
.found:
    mov     [div_entry], rax
.out:
    ret

do_divnum:
    mov     rax, [div_now]
    jmp     result_int

do_undivert:
    cmp     qword [argc], 1
    je      undivert_all
    mov     ebx, 1
.each:
    cmp     rbx, [argc]
    jae     .out
    mov     edi, ebx
    inc     ebx
    call    get_arg
    test    rdx, rdx
    jz      .each
    xor     ecx, ecx
    cmp     byte [rsi], '-'
    sete    cl
    cmp     rcx, rdx
    je      .file
.digit:                                 ;other than a number it is a file
    movzx   eax, byte [rsi + rcx]
    sub     eax, '0'
    cmp     eax, 9
    ja      .file
    inc     rcx
    cmp     rcx, rdx
    jb      .digit
    lea     edi, [rbx - 1]
    call    int_arg
    jc      .each
    mov     rdi, rax
    call    find_diversion
    jc      .each
    mov     rdi, rax
    call    undivert
    jmp     .each
.no_file:
    mov     rsi, msg_number
    call    complain
    jmp     .each
.file:                                  ;copied, not scanned
    cmp     byte [opt_G], 0
    jne     .no_file
    call    find_file
    jc      .each
    mov     rbp, rax
    mov     qword [slurp_ptr], 0
    mov     rdi, rax
    call    slurp
    mov     eax, SYS_CLOSE
    mov     rdi, rbp
    syscall
    mov     rsi, [slurp_ptr]
    mov     rdx, [slurp_len]
    call    emit_plain
    mov     eax, SYS_MUNMAP
    mov     rdi, [slurp_ptr]
    mov     rsi, [slurp_cap]
    syscall
    jmp     .each
.out:
    ret

do_dnl:
    call    getc
    cmp     eax, 256
    je      .builtin
    ja      .out
    cmp     eax, 10
    jne     do_dnl
.out:
    jmp     result_begin                ;some of the input is gone
.builtin:
    call    pop_input
    jmp     do_dnl

do_dumpdef:
    call    out_flush
    cmp     qword [argc], 1
    je      .all
    mov     ebx, 1
.each:
    cmp     rbx, [argc]
    jae     .out
    mov     edi, ebx
    inc     ebx
    call    get_arg
    call    find_symbol
    test    rax, rax
    jz      .unknown
    cmp     qword [rax + S_DEF], 0
    je      .unknown
    mov     rdi, rax
    call    dump
    jmp     .each
.unknown:
    mov     rdx, rsi
    mov     rsi, msg_undef
    mov     rcx, msg_quote
    call    complain_of
    jmp     .each
.all:
    mov     rdi, [symbol_n]
    shl     rdi, 3
    call    xalloc
    mov     rdi, rax
    xor     esi, esi
    xor     ecx, ecx
.gather:
    mov     rax, [symbols + rcx*8]
    test    rax, rax
    jz      .none
    cmp     qword [rax + S_DEF], 0
    je      .none
    mov     [rdi + rsi*8], rax
    inc     rsi
.none:
    inc     ecx
    cmp     ecx, SYMBOLS
    jb      .gather
    mov     rbp, rsi
    mov     rdx, compare_names
    call    msort
    mov     rbx, rax
.next:
    mov     rdi, [rbx]
    add     rbx, 8
    call    dump
    dec     rbp
    jnz     .next
.out:
    ret

compare_names:
    mov     r8, [rdi + S_LEN]
    mov     r9, [rsi + S_LEN]
    mov     rcx, r8
    cmp     r9, r8
    cmovb   rcx, r9
    add     rdi, S_NAME
    add     rsi, S_NAME
.byte:
    test    rcx, rcx
    jz      .prefix
    dec     rcx
    mov     al, [rdi]
    cmp     al, [rsi]
    jne     .out
    inc     rdi
    inc     rsi
    jmp     .byte
.prefix:
    cmp     r8, r9
.out:
    ret

; dump: the name rdi and its definition to where traces go
dump:
    push    rbx
    mov     rbx, rdi
    lea     rsi, [rdi + S_NAME]
    mov     rdx, [rdi + S_LEN]
    call    debug_buf
    mov     rsi, msg_define
    call    debug_str
    mov     rbx, [rbx + S_DEF]
    mov     rax, [rbx + D_BUILTIN]
    test    rax, rax
    jnz     .builtin
    lea     rsi, [rbx + D_TEXT]
    mov     rdx, [rbx + D_LEN]
    push    qword [arg_length]          ;all of it
    mov     qword [arg_length], 0
    call    debug_text
    pop     qword [arg_length]
    jmp     .end
.builtin:
    lea     rax, [rax + rax*2 - 3]
    lea     rbx, [builtins + rax*8]
    mov     rsi, msg_lt
    call    debug_str
    mov     rsi, [rbx + BI_NAME]
    call    debug_str
    mov     rsi, msg_gt
    call    debug_str
.end:
    pop     rbx
    jmp     debug_write

do_errprint:
    call    out_flush
    mov     ebx, 1
.each:
    mov     edi, ebx
    call    get_arg
    call    err_buf
    inc     ebx
    cmp     rbx, [argc]
    jae     .out
    mov     rsi, msg_blank
    call    err_str
    jmp     .each
.out:
    ret

do_ifdef:
    arg     1
    call    find_symbol
    mov     edi, 3
    test    rax, rax
    jz      .give
    cmp     qword [rax + S_DEF], 0
    je      .give
    mov     edi, 2
.give:
; give_arg: argument edi is the result, whether it is a text or a builtin
give_arg:
    call    get_arg
    test    rcx, rcx
    jz      result_buf
    mov     rbp, rcx
    mov     rsi, [texts_end]
    mov     rdx, rsi
    mov     eax, K_DEF
    call    push_input
    mov     [r15 + F_CUR], rbp
    mov     qword [r15 + F_END], 0
    ret

do_ifelse:
    cmp     qword [argc], 2
    jbe     .out
    cmp     qword [argc], 4
    jae     .enough
    mov     rsi, msg_few
    jmp     complain
.enough:
    mov     rax, [argc]
    sub     rax, 6                      ;5 arguments, or 8, 11 ...
    js      .even
    xor     edx, edx
    mov     ecx, 3
    div     rcx
    test    edx, edx
    jnz     .even
    mov     rsi, msg_many
    call    complain
.even:
    mov     ebx, 1
.test:
    mov     edi, ebx
    call    get_arg
    mov     r8, rsi
    mov     rbp, rdx
    lea     edi, [rbx + 1]
    call    get_arg
    cmp     rdx, rbp
    jne     .differs
    mov     rdi, r8
    mov     rcx, rdx
    cmp     al, al
    repe    cmpsb
    jne     .differs
    lea     edi, [rbx + 2]
    jmp     give_arg
.differs:
    add     ebx, 3
    mov     rax, [argc]
    sub     rax, rbx                    ;arguments left
    jbe     .out
    cmp     rax, 2
    ja      .test
    mov     edi, ebx
    jmp     give_arg
.out:
    ret

do_include:
    arg     1
    call    find_file
    jmp     do_sinclude.found
do_sinclude:
    arg     1
    call    try_file
.found:
    jc      .out
    push    rax
    mov     rsi, [found_name]
    call    length
    push    rdx                         ;the name has to stay
    push    rsi
    lea     rdi, [rdx + 1]
    call    alloc
    pop     rsi
    pop     rcx
    inc     rcx
    mov     rdi, rax
    rep     movsb
    mov     rsi, rax
    pop     rdi
    jmp     push_file
.out:
    ret

; find_file: rax = a descriptor for the file rsi; CF set after a message when
; there is none
find_file:
    push    rsi
    call    try_file
    pop     rsi
    jnc     .path
    push    rbx
    push    rax
    push    rsi
    call    where
    mov     rsi, msg_open
    call    err_str
    pop     rsi
    call    err_str
    mov     rsi, msg_why
    call    err_str
    pop     rax
    call    err_reason
    mov     byte [status], 1
    pop     rbx
    stc
.out:
    ret
.path:
    test    dword [debug], DB_PATH
    jz      .good
    cmp     [found_name], rsi
    je      .good
    push    rax
    push    rsi
    mov     rsi, msg_debug
    call    debug_head
    mov     rsi, msg_blank
    call    debug_str
    mov     rsi, msg_search
    call    debug_str
    pop     rsi
    call    debug_str
    mov     rsi, msg_found
    call    debug_str
    mov     rsi, [found_name]
    call    debug_str
    mov     rsi, msg_quote
    call    debug_str
    call    debug_write
    pop     rax
.good:
    clc
    ret

; err_reason: why, from the -errno in rax
err_reason:
    neg     rax
    mov     rcx, errno_table - 16
.entry:
    add     rcx, 16
    mov     rdx, [rcx]
    test    rdx, rdx
    jz      .found
    cmp     rdx, rax
    jne     .entry
.found:
    mov     rsi, [rcx + 8]
    call    err_str
    mov     rsi, msg_nl
    jmp     err_str

; try_file: rax = a descriptor for the file rsi, also in the directories of -I
; and M4PATH, and [found_name] = its name; CF set and rax = -errno of the first try if there is none
try_file:
    push    rbx
    push    rbp
    push    r12
    push    r13
    mov     rbx, rsi
    mov     [found_name], rsi
    mov     rdi, rsi
    call    open_read
    jnc     .out
    mov     rbp, rax
    mov     qword [found_name], path_mem
    cmp     byte [rbx], '/'
    je      .none
    xor     r12d, r12d
.dir:
    cmp     r12, [dir_count]
    jae     .path
    mov     rax, [dirs]
    mov     rsi, [rax + r12*8]
    inc     r12
    call    length
    call    .join
    jc      .dir
    jmp     .out
.path:
    mov     r13, [m4path]
    test    r13, r13
    jz      .none
.element:
    mov     rsi, r13
.colon:
    mov     al, [r13]
    test    al, al
    jz      .ended
    inc     r13
    cmp     al, ':'
    jne     .colon
    lea     rdx, [r13 - 1]
    jmp     .try
.ended:
    mov     rdx, r13
.try:
    sub     rdx, rsi
    call    .join
    jnc     .out
    cmp     byte [r13], 0
    jne     .element
.none:
    mov     rax, rbp
    stc
.out:
    pop     r13
    pop     r12
    pop     rbp
    pop     rbx
    ret
.join:                                  ;the rdx bytes at rsi, "/", and rbx
    mov     r8, rsi
    mov     rcx, rdx
    mov     rsi, rbx
    call    length
    lea     rax, [rcx + rdx + 2]
    cmp     rax, 8192
    ja      .long
    mov     rdi, path_mem
    mov     rsi, r8
    test    rcx, rcx
    jz      .joined
    rep     movsb
    mov     byte [rdi], '/'
    inc     rdi
.joined:
    mov     rsi, rbx
    lea     rcx, [rdx + 1]
    rep     movsb
    mov     rdi, path_mem
    jmp     open_read
.long:
    stc
    ret

do_len:
    arg     1
    mov     rax, rdx
    jmp     result_int

do_index:
    cmp     qword [argc], 3
    jae     .enough
    mov     rsi, msg_few
    call    complain
.enough:
    arg     1
    mov     r8, rsi
    mov     r9, rdx
    arg     2
    xor     eax, eax
    sub     r9, rdx                     ;last place that is possible
.place:
    cmp     rax, r9
    jg      .none
    lea     rdi, [r8 + rax]
    push    rsi
    mov     rcx, rdx
    cmp     al, al
    repe    cmpsb
    pop     rsi
    je      result_int
    inc     rax
    jmp     .place
.none:
    mov     rax, -1
    jmp     result_int

do_substr:
    cmp     qword [argc], 3
    jae     .enough
    mov     rsi, msg_few
    call    complain
    arg     1
    jmp     result_buf
.enough:
    mov     edi, 2
    call    int_arg
    jc      .out
    mov     rbx, rax
    mov     ebp, 0x7FFFFFFF
    cmp     qword [argc], 4
    jb      .cut
    mov     edi, 3
    call    int_arg
    jc      .out
    mov     rbp, rax
.cut:
    arg     1
    test    rbx, rbx
    js      .out
    test    rbp, rbp
    jle     .out
    sub     rdx, rbx
    jle     .out
    add     rsi, rbx
    cmp     rdx, rbp
    jbe     result_buf
    mov     rdx, rbp
    jmp     result_buf
.out:
    ret

; range: rax = the next byte of the string rsi, where "a-c" is "abc", or -1.
; r9 is the last byte of the range that it is in, or -1, and r10 the previous
; byte of it.
range:
    cmp     r9, -1
    je      .plain
    cmp     r10, r9
    je      .over
    sbb     rax, rax                    ;-1 when it goes up
    and     eax, 2
    dec     rax
    add     r10, rax
    mov     rax, r10
    ret
.over:
    mov     r9, -1
.plain:
    movzx   eax, byte [rsi]
    test    eax, eax
    jz      .end
    inc     rsi
    cmp     byte [rsi], '-'
    jne     .out
    cmp     byte [rsi + 1], 0
    je      .out
    movzx   r9d, byte [rsi + 1]
    mov     r10, rax
    add     rsi, 2
.out:
    ret
.end:
    mov     rax, -1
    ret

do_translit:
    cmp     qword [argc], 3
    jae     .enough
    mov     rsi, msg_few
    call    complain
    arg     1
    jmp     result_buf
.enough:
    mov     rdi, seen
    xor     eax, eax
    mov     ecx, 32
    rep     stosq
    arg     3
    mov     r8, rsi                     ;to
    mov     r12, -1
    arg     2                           ;from
    mov     r9, -1
.pair:
    call    range
    cmp     rax, 0
    jl      .mapped
    mov     rbx, rax
    push    rsi                         ;the other string
    push    r9
    push    r10
    mov     rsi, r8
    mov     r9, r12
    mov     r10, r13
    call    range
    mov     r8, rsi
    mov     r12, r9
    mov     r13, r10
    pop     r10
    pop     r9
    pop     rsi
    cmp     byte [seen + rbx], 0        ;the first time counts
    jne     .pair
    mov     byte [seen + rbx], 1
    mov     [mapping + rbx], al
    test    rax, rax
    jns     .pair
    mov     byte [seen + rbx], 2        ;goes away
    jmp     .pair
.mapped:
    arg     1
    mov     rbx, [result]
    push    rdx
    call    result_buf                  ;change it in place
    pop     rdx
    mov     rsi, rbx
    lea     rdx, [rbx + rdx]
.byte:
    cmp     rsi, rdx
    jae     .done
    movzx   eax, byte [rsi]
    inc     rsi
    cmp     byte [seen + rax], 1
    jb      .same
    ja      .byte
    mov     al, [mapping + rax]
.same:
    mov     [rbx], al
    inc     rbx
    jmp     .byte
.done:
    mov     [result], rbx
    ret

do_shift:
    mov     edi, 2
    mov     ebp, 1
    jmp     result_args

do_m4exit:
    xor     eax, eax
    cmp     qword [argc], 1
    je      .exit
    mov     edi, 1
    call    int_arg
    jc      .bad
    cmp     rax, 255
    jbe     .exit
    mov     rsi, msg_exit
    call    complain
.bad:
    mov     eax, 1
.exit:
    test    eax, eax
    jnz     .now
    mov     al, [status]
.now:
    movzx   edi, al
    jmp     finish_rdi

do_m4wrap:
    mov     rbp, [result]               ;the arguments with blanks between
    mov     ebx, 1
.each:
    mov     edi, ebx
    call    get_arg
    call    result_buf
    inc     ebx
    cmp     rbx, [argc]
    jae     .joined
    mov     al, ' '
    call    result_byte
    jmp     .each
.joined:
    mov     rbx, [result]
    mov     [result], rbp
    sub     rbx, rbp
    lea     rdi, [rbx + 32]
    call    alloc
    mov     rcx, [call_name]
    mov     [rax + 16], rcx
    mov     rcx, [call_line]
    mov     [rax + 24], rcx
    mov     rcx, [wraps]
    mov     [rax], rcx
    mov     [rax + 8], rbx
    mov     [wraps], rax
    lea     rdi, [rax + 32]
    mov     rsi, rbp
    mov     rcx, rbx
    rep     movsb
    ret

do_mkstemp:
    arg     1
.x:                                     ;the X at the end are to be replaced
    test    rdx, rdx
    jz      .counted
    cmp     byte [rsi + rdx - 1], 'X'
    jne     .counted
    dec     rdx
    jmp     .x
.counted:
    mov     rbx, [result]
    call    result_buf
    arg     1
    lea     rcx, [rbx + rdx]
    sub     rcx, [result]
    cmp     rcx, 6                      ;or there are more of them now
    jae     .fill
    mov     ecx, 6
.fill:
    mov     rdx, rcx
    mov     rsi, sixty_x
    cmp     rdx, 60
    jbe     .some
    mov     edx, 60
.some:
    call    result_buf
    xor     eax, eax
    call    result_byte
    mov     r12, [result]
    sub     r12, 7                      ;where the letters go
    mov     r13d, 100                   ;tries
.try:
    mov     rdi, itoa_mem
    mov     esi, 6
    xor     edx, edx
    mov     eax, SYS_GETRANDOM
    syscall
    xor     ecx, ecx
.letter:
    movzx   eax, byte [itoa_mem + rcx]
    xor     edx, edx
    mov     r8d, 26
    div     r8d
    add     dl, 'a'
    mov     [r12 + rcx], dl
    inc     ecx
    cmp     ecx, 6
    jb      .letter
    mov     eax, SYS_OPEN
    mov     rdi, rbx
    mov     esi, O_RDWR | O_CREAT | O_EXCL
    mov     edx, 0o600
    syscall
    test    rax, rax
    jns     .made
    cmp     rax, -EEXIST
    jne     .fail
    dec     r13d
    jnz     .try
.fail:
    mov     [result], rbx
    push    rax
    call    where_keep
    mov     rsi, msg_temp
    call    err_str
    arg     1
    call    err_str
    mov     rsi, msg_why
    call    err_str
    pop     rax
    mov     byte [status], 1
    jmp     err_reason
.made:
    mov     rdi, rax
    mov     eax, SYS_CLOSE
    syscall
    lea     rdx, [r12 + 6]
    sub     rdx, rbx
    push    rdx
    lea     rdi, [rdx + 1]
    call    alloc
    mov     rdi, rax
    mov     rsi, rbx
    mov     rcx, [rsp]
    rep     movsb
    mov     [result], rbx
    mov     rsi, rax
    pop     rdx
    jmp     result_quoted

where_keep:
    push    rbx
    call    where
    pop     rbx
    ret

do_syscmd:
    call    out_flush
    mov     r12d, -1
    call    start_shell
    jmp     wait_shell

do_esyscmd:
    call    out_flush
    mov     eax, SYS_PIPE
    mov     rdi, pipe_fds
    syscall
    test    rax, rax
    js      shell_failed
    mov     r12d, [pipe_fds + 4]
    call    start_shell
    mov     eax, SYS_CLOSE
    mov     edi, r12d
    syscall
.read:
    mov     rsi, [result]
    mov     rdx, [texts]
    add     rdx, ARENA
    sub     rdx, rsi
    jz      slurp_oom
    mov     eax, SYS_READ
    mov     edi, [pipe_fds]
    syscall
    cmp     rax, -EINTR
    je      .read
    test    rax, rax
    jle     .end
    add     [result], rax
    jmp     .read
.end:
    mov     eax, SYS_CLOSE
    mov     edi, [pipe_fds]
    syscall
    jmp     wait_shell

shell_failed:
    xor     edi, edi
    call    warn_errno
    finish  1

; start_shell: run the first argument as a command, with r12d as its standard
; output unless that is -1; rbp = its process
start_shell:
    mov     eax, SYS_FORK
    syscall
    test    rax, rax
    js      shell_failed
    mov     rbp, rax
    jz      .child
    ret
.child:
    cmp     r12d, -1
    je      .run
    mov     eax, SYS_DUP2
    mov     edi, r12d
    mov     esi, STDOUT_FILENO
    syscall
    mov     eax, SYS_CLOSE
    mov     edi, r12d
    syscall
    mov     eax, SYS_CLOSE
    mov     edi, [pipe_fds]
    syscall
.run:
    arg     1
    push    0
    push    rsi
    push    s_c
    push    s_sh0
    mov     rsi, rsp
    mov     rdi, s_sh
    mov     rdx, [opt_envp]
    mov     eax, SYS_EXECVE
    syscall
    mov     eax, SYS_EXIT
    mov     edi, 127
    syscall

; wait_shell: until process rbp ends, for sysval
wait_shell:
    mov     eax, SYS_WAIT4
    mov     rdi, rbp
    mov     rsi, wait_status
    xor     edx, edx
    xor     r10d, r10d
    syscall
    cmp     rax, -EINTR
    je      wait_shell
    mov     eax, [wait_status]
    mov     ecx, eax
    and     ecx, 0x7F
    jnz     .signal
    shr     eax, 8
    and     eax, 0xFF
    mov     [sysval], rax
    ret
.signal:
    shl     ecx, 8
    mov     [sysval], rcx
    ret

do_sysval:
    mov     rax, [sysval]
    jmp     result_int

do_traceon:
    mov     r12d, 1
    jmp     do_traceoff.set
do_traceoff:
    xor     r12d, r12d
.set:
    cmp     qword [argc], 1
    jne     .named
    xor     ecx, ecx                    ;all there are
.every:
    mov     rax, [symbols + rcx*8]
    test    rax, rax
    jz      .none
    mov     edx, r12d
    test    edx, edx
    jz      .mark
    cmp     qword [rax + S_DEF], 0
    je      .none
.mark:
    mov     [rax + S_TRACED], edx
.none:
    inc     ecx
    cmp     ecx, SYMBOLS
    jb      .every
.out:
    ret
.named:
    mov     ebx, 1
.each:
    cmp     rbx, [argc]
    jae     .out
    mov     edi, ebx
    inc     ebx
    call    get_arg
    call    symbol
    mov     [rax + S_TRACED], r12d
    jmp     .each

; do_debugmode: "FLAGS" sets them, "+FLAGS" and "-FLAGS" change some
do_debugmode:
    cmp     qword [argc], 1
    je      .none
    arg     1
    mov     rbx, rsi
    mov     r12b, [rsi]
    cmp     r12b, '+'
    je      .change
    cmp     r12b, '-'
    je      .change
    call    debug_bits
    jc      .bad
    mov     [debug], eax
    ret
.none:
    mov     dword [debug], 0
    ret
.change:
    inc     rsi
    call    debug_bits
    jc      .bad
    cmp     r12b, '-'
    je      .remove
    or      [debug], eax
    ret
.remove:
    not     eax
    and     [debug], eax
    ret
.bad:
    mov     rdx, rbx
    mov     rsi, msg_flags
    mov     rcx, msg_quote
    jmp     complain_of

do_debugfile:
    arg     1
    cmp     qword [argc], 1
    je      .standard
    call    set_debug_file
    jnc     .out
    push    rax
    call    where_keep
    mov     rsi, msg_trace_to
    call    err_str
    arg     1
    call    err_str
    mov     rsi, msg_why
    call    err_str
    pop     rax
    jmp     err_reason
.standard:
    mov     rdi, [debug_fd]
    mov     qword [debug_fd], STDERR_FILENO
    cmp     rdi, STDERR_FILENO
    jle     .out
    mov     eax, SYS_CLOSE
    syscall
.out:
    ret

; ---------------------------------------------------------------------------
; Regular expressions
; ---------------------------------------------------------------------------

; pattern: rax = the program for the rdx bytes at rsi, which is kept for the next
; time; CF set after a message
pattern:
    push    rbx
    push    r12
    push    r13
    mov     r12, rsi
    mov     r13, rdx
    mov     eax, 5381
    xor     ecx, ecx
.hash:
    cmp     rcx, rdx
    jae     .hashed
    movzx   edi, byte [rsi + rcx]
    imul    eax, eax, 33
    add     eax, edi
    inc     rcx
    jmp     .hash
.hashed:
    mov     ebx, eax
    imul    ebx, ebx, 0x9E3779B1
    shr     ebx, 26                     ;32 - 26 bits are PATTERNS
    shl     ebx, 5
    add     rbx, patterns
    mov     rax, [rbx + 24]
    test    rax, rax
    jz      .new
    cmp     [rbx + 16], r13
    jne     .other
    mov     rdi, [rbx + 8]
    mov     rcx, r13
    cmp     al, al
    repe    cmpsb
    jne     .other
.found:
    mov     rcx, [rbx]
    mov     [rx_now_groups], rcx
    clc
    jmp     .out
.other:                                 ;it takes the place of another one
    mov     rdi, [rbx + 24]
    mov     rsi, RX_MAX_STEPS * rx_step.size
    mov     eax, SYS_MUNMAP
    syscall
    mov     qword [rbx + 24], 0
    mov     rsi, [rbx + 8]
    mov     rdi, [rbx + 16]
    inc     rdi
    call    release
.new:
    lea     rdi, [r13 + 1]
    call    alloc
    mov     [rbx + 8], rax
    mov     [rbx + 16], r13
    mov     rdi, rax
    mov     rsi, r12
    mov     rcx, r13
    rep     movsb
    mov     rsi, [rbx + 8]
    mov     rdx, r13
    mov     edi, RX_EMACS | RX_LINES
    call    rx_compile
    jc      .bad
    mov     [rbx + 24], rax
    mov     ecx, [rx_groups]
    mov     [rbx], rcx
    jmp     .found
.bad:
    push    rsi
    call    where_keep
    mov     rsi, msg_regex
    call    err_str
    mov     rsi, r12
    call    err_str
    mov     rsi, msg_regex2
    call    err_str
    pop     rsi
    call    err_str
    mov     rsi, msg_nl
    call    err_str
    stc
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret

; do_regexp: TEXT, EXPRESSION gives where it matches; with a REPLACEMENT that is
; the result, with parts of the match in it
do_regexp:
    cmp     qword [argc], 2
    je      .blank
    arg     2
    call    pattern
    jc      .out
    mov     [rx_now], rax
    arg     1
    mov     rdi, [rx_now]
    xor     ecx, ecx
    call    rx_search
    jc      .none
    cmp     qword [argc], 4
    jae     .replace
    mov     rax, [rx_caps]
    jmp     result_int
.replace:
    arg     1
    mov     rbx, rsi
    jmp     substitute
.none:
    cmp     qword [argc], 4
    jae     .out
    mov     rax, -1
    jmp     result_int
.blank:
    mov     rsi, msg_few
    call    complain
    xor     eax, eax
    jmp     result_int
.out:
    ret

; do_patsubst: TEXT, EXPRESSION, REPLACEMENT: all of the text with every match
; replaced
do_patsubst:
    cmp     qword [argc], 2
    je      .blank
    arg     2
    call    pattern
    jc      .out
    mov     [rx_now], rax
    arg     1
    mov     rbx, rsi                    ;the text
    mov     r12, rdx                    ;its length
    xor     r13d, r13d                  ;how far it is done
.next:
    cmp     r13, r12
    ja      .out
    mov     rdi, [rx_now]
    mov     rsi, rbx
    mov     rdx, r12
    mov     rcx, r13
    call    rx_search
    jc      .remainder
    lea     rsi, [rbx + r13]
    mov     rdx, [rx_caps]
    sub     rdx, r13
    call    result_buf
    call    substitute
    mov     r13, [rx_caps + 8]
    cmp     r13, [rx_caps]
    jne     .next
    cmp     r13, r12                    ;after an empty match, go on
    jae     .out
    mov     al, [rbx + r13]
    call    result_byte
    inc     r13
    jmp     .next
.remainder:
    lea     rsi, [rbx + r13]
    mov     rdx, r12
    sub     rdx, r13
    jmp     result_buf
.blank:
    mov     rsi, msg_few
    call    complain
    arg     1
    jmp     result_buf
.out:
    ret

; substitute: argument 3 with "\\1" and so on replaced by parts of the text rbx
substitute:
    push    r12
    push    r13
    arg     3
    mov     r12, rsi
    lea     r13, [rsi + rdx]
.next:
    mov     rsi, r12
.byte:
    cmp     r12, r13
    jae     .last
    cmp     byte [r12], 92
    je      .escape
    inc     r12
    jmp     .byte
.last:
    mov     rdx, r12
    sub     rdx, rsi
    call    result_buf
    pop     r13
    pop     r12
    ret
.escape:
    mov     rdx, r12
    sub     rdx, rsi
    call    result_buf
    inc     r12
    cmp     r12, r13
    jae     .trailing
    movzx   eax, byte [r12]
    inc     r12
    cmp     al, '&'
    je      .whole
    cmp     al, '0'
    je      .zero
    lea     ecx, [rax - '1']
    cmp     ecx, 8
    jbe     .group
    call    result_byte
    jmp     .next
.zero:
    cmp     byte [warned_0], 0
    jne     .whole
    mov     byte [warned_0], 1
    mov     rsi, msg_zero
    call    remark
.whole:
    xor     eax, eax
    jmp     .part
.group:
    lea     eax, [rcx + 1]
    cmp     eax, [rx_now_groups]
    ja      .missing
.part:
    shl     eax, 4
    mov     rsi, [rx_caps + rax]
    mov     rdx, [rx_caps + rax + 8]
    test    rsi, rsi
    js      .next
    sub     rdx, rsi
    add     rsi, rbx
    call    result_buf
    jmp     .next
.missing:
    push    rax
    call    where_keep
    mov     rsi, msg_sub
    call    err_str
    pop     rax
    call    itoa
    call    err_buf
    mov     rsi, msg_sub2
    call    err_str
    mov     rsi, msg_nl
    call    err_str
    call    warned
    jmp     .next
.trailing:
    mov     rsi, msg_trail
    call    remark
    mov     rsi, r12
    jmp     .last

; remark: the message rsi, with the place
remark:
    push    rsi
    call    where_keep
    pop     rsi
    call    err_str
    mov     rsi, msg_nl
    call    err_str
    jmp     warned

; ---------------------------------------------------------------------------
; format: rbx = place in the format, r12 = its end, r13d = the next argument
; ---------------------------------------------------------------------------
do_format:
    arg     1
    mov     rbx, rsi
    lea     r12, [rsi + rdx]
    mov     r13d, 2
.next:
    mov     rsi, rbx
.byte:
    cmp     rbx, r12
    jae     .last
    cmp     byte [rbx], '%'
    je      .percent
    inc     rbx
    jmp     .byte
.last:
    mov     rdx, rbx
    sub     rdx, rsi
    jmp     result_buf
.percent:
    mov     rdx, rbx
    sub     rdx, rsi
    call    result_buf
    mov     r14, rbx                    ;where this one begins
    inc     rbx
    cmp     rbx, r12
    jae     .literal
    cmp     byte [rbx], '%'
    jne     .convert
    inc     rbx
.literal:
    mov     al, '%'
    call    result_byte
    jmp     .next
.convert:
    call    clear_field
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
    test    rax, rax
    jns     .has_width
    neg     rax
    mov     byte [f_left], 1
.has_width:
    mov     [width], rax
    cmp     byte [rbx], '.'
    jne     .size
    inc     rbx
    call    .number
    test    rax, rax
    jns     .has_prec
    mov     rax, PREC_NONE
.has_prec:
    mov     [prec], rax
.size:
    xor     ebp, ebp                    ;how large: h, hh, or l
    mov     al, [rbx]
    cmp     al, 'l'
    je      .long
    cmp     al, 'h'
    jne     .kind
    mov     ebp, 2
    inc     rbx
    cmp     byte [rbx], 'h'
    jne     .kind
    mov     ebp, 1
.long_too:
    inc     rbx
    jmp     .kind
.long:
    mov     ebp, 8
    jmp     .long_too
.kind:
    movzx   eax, byte [rbx]
    inc     rbx
    mov     [conversion], al
    mov     byte [stop], 0
    cmp     al, 's'
    je      .string
    cmp     al, 'c'
    je      .character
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
    sub     al, 'e'
    cmp     al, 2
    jbe     .floating
    mov     rsi, msg_spec
    arg     1
    mov     rdx, rsi
    mov     rsi, msg_spec
    mov     rcx, msg_quote
    call    complain_of
    cmp     rbx, r12
    jbe     .next
    mov     rbx, r12
    jmp     .next
.argument:                              ;rsi, rdx = the next one
    mov     edi, r13d
    inc     r13d
    jmp     get_arg
.number:                                ;digits or "*" -> rax
    cmp     byte [rbx], '*'
    je      .star
    xor     eax, eax
.digit:
    movzx   ecx, byte [rbx]
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .numbered
    lea     rax, [rax + rax*4]
    lea     rax, [rcx + rax*2]
    inc     rbx
    cmp     rax, 1 << 28                ;there is no room for more
    jb      .digit
    jmp     slurp_oom
.star:
    inc     rbx
    call    .integer
    movsxd  rax, eax
    mov     rcx, rax
    neg     rcx
    cmovs   rcx, rax
    cmp     rcx, 1 << 28
    jae     slurp_oom
.numbered:
    ret
.string:
    call    .argument
    mov     [text], rsi
    cmp     rdx, [prec]                 ;PREC_NONE is the largest there is
    cmova   rdx, [prec]
    mov     [text_len], rdx
    call    text_field
    jmp     .next
.character:                             ;its argument is a number, too
    call    .integer
    mov     [numbuf], al
    mov     qword [text], numbuf
    cmp     al, 1
    sbb     rdx, rdx
    inc     rdx
    mov     [text_len], rdx
    call    text_field
    jmp     .next
.signed:
    call    .integer
    cmp     ebp, 8
    je      .put_signed
    movsxd  rcx, eax
    cmp     ebp, 2
    jne     .not_short
    movsx   rcx, ax
.not_short:
    cmp     ebp, 1
    jne     .not_char
    movsx   rcx, al
.not_char:
    mov     rax, rcx
.put_signed:
    call    signed_field
    jmp     .next
.unsigned:
    call    .integer
    cmp     ebp, 8
    je      .put_unsigned
    mov     ecx, eax
    cmp     ebp, 2
    jne     .not_ushort
    movzx   ecx, ax
.not_ushort:
    cmp     ebp, 1
    jne     .not_uchar
    movzx   ecx, al
.not_uchar:
    mov     rax, rcx
.put_unsigned:
    call    unsigned_field
    jmp     .next
.floating:
    call    .argument
    mov     rdi, rsi
    test    rdx, rdx
    jnz     .given
    cmp     r13, [argc]
    ja      .given_none
    mov     rsi, msg_empty
    call    complain
.given_none:
    mov     rdi, one_byte + 7
    stc
    jmp     .put_float
.given:
    clc
.put_float:
    call    floating_field
    jmp     .next
.integer:                               ;the next argument as a number -> rax
    call    .argument
    cmp     r13, [argc]
    ja      .missing
    mov     rdi, rsi
    test    rdx, rdx
    jnz     integer
    mov     rsi, msg_empty
    call    complain
.missing:
    xor     eax, eax
    ret

; for include/numformat.inc
put_out:
    jmp     result_byte
bad_number:
partly:
    push    rax
    mov     rsi, msg_number
    call    complain
    pop     rax
too_large:
    ret

; integer: rax = the string rdi as strtol with base 10 or, after 0x, 16 reads it
integer:
    mov     r9, rdi
    call    skip_blanks
    xor     r8d, r8d
    mov     al, [rdi]
    cmp     al, '-'
    sete    r8b
    je      .sign
    cmp     al, '+'
    jne     .base
.sign:
    inc     rdi
.base:
    mov     r10d, 10
    cmp     byte [conversion], 'e'
    jb      .start
    mov     al, [rdi + 1]
    or      al, 32
    cmp     byte [rdi], '0'
    jne     .start
    cmp     al, 'x'
    jne     .start
    mov     al, [conversion]
    or      al, 32
    sub     al, 'e'
    cmp     al, 2
    ja      .start
    mov     r10d, 16
    add     rdi, 2
.start:
    xor     eax, eax
    mov     rsi, rdi
.digit:
    movzx   ecx, byte [rdi]
    call    digit
    cmp     ecx, r10d
    jae     .end
    imul    rax, r10
    jo      .large
    add     rax, rcx
    jo      .large
    inc     rdi
    jmp     .digit
.large:
    mov     rax, 1 << 63
    sub     rax, 1
    add     rax, r8
    test    r8d, r8d
    jnz     .skip
.skip:
    inc     rdi
    movzx   ecx, byte [rdi]
    call    digit
    cmp     ecx, r10d
    jb      .skip
.end:
    test    r8d, r8d
    jz      .checked
    neg     rax
.checked:
    cmp     rdi, rsi
    je      .bad
    cmp     byte [rdi], 0
    je      .out
.bad:
    mov     rdi, r9
    jmp     bad_number
.out:
    ret

; ---------------------------------------------------------------------------
; Frozen state files: definitions, quotes and diversions, in the format of GNU m4
; ---------------------------------------------------------------------------

; frozen_pair: letter al, and the lengths rdi and rdx, to standard output
frozen_pair:
    push    rbx
    push    r12
    mov     rbx, rdi
    mov     r12, rdx
    call    out_byte
    mov     rax, rbx
    call    itoa
    call    out_buf
    mov     al, ','
    call    out_byte
    mov     rax, r12
    call    itoa
    call    out_buf
    mov     al, 10
    call    out_byte
    pop     r12
    pop     rbx
    ret

; frozen_texts: letter al, and the texts rsi, rdx and r8, r9
frozen_texts:
    push    rbx
    push    rbp
    push    r12
    push    r13
    mov     rbx, rsi
    mov     rbp, rdx
    mov     r12, r8
    mov     r13, r9
    mov     rdi, rdx
    mov     rdx, r9
    call    frozen_pair
    mov     rsi, rbx
    mov     rdx, rbp
    call    out_buf
    mov     rsi, r12
    mov     rdx, r13
    call    out_buf
    mov     al, 10
    call    out_byte
    pop     r13
    pop     r12
    pop     rbp
    pop     rbx
    ret

; write_state: standard output becomes the file for a moment
write_state:
    call    out_flush
    mov     eax, SYS_DUP
    mov     edi, STDOUT_FILENO
    syscall
    mov     r14, rax
    mov     eax, SYS_OPEN
    mov     rdi, [freeze_to]
    mov     esi, O_WRONLY | O_CREAT | O_TRUNC
    mov     edx, 0o666
    syscall
    test    rax, rax
    js      .failed
    mov     rbx, rax
    mov     rdi, rax
    mov     esi, STDOUT_FILENO
    mov     eax, SYS_DUP2
    syscall
    mov     eax, SYS_CLOSE
    mov     rdi, rbx
    syscall
    mov     rsi, f_head
    call    out_str
    mov     al, 'Q'                     ;the quotes, if they were changed
    mov     rdi, lquote
    mov     rsi, d_lquote
    mov     rbp, d_rquote
    call    .delimiters
    mov     al, 'C'
    mov     rdi, lcomment
    mov     rsi, d_comment
    mov     rbp, d_newline
    call    .delimiters
    xor     r12d, r12d
.symbol:
    mov     rbx, [symbols + r12*8]
    test    rbx, rbx
    jz      .next
    mov     rdi, [rbx + S_DEF]
    test    rdi, rdi
    jz      .next
    call    .definitions
.next:
    inc     r12d
    cmp     r12d, SYMBOLS
    jb      .symbol
    mov     rbx, [diversions]
    mov     r12, [div_count]
.diversion:
    dec     r12
    js      .diverted
    mov     al, 'D'
    mov     rdi, [rbx + V_NUMBER]
    mov     rdx, [rbx + V_LEN]
    call    frozen_pair
    mov     rsi, [rbx + V_TEXT]
    mov     rdx, [rbx + V_LEN]
    call    out_buf
    mov     al, 10
    call    out_byte
    add     rbx, V_SIZE
    jmp     .diversion
.diverted:
    cmp     qword [div_now], 0          ;which one is the current one
    je      .end
    mov     al, 'D'
    mov     rdi, [div_now]
    xor     edx, edx
    call    frozen_pair
    mov     al, 10
    call    out_byte
.end:
    mov     rsi, f_tail
    call    out_str
    call    out_flush
    mov     eax, SYS_DUP2
    mov     rdi, r14
    mov     esi, STDOUT_FILENO
    syscall
    ret
.failed:
    mov     rdi, [freeze_to]
    call    warn_errno
    finish  1
.definitions:                           ;the oldest first
    push    rdi
    mov     rdi, [rdi + D_PREV]
    test    rdi, rdi
    jz      .oldest
    call    .definitions
.oldest:
    pop     rdi
    lea     rsi, [rbx + S_NAME]
    mov     rdx, [rbx + S_LEN]
    lea     r8, [rdi + D_TEXT]
    mov     r9, [rdi + D_LEN]
    mov     al, 'T'
    mov     rcx, [rdi + D_BUILTIN]
    test    rcx, rcx
    jz      frozen_texts
    lea     rcx, [rcx + rcx*2 - 3]
    mov     r8, [builtins + rcx*8 + BI_NAME]
    movzx   r9d, word [builtins + rcx*8 + BI_LEN]
    mov     al, 'F'
    jmp     frozen_texts
.delimiters:                            ;rdi = two of them, rsi and rbp = one
    cmp     qword [rdi + 8], 1          ;byte each, as they are at first
    jne     .changed
    cmp     qword [rdi + 24], 1
    jne     .changed
    mov     rcx, [rdi]
    mov     cl, [rcx]
    cmp     cl, [rsi]
    jne     .changed
    mov     rcx, [rdi + 16]
    mov     cl, [rcx]
    cmp     cl, [rbp]
    jne     .changed
    ret
.changed:
    mov     rsi, [rdi]
    mov     rdx, [rdi + 8]
    mov     r8, [rdi + 16]
    mov     r9, [rdi + 24]
    jmp     frozen_texts

; reload_state: read the file rsi. r12 = place in it, r13 = its end, rbx and rbp
; = the two numbers
reload_state:
    push    r14
    mov     r14, rsi
    call    try_file
    jc      .missing
    mov     r12, rax
    mov     qword [slurp_ptr], 0
    mov     rdi, rax
    call    slurp
    mov     eax, SYS_CLOSE
    mov     rdi, r12
    syscall
    mov     r12, [slurp_ptr]
    mov     r13, r12
    add     r13, [slurp_len]
.next:
    cmp     r12, r13
    jae     .out
    mov     al, [r12]
    inc     r12
    cmp     al, 10
    je      .next
    cmp     al, '#'
    je      .comment
    cmp     al, 'V'
    je      .version
    mov     r8b, al
    call    .number
    mov     rbx, rax
    cmp     byte [r12], ','
    jne     .bad
    inc     r12
    call    .number
    mov     rbp, rax
    cmp     byte [r12], 10
    jne     .bad
    inc     r12
    cmp     r8b, 'D'
    je      .diversion
    mov     rcx, r13
    sub     rcx, r12
    cmp     rbx, rcx
    ja      .bad
    sub     rcx, rbx
    cmp     rbp, rcx
    ja      .bad
    cmp     r8b, 'T'
    je      .text
    cmp     r8b, 'F'
    je      .builtin
    mov     rdi, lquote
    cmp     r8b, 'Q'
    je      .delimiters
    mov     rdi, lcomment
    cmp     r8b, 'C'
    jne     .bad
.delimiters:
    push    rdi
    mov     rsi, r12
    mov     rdx, rbx
    call    set_delimiter
    pop     rdi
    add     rdi, 16
    lea     rsi, [r12 + rbx]
    mov     rdx, rbp
    call    set_delimiter
    jmp     .skip
.text:
    mov     rsi, r12
    mov     rdx, rbx
    call    symbol
    mov     rdi, rax
    lea     rsi, [r12 + rbx]
    mov     rdx, rbp
    xor     ecx, ecx
    call    push_definition
.skip:
    add     r12, rbx
    add     r12, rbp
    jmp     .next
.builtin:
    lea     rsi, [r12 + rbx]
    mov     rdx, rbp
    call    find_builtin
    jc      .skip                       ;one that is not here is not used
    push    rdi
    mov     rsi, r12
    mov     rdx, rbx
    call    symbol
    mov     rdi, rax
    xor     edx, edx
    pop     rcx
    call    push_definition
    jmp     .skip
.diversion:
    mov     rcx, r13
    sub     rcx, r12
    cmp     rbp, rcx
    ja      .bad
    mov     rax, rbx
    mov     qword [div_now], 0
    call    do_divert.number
    test    rbp, rbp
    jz      .no_text
    mov     rsi, r12
    mov     rdx, rbp
    call    emit_plain
.no_text:
    add     r12, rbp
    jmp     .next
.comment:
    mov     rdi, r12
    mov     rcx, r13
    sub     rcx, r12
    mov     al, 10
    repne   scasb
    mov     r12, rdi
    jmp     .next
.version:
    call    .number
    cmp     rax, 1
    je      .next
    mov     rdi, r14
    call    err_name
    mov     rsi, .wrong
    call    err_str
    finish  63
.bad:
    mov     rdi, r14
    call    err_name
    mov     rsi, .damaged
    call    err_str
    finish  1
.missing:
    mov     rdi, r14
    call    warn_errno
    finish  1
.out:
    pop     r14
    ret
.number:                                ;rax, which can be negative
    xor     eax, eax
    xor     edx, edx
    cmp     byte [r12], '-'
    jne     .digit
    inc     edx
    inc     r12
.digit:
    movzx   ecx, byte [r12]
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .numbered
    lea     rax, [rax + rax*4]
    lea     rax, [rcx + rax*2]
    inc     r12
    jmp     .digit
.numbered:
    test    edx, edx
    jz      .positive
    neg     rax
.positive:
    ret
section .rodata
.wrong:
    db      "this frozen state file has another version", 10, 0
.damaged:
    db      "this is not a frozen state file", 10, 0
section .text

err_name:
    push    rdi
    mov     rsi, s_program
    call    err_str
    mov     rsi, msg_space
    call    err_str
    pop     rsi
    call    err_str
    mov     rsi, msg_space
    jmp     err_str

; ---------------------------------------------------------------------------
; eval: numbers have 32 bits. r14 is the place in the expression, and values
; are in eax.
; ---------------------------------------------------------------------------
do_eval:
    mov     ebx, 10
    arg     2
    test    rdx, rdx
    jz      .radix
    mov     edi, 2
    call    int_arg
    jc      .out
    mov     rbx, rax
    lea     rax, [rbx - 1]
    cmp     rax, 36
    mov     rsi, msg_radix
    jae     complain
.radix:
    mov     ebp, 1
    arg     3
    test    rdx, rdx
    jz      .width
    mov     edi, 3
    call    int_arg
    jc      .out
    mov     rbp, rax
    test    rax, rax
    mov     rsi, msg_width
    js      complain
.width:
    arg     1
    test    rdx, rdx
    jnz     .some
    mov     rsi, msg_empty
    call    complain
    xor     eax, eax
    jmp     .value
.some:
    mov     r14, rsi
    push    rbx
    push    rbp
    mov     [ev_stack], rsp
    mov     qword [ev_quiet], 0
    mov     qword [ev_depth], 0
    mov     edi, 1
    call    ev_binary
    push    rax
    call    ev_blank
    pop     rax
    cmp     byte [r14], 0
    jne     .excess
    pop     rbp
    pop     rbx
.value:
    movsxd  r13, eax
    test    r13, r13
    jns     .positive
    mov     al, '-'
    call    result_byte
    neg     r13
.positive:
    cmp     ebx, 1
    je      .unary
    mov     rax, r13
    mov     r12, itoa_mem + 64
.digit:
    xor     edx, edx
    div     rbx
    cmp     dl, 10
    jb      .decimal
    add     dl, 'a' - '0' - 10
.decimal:
    add     dl, '0'
    dec     r12
    mov     [r12], dl
    test    rax, rax
    jnz     .digit
    lea     rax, [r12 + rbp]
    sub     rax, itoa_mem + 64
    mov     rbp, rax
    call    .zeros
    mov     rsi, r12
    mov     edx, itoa_mem + 64
    sub     rdx, r12
    jmp     result_buf
.unary:
    sub     rbp, r13
    call    .zeros
.one:
    test    r13, r13
    jz      .out
    mov     al, '1'
    call    result_byte
    dec     r13
    jmp     .one
.zeros:
    test    rbp, rbp
    jle     .out
    mov     al, '0'
    call    result_byte
    dec     rbp
    jmp     .zeros
.out:
    ret

.excess:
    mov     r13, msg_excess
    jmp     .fail
.operator:
    mov     byte [status], 1
    mov     r13, msg_operator
    jmp     .fail
.syntax:
    mov     r13, msg_eval
    jmp     .fail
.negative:
    mov     r13, msg_negexp
    jmp     .fail
.zero:
    mov     r13, msg_div0
.fail:
    mov     rsp, [ev_stack]
    pop     rbp
    pop     rbx
    arg     1
    mov     rdx, rsi
    mov     rsi, r13
    mov     ecx, msg_nl + 1             ;nothing
    jmp     complain_of

ev_blank:
    mov     al, [r14]
    cmp     al, ' '
    je      .next
    sub     al, 9
    cmp     al, 5
    jae     .out
.next:
    inc     r14
    jmp     ev_blank
.out:
    ret

; ev_operator: eax = the operator at r14, ecx = how strongly it binds, or 0,
; and edx = its length
ev_operator:
    call    ev_blank
    movzx   eax, byte [r14]
    test    eax, eax
    jz      .none
    movzx   eax, word [r14]
    cmp     ax, '--'                    ;these are other operators
    je      do_eval.operator
    cmp     ax, '++'
    je      do_eval.operator
    mov     edx, 2
    mov     ecx, 1
    cmp     ax, '||'
    je      .out
    inc     ecx
    cmp     ax, '&&'
    je      .out
    mov     ecx, 6
    cmp     ax, '=='
    je      .out
    cmp     ax, '!='
    je      .out
    inc     ecx
    cmp     ax, '<='
    je      .out
    cmp     ax, '>='
    je      .out
    inc     ecx
    cmp     ax, '<<'
    je      .shift
    cmp     ax, '>>'
    je      .shift
    mov     ecx, 11
    cmp     ax, '**'
    je      .out
    cmp     ah, '='                     ;assignments are not possible
    jne     .single
    cmp     al, ')'
    jne     do_eval.operator
.single:
    movzx   eax, al
    mov     edx, 1
    mov     ecx, 3
    cmp     al, '|'
    je      .out
    inc     ecx
    cmp     al, '^'
    je      .out
    inc     ecx
    cmp     al, '&'
    je      .out
    inc     ecx
    cmp     al, '='
    je      .out
    inc     ecx
    cmp     al, '<'
    je      .out
    cmp     al, '>'
    je      .out
    mov     ecx, 9
    cmp     al, '+'
    je      .out
    cmp     al, '-'
    je      .out
    inc     ecx
    cmp     al, '*'
    je      .out
    cmp     al, '/'
    je      .out
    cmp     al, '%'
    je      .out
.none:
    xor     ecx, ecx
.out:
    ret
.shift:
    cmp     byte [r14 + 2], '='
    je      do_eval.operator
    ret

; ev_binary: operators that bind at least as strongly as edi
ev_binary:
    push    rbx
    push    r12
    push    r13
    mov     r13d, edi
    call    ev_unary
    mov     ebx, eax                    ;what is on the left
.operator:
    call    ev_operator
    cmp     ecx, r13d
    jb      .done
    add     r14, rdx
    mov     r12d, eax
    lea     edi, [rcx + 1]
    cmp     ecx, 11                     ;** goes from right to left
    jne     .left
    dec     edi
.left:
    cmp     r12d, '||'
    je      .or
    cmp     r12d, '&&'
    je      .and
    call    ev_binary
    mov     ecx, eax
    mov     edi, r12d
    mov     eax, ebx
    call    ev_apply
    mov     ebx, eax
    jmp     .operator
.or:
    test    ebx, ebx
    jnz     .decided
    jmp     .needed
.and:
    test    ebx, ebx
    jz      .decided
.needed:
    call    ev_binary
    test    eax, eax
    setne   bl
    movzx   ebx, bl
    jmp     .operator
.decided:
    inc     qword [ev_quiet]
    call    ev_binary
    dec     qword [ev_quiet]
    test    ebx, ebx
    setne   bl
    movzx   ebx, bl
    jmp     .operator
.done:
    mov     eax, ebx
    pop     r13
    pop     r12
    pop     rbx
    ret

; ev_apply: eax = eax OPERATOR ecx, where the operator is edi
ev_apply:
    cmp     edi, '+'
    je      .add
    cmp     edi, '-'
    je      .subtract
    cmp     edi, '*'
    je      .multiply
    cmp     edi, '/'
    je      .divide
    cmp     edi, '%'
    je      .divide
    cmp     edi, '**'
    je      .power
    cmp     edi, '<<'
    je      .shl
    cmp     edi, '>>'
    je      .shr
    cmp     edi, '&'
    je      .and
    cmp     edi, '|'
    je      .or
    cmp     edi, '^'
    je      .xor
    cmp     eax, ecx
    mov     eax, 0
    cmp     edi, '='
    je      .equal
    cmp     edi, '=='
    je      .equal
    cmp     edi, '!='
    jne     .order
    cmp     ebx, ecx
    setne   al
    ret
.equal:
    cmp     ebx, ecx
    sete    al
    ret
.order:
    cmp     edi, '<'
    je      .less
    cmp     edi, '>'
    je      .greater
    cmp     edi, '<='
    je      .most
    cmp     ebx, ecx
    setge   al
    ret
.less:
    cmp     ebx, ecx
    setl    al
    ret
.greater:
    cmp     ebx, ecx
    setg    al
    ret
.most:
    cmp     ebx, ecx
    setle   al
    ret
.add:
    add     eax, ecx
    ret
.subtract:
    sub     eax, ecx
    ret
.multiply:
    imul    eax, ecx
    ret
.divide:
    test    ecx, ecx
    jz      .zero
    movsxd  rax, eax                    ;so that it cannot overflow
    movsxd  rcx, ecx
    cqo
    idiv    rcx
    cmp     edi, '/'
    je      .out
    mov     eax, edx
.out:
    ret
.zero:
    cmp     qword [ev_quiet], 0
    je      do_eval.zero
    xor     eax, eax
    ret
.power:
    test    ecx, ecx
    js      .negative
    jnz     .powers
    test    eax, eax
    jz      .zero
.powers:
    mov     edx, eax
    mov     eax, 1
.square:
    shr     ecx, 1
    jnc     .even
    imul    eax, edx
.even:
    imul    edx, edx
    test    ecx, ecx
    jnz     .square
    ret
.negative:
    cmp     qword [ev_quiet], 0
    je      do_eval.negative
    xor     eax, eax
    ret
.shl:
    shl     eax, cl
    ret
.shr:
    sar     eax, cl
    ret
.and:
    and     eax, ecx
    ret
.or:
    or      eax, ecx
    ret
.xor:
    xor     eax, ecx
    ret

ev_unary:
    inc     qword [ev_depth]
    cmp     qword [ev_depth], 20000
    ja      do_eval.syntax
    call    ev_blank
    movzx   eax, byte [r14]
    inc     r14
    cmp     al, '+'
    je      .double
    cmp     al, '-'
    jne     .single
.double:
    cmp     al, [r14]
    je      do_eval.operator
.single:
    cmp     al, '+'
    je      .plus
    cmp     al, '-'
    je      .minus
    cmp     al, '~'
    je      .invert
    cmp     al, '!'
    je      .not
    cmp     al, '('
    je      .open
    lea     ecx, [rax - '0']
    cmp     ecx, 9
    ja      do_eval.syntax
    dec     r14
    call    ev_number
    jmp     .out
.plus:
    call    ev_unary
    jmp     .out
.minus:
    call    ev_unary
    neg     eax
    jmp     .out
.invert:
    call    ev_unary
    not     eax
    jmp     .out
.not:
    cmp     byte [r14], '='
    je      do_eval.syntax
    call    ev_unary
    cmp     eax, 1
    sbb     eax, eax
    neg     eax
    jmp     .out
.open:
    mov     edi, 1
    call    ev_binary
    push    rax
    call    ev_blank
    pop     rax
    cmp     byte [r14], ')'
    jne     do_eval.syntax
    inc     r14
.out:
    dec     qword [ev_depth]
    ret

; ev_number: decimal, 0 and octal, 0x, 0b, or 0r, the base, and a colon
ev_number:
    mov     ecx, 10
    cmp     byte [r14], '0'
    jne     .digits
    mov     al, [r14 + 1]
    or      al, 0x20
    mov     ecx, 16
    cmp     al, 'x'
    je      .prefixed
    mov     ecx, 2
    cmp     al, 'b'
    je      .prefixed
    mov     ecx, 8
    cmp     al, 'r'
    jne     .digits
    add     r14, 2
    xor     ecx, ecx
.base:
    movzx   eax, byte [r14]
    inc     r14
    cmp     al, ':'
    je      .based
    sub     eax, '0'
    cmp     eax, 9
    ja      do_eval.syntax
    lea     ecx, [rcx + rcx*4]
    lea     ecx, [rax + rcx*2]
    cmp     ecx, 36
    ja      do_eval.syntax
    jmp     .base
.based:
    test    ecx, ecx
    jz      do_eval.syntax
    jmp     .digits
.prefixed:
    add     r14, 2
.digits:
    xor     edx, edx
.digit:
    movzx   eax, byte [r14]
    lea     esi, [rax - '0']
    cmp     esi, 9
    jbe     .value
    or      eax, 0x20
    lea     esi, [rax - 'a' + 10]
    sub     eax, 'a'
    cmp     eax, 26
    jae     .out
.value:
    cmp     ecx, 1
    je      .unary
    cmp     esi, ecx
    jae     .out
    imul    edx, ecx
    add     edx, esi
    inc     r14
    jmp     .digit
.unary:                                 ;the number of ones
    cmp     esi, 1
    ja      do_eval.syntax
    add     edx, esi
    inc     r14
    jmp     .digit
.out:
    mov     eax, edx
    ret

section .bss
    seen        resb 256
