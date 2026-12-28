; src/dircolors.asm -- dircolors(1): set up the colors of ls.
; Usage: dircolors [-b | -c | -p | --print-ls-colors] [FILE]
;   -b  print it for the Bourne shell and others like it
;   -c  print it for the C shell
;       Without either, the end of $SHELL says which.
;   -p  print the built-in database
;   --print-ls-colors  print each entry in its own color
;
; FILE is a database to use instead of the built-in one; "-" is standard input.
; Each line has a keyword and a value, and "#" begins a comment. What follows
; TERM or COLORTERM lines only counts when $TERM or $COLORTERM matches one.

    %include "include/sysdefs.inc"

    %define PROG "dircolors"

    %include "include/util.inc"
    %include "include/permute.inc"
    %include "include/longopts.inc"
    %include "include/glob.inc"

; what the TERM lines say
    %define T_ANY 0                     ;there was none so far
    %define T_NO 1                      ;none in the last group is right
    %define T_YES 2
    %define T_SURE 3                    ;and there may be more of the group

section .bss
    data        resq 1
    data_end    resq 1
    name        resq 1                  ;of the database, 0 for the built-in one
    line        resq 1
    term        resq 1
    colorterm   resq 1
    keyword     resq 1
    value       resq 1
    entries     resq 1                  ;as text
    entries_end resq 1
    capacity    resq 1
    state       resb 1
    style       resb 1                  ;'b', 'c' or 0
    print       resb 1                  ;-p
    display     resb 1                  ;--print-ls-colors
    failed      resb 1

section .rodata
    optstring   db "bcp", 1, 0
    longnames   db "sh", 0, "b", "bourne-shell", 0, "b", "csh", 0, "c"
    db "c-shell", 0, "c", "print-database", 0, "p"
    db "print-ls-colors", 0, 1, 0
    s_TERM      db "TERM=", 0
    s_COLORTERM db "COLORTERM=", 0
    s_SHELL     db "SHELL=", 0
    s_none      db "none", 0
    s_empty     db 0
    s_dash      db "-", 0
    s_csh       db "csh", 0
    s_tcsh      db "tcsh", 0
    s_internal  db "<internal>", 0
    k_TERM      db "term", 0
    k_COLORTERM db "colorterm", 0
    m_prefix    db "dircolors: ", 0
    m_no_value  db ": invalid line;  missing second token", 10, 0
    m_unknown   db ": unrecognized keyword ", 0
    sh_begin    db "LS_COLORS='", 0
    sh_end      db "';", 10, "export LS_COLORS", 10, 0
    csh_begin   db "setenv LS_COLORS '", 0
    csh_end     db "'", 10, 0

; the keywords, and what ls calls them
keywords:
    db "normal", 0, "no", "norm", 0, "no", "file", 0, "fi", "reset", 0, "rs"
    db "dir", 0, "di", "lnk", 0, "ln", "link", 0, "ln", "symlink", 0, "ln"
    db "orphan", 0, "or", "missing", 0, "mi", "fifo", 0, "pi", "pipe", 0, "pi"
    db "sock", 0, "so", "blk", 0, "bd", "block", 0, "bd", "chr", 0, "cd"
    db "char", 0, "cd", "door", 0, "do", "exec", 0, "ex", "left", 0, "lc"
    db "leftcode", 0, "lc", "right", 0, "rc", "rightcode", 0, "rc"
    db "end", 0, "ec", "endcode", 0, "ec", "suid", 0, "su", "setuid", 0, "su"
    db "sgid", 0, "sg", "setgid", 0, "sg", "sticky", 0, "st"
    db "other_writable", 0, "ow", "owr", 0, "ow"
    db "sticky_other_writable", 0, "tw", "owt", 0, "tw"
    db "capability", 0, "ca", "multihardlink", 0, "mh", "clrtoeol", 0, "cl"
; and those that mean nothing now
    db "options", 0, 0, 0, "color", 0, 0, 0, "eightbit", 0, 0, 0, 0
database:
    incbin  "include/dircolors.txt"
database_end:

section .text
global _start

_start:
    args_init
    mov     rdi, optstring
    mov     rsi, longnames
    xor     edx, edx
    mov     ecx, 1
    call    long_args
.option:
    mov     rdi, optstring
    call    getopt_any
    test    al, al
    jz      .parsed
    cmp     al, 'b'
    je      .style
    cmp     al, 'c'
    je      .style
    cmp     al, 'p'
    je      .print
    cmp     al, 1
    je      .display
.usage:
    usage   1, "dircolors [-b | -c | -p | --print-ls-colors] [FILE]"
.style:
    mov     [style], al
    jmp     .option
.print:
    mov     byte [print], 1
    jmp     .option
.display:
    mov     byte [display], 1
    jmp     .option
.parsed:
    mov     al, [print]
    or      al, [display]
    jz      .file
    cmp     byte [style], 0
    jne     .conflict
    mov     al, [print]
    and     al, [display]
    jnz     .conflict
.file:
    call    next_arg
    mov     rbx, rax
    test    rax, rax
    jz      .environment
    cmp     byte [print], 0
    jne     .usage
    call    next_arg
    test    rax, rax
    jnz     .usage
.environment:
    mov     rax, database
    mov     [data], rax
    mov     rax, database_end
    mov     [data_end], rax
    cmp     byte [print], 0
    je      .shell
    mov     rsi, database
    mov     edx, database_end - database
    call    out_buf
    finish  0
.conflict:
    die     1, "these options cannot be used together"

.shell:
    mov     al, [style]
    or      al, [display]
    jnz     .terminal
    mov     byte [style], 'b'
    mov     rdi, s_SHELL
    call    variable
    test    rax, rax
    jz      .terminal
    mov     rdi, rax                    ;its last part
.base:
    mov     cl, [rax]
    inc     rax
    cmp     cl, '/'
    cmove   rdi, rax
    test    cl, cl
    jnz     .base
    mov     rsi, s_csh
    call    streq
    je      .csh
    mov     rsi, s_tcsh
    call    streq
    jne     .terminal
.csh:
    mov     byte [style], 'c'
.terminal:
    mov     rdi, s_TERM
    call    variable
    test    rax, rax
    jz      .no_term
    cmp     byte [rax], 0
    jne     .term
.no_term:
    mov     rax, s_none
.term:
    mov     [term], rax
    mov     rdi, s_COLORTERM
    call    variable
    mov     rcx, s_empty
    test    rax, rax
    cmovz   rax, rcx
    mov     [colorterm], rax

    test    rbx, rbx
    jz      .read
    mov     [name], rbx
    xor     edi, edi
    mov     al, [rbx]
    cmp     al, '-'
    jne     .open
    cmp     byte [rbx + 1], 0
    je      .slurp
.open:
    mov     eax, SYS_OPEN
    mov     rdi, rbx
    xor     esi, esi
    xor     edx, edx
    syscall
    test    rax, rax
    js      .fail
    mov     edi, eax
.slurp:
    call    slurp
    mov     [data], rax
    add     rdx, rax
    mov     [data_end], rdx
    mov     rax, [slurp_err]
    test    rax, rax
    jns     .read
.fail:
    mov     rdi, rbx
    call    warn_errno
    finish  1
.read:
    call    read_database
    cmp     byte [failed], 0
    jne     .failed
    call    show
    finish  0
.failed:
    finish  1

variable:                               ;rax = the one with the name rdi, or 0
    mov     rsi, [opt_envp]
    jmp     __find_env

; show: print the entries the way that was asked for
show:
    cmp     byte [display], 0
    jne     .entries
    mov     rsi, sh_begin
    mov     rax, csh_begin
    cmp     byte [style], 'c'
    cmove   rsi, rax
    call    out_str
    call    .entries
    mov     rsi, sh_end
    mov     rax, csh_end
    cmp     byte [style], 'c'
    cmove   rsi, rax
    jmp     out_str
.entries:
    mov     rsi, [entries]
    mov     rdx, [entries_end]
    sub     rdx, rsi
    jmp     out_buf

; read_database: rbx = place, r12 = end
read_database:
    push    rbx
    push    r12
    push    r13
    mov     rbx, [data]
    mov     r12, [data_end]
.line:
    cmp     rbx, r12
    jae     .out
    inc     qword [line]
    mov     r13, rbx                    ;r13 = the next line
.end:
    cmp     r13, r12
    jae     .ended
    inc     r13
    cmp     byte [r13 - 1], 10
    jne     .end
.ended:
    mov     rdi, rbx
    mov     rsi, r13
    mov     rbx, r13
    call    split
    cmp     qword [keyword], 0
    je      .line
    cmp     qword [value], 0
    je      .no_value
    call    do_line
    jmp     .line
.no_value:
    mov     byte [failed], 1
    call    warn_line
    mov     rsi, m_no_value
    call    err_str
    jmp     .line
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret

; split: [keyword] and [value], or 0, of the line from rdi to rsi. They are
; copied, as the built-in database cannot be changed.
split:
    push    rbx
    push    r12
    push    r13
    mov     qword [keyword], 0
    mov     qword [value], 0
    mov     rbx, rdi
    mov     r12, rsi
.blank:
    cmp     rbx, r12
    jae     .out
    mov     al, [rbx]
    call    is_space
    jne     .begin
    inc     rbx
    jmp     .blank
.begin:
    cmp     al, '#'
    je      .out
    mov     r13, rbx
.word:
    cmp     rbx, r12
    jae     .word_end
    mov     al, [rbx]
    call    is_space
    je      .word_end
    inc     rbx
    jmp     .word
.word_end:
    mov     rdi, r13
    mov     rsi, rbx
    call    copy
    mov     [keyword], rax
.gap:
    cmp     rbx, r12
    jae     .out
    mov     al, [rbx]
    call    is_space
    jne     .value
    inc     rbx
    jmp     .gap
.value:
    cmp     al, '#'
    je      .out
    mov     r13, rbx
.value_next:
    cmp     rbx, r12
    jae     .value_end
    cmp     byte [rbx], '#'
    je      .value_end
    inc     rbx
    jmp     .value_next
.value_end:                             ;without the spaces at the end
    mov     al, [rbx - 1]
    call    is_space
    jne     .value_copy
    dec     rbx
    jmp     .value_end
.value_copy:
    mov     rdi, r13
    mov     rsi, rbx
    call    copy
    mov     [value], rax
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret

is_space:                               ;ZF set when al is one
    cmp     al, ' '
    je      .out
    cmp     al, 9
    jb      .out
    cmp     al, 13
    ja      .out
    cmp     al, al
.out:
    ret

; copy: rax = a new string with the bytes from rdi to rsi
copy:
    push    rdi
    push    rsi
    sub     rsi, rdi
    lea     rdi, [rsi + 1]
    call    new_memory
    pop     rcx
    pop     rsi
    sub     rcx, rsi
    mov     rdi, rax
    rep     movsb
    mov     byte [rdi], 0
    ret

; do_line: what [keyword] and [value] ask for
do_line:
    push    rbx
    mov     rdi, [keyword]
    mov     rsi, k_TERM
    call    same_word
    mov     rsi, [term]
    je      .term
    mov     rdi, [keyword]
    mov     rsi, k_COLORTERM
    call    same_word
    mov     rsi, [colorterm]
    jne     .entry
.term:
    cmp     byte [state], T_SURE
    je      .out
    mov     rdi, [value]
    call    glob
    mov     al, T_NO
    jne     .set
    mov     al, T_SURE
.set:
    mov     [state], al
    jmp     .out

.entry:
    cmp     byte [state], T_SURE
    jne     .known
    mov     byte [state], T_YES
.known:
    cmp     byte [state], T_NO
    je      .out
    mov     rsi, [keyword]
    mov     al, [rsi]
    cmp     al, '.'
    je      .ending
    cmp     al, '*'
    je      .pattern
    mov     rbx, keywords
.keyword:
    cmp     byte [rbx], 0
    je      .unknown
    mov     rdi, [keyword]
    mov     rsi, rbx
    call    same_word
    pushf
.skip:
    inc     rbx
    cmp     byte [rbx - 1], 0
    jne     .skip
    popf
    je      .found
    add     rbx, 2
    jmp     .keyword
.found:
    cmp     byte [rbx], 0
    je      .out
    call    begin_entry
    mov     al, [rbx]
    call    append
    mov     al, [rbx + 1]
    call    append
    jmp     .value
.ending:
    call    begin_entry
    mov     al, '*'
    call    append
    jmp     .name
.pattern:
    call    begin_entry
.name:
    mov     rsi, [keyword]
    call    append_quoted
.value:
    cmp     byte [display], 0
    jne     .show_value
    mov     al, '='
    call    append
    mov     rsi, [value]
    call    append_quoted
    mov     al, ':'
    call    append
.out:
    pop     rbx
    ret
.show_value:
    mov     al, 9
    call    append
    mov     rsi, [value]
    call    append_str
    mov     rsi, .color_end
    call    append_str
    jmp     .out
.color_end:
    db 27, "[0m", 10, 0
.unknown:
    cmp     byte [state], T_ANY
    je      .out
    mov     byte [failed], 1
    call    warn_line
    mov     rsi, m_unknown
    call    err_str
    mov     rsi, [keyword]
    call    err_str
    mov     rsi, util_nl
    call    err_str
    jmp     .out

; warn_line: begin a message with the name of the database and the line
warn_line:
    mov     rsi, m_prefix
    call    err_str
    mov     rsi, [name]
    mov     rax, s_internal
    test    rsi, rsi
    cmovz   rsi, rax
    call    err_str
    mov     rsi, .colon
    call    err_str
    mov     rax, [line]
    call    fmt_uint
    mov     rdi, STDERR_FILENO
    jmp     write_all
.colon:
    db ":", 0

; same_word: ZF set when rdi is the small letters of rsi in any case
same_word:
    mov     al, [rdi]
    cmp     al, 'A'
    jb      .compare
    cmp     al, 'Z'
    ja      .compare
    add     al, 32
.compare:
    cmp     al, [rsi]
    jne     .out
    inc     rdi
    inc     rsi
    test    al, al
    jnz     same_word
.out:
    ret

; begin_entry: with --print-ls-colors, switch to the color
begin_entry:
    cmp     byte [display], 0
    je      .out
    mov     rsi, .escape
    call    append_str
    mov     rsi, [value]
    call    append_str
    mov     al, 'm'
    jmp     append
.escape:
    db 27, "[", 0
.out:
    ret

append_str:
    push    rbx
    mov     rbx, rsi
.next:
    mov     al, [rbx]
    test    al, al
    jz      .out
    call    append
    inc     rbx
    jmp     .next
.out:
    pop     rbx
    ret

; append_quoted: add the string rsi for the shell, in which it is in single
; quotes, and for ls, which takes a ":" or "=" only after a backslash
append_quoted:
    cmp     byte [display], 0
    jne     append_str
    push    rbx
    push    r12
    mov     rbx, rsi
    mov     r12d, 1                     ;0 after a "\" or "^"
.next:
    mov     al, [rbx]
    test    al, al
    jz      .out
    cmp     al, "'"
    je      .quote
    cmp     al, '\'
    je      .escape
    cmp     al, '^'
    je      .escape
    cmp     al, ':'
    je      .separator
    cmp     al, '='
    jne     .plain
.separator:
    test    r12d, r12d
    jz      .plain
    mov     al, '\'
    call    append
.plain:
    mov     r12d, 1
    jmp     .add
.escape:
    xor     r12d, 1
    jmp     .add
.quote:
    mov     rsi, .quoted
    call    append_str
    mov     r12d, 1
.add:
    mov     al, [rbx]
    call    append
    inc     rbx
    jmp     .next
.out:
    pop     r12
    pop     rbx
    ret
.quoted:
    db "'\'", 0

; append: add al to the entries, which get more room when they need it
append:
    mov     rdi, [entries_end]
    mov     rcx, rdi
    sub     rcx, [entries]
    cmp     rcx, [capacity]
    jae     .grow
.store:
    mov     [rdi], al
    inc     qword [entries_end]
    ret
.grow:
    push    rax
    mov     rdi, [capacity]
    add     rdi, rdi
    mov     eax, 65536
    cmovz   rdi, rax
    mov     [capacity], rdi
    call    new_memory
    mov     rsi, [entries]
    mov     rcx, [entries_end]
    sub     rcx, rsi
    mov     [entries], rax
    mov     rdi, rax
    rep     movsb
    mov     [entries_end], rdi
    pop     rax
    jmp     .store

; new_memory: rax = room for rdi bytes
new_memory:
    add     rdi, 7
    and     rdi, -8
    cmp     rdi, [.left]
    ja      .more
.take:
    mov     rax, [.next]
    add     [.next], rdi
    sub     [.left], rdi
    ret
.more:
    push    rdi
    lea     rsi, [rdi + 0xFFFFF]        ;at least a megabyte
    and     rsi, ~0xFFF
    push    rsi
    mov     eax, SYS_MMAP
    xor     edi, edi
    mov     edx, 3                      ;to read and write
    mov     r10d, 0x22                  ;private, not a file
    mov     r8, -1
    xor     r9d, r9d
    syscall
    pop     rsi
    pop     rdi
    test    rax, rax
    js      .none
    mov     [.next], rax
    mov     [.left], rsi
    jmp     .take
.none:
    die     1, "out of memory"

section .bss
new_memory.next:
    resq 1
new_memory.left:
    resq 1
