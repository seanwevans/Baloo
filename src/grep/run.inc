; ---------------------------------------------------------------------------
; run_grep: settle the options against each other, build the patterns, then
; work through whatever was named.
; ---------------------------------------------------------------------------
run_grep:
    push    rbx
    push    r12
    push    r13
; colour only goes to a terminal unless it was asked for outright
    cmp     byte [opt_color], 0
    je      .nocolor
    mov     rax, [color_arg]
    test    rax, rax
    jz      .checktty
    mov     rdi, rax
    mov     rsi, s_auto
    call    str_equal
    test    al, al
    jz      .nocolor
.checktty:
    call    stdout_is_tty
    test    al, al
    jnz     .nocolor
    mov     byte [opt_color], 0
.nocolor:
    cmp     qword [opt_A], 0
    jne     .haveafter
    mov     rax, [opt_C]
    mov     [opt_A], rax
.haveafter:
    cmp     qword [opt_B], 0
    jne     .havebefore
    mov     rax, [opt_C]
    mov     [opt_B], rax
.havebefore:
    xor     eax, eax
    cmp     byte [opt_z], 0
    jne     .havedelim
    mov     al, WHITESPACE_NL
.havedelim:
    mov     [delim], al
; without -e or -f the first thing named is the pattern
    cmp     byte [have_e], 0
    jne     .patterns
    cmp     byte [have_f], 0
    jne     .patterns
    cmp     qword [filecount], 0
    jne     .takefirst
    call    out_flush
    write   STDERR_FILENO, e_noregex, e_noregex_l
    exit    2
.takefirst:
    mov     rdi, [files]
    call    add_pattern_text
    mov     rcx, 1
.shift:
    cmp     rcx, [filecount]
    jae     .shifted
    mov     rax, [files + rcx * 8]
    mov     [files + rcx * 8 - 8], rax
    inc     rcx
    jmp     .shift
.shifted:
    dec     qword [filecount]
.patterns:
    call    sort_patterns
    cmp     byte [opt_h], 0
    jne     .files
    cmp     qword [filecount], 1
    jbe     .files
    mov     byte [opt_H], 1
.files:
    cmp     byte [opt_r], 0
    jne     .recursive
    cmp     qword [filecount], 0
    jne     .eachfile
    xor     rdi, rdi
    mov     rsi, s_dash
    call    do_grep
    jmp     .finished
.eachfile:
    xor     r12, r12
.onefile:
    cmp     r12, [filecount]
    jae     .finished
    mov     rbx, [files + r12 * 8]
    mov     rdi, rbx
    mov     rsi, s_dash
    call    str_equal
    test    al, al
    jz      .openit
    xor     rdi, rdi
    mov     rsi, rbx
    call    do_grep
    jmp     .nextfile
.openit:
    mov     rax, SYS_OPEN
    mov     rdi, rbx
    mov     rsi, O_RDONLY | O_NONBLOCK_FLAG | O_NOCTTY_FLAG
    xor     rdx, rdx
    syscall
    test    rax, rax
    js      .cannotopen
    mov     r13, rax
    mov     rdi, rax
    mov     rsi, rbx
    call    do_grep
    mov     rax, SYS_CLOSE
    mov     rdi, r13
    syscall
    jmp     .nextfile
.cannotopen:
    mov     rdi, rbx
    call    report_missing
.nextfile:
    inc     r12
    jmp     .onefile

.recursive:
    cmp     qword [filecount], 0
    jne     .eachtree
    mov     qword [files], s_dot
    mov     qword [filecount], 1
.eachtree:
    xor     r12, r12
.onetree:
    cmp     r12, [filecount]
    jae     .finished
    mov     rbx, [files + r12 * 8]
    inc     qword [tried]
    mov     rdi, rbx
    mov     rsi, s_dash
    call    str_equal
    test    al, al
    jz      .walkit
    xor     rdi, rdi
    mov     rsi, rbx
    call    do_grep
    jmp     .nexttree
.walkit:
    mov     rdi, rbx
    call    path_set
    mov     rdi, 1
    call    walk_path
.nexttree:
    inc     r12
    jmp     .onetree

.finished:
    call    out_flush
    mov     rax, [tried]
    cmp     rax, [filecount]
    jae     .settle
    cmp     byte [opt_q], 0
    je      .out
    cmp     qword [found], 0
    je      .out
.settle:
    mov     rax, 1
    cmp     qword [found], 0
    je      .store
    xor     rax, rax
.store:
    mov     [exitcode], rax
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret

report_missing:
    cmp     byte [opt_s], 0
    jne     .out
    push    rdi
    call    out_flush
    write   STDERR_FILENO, e_prefix, e_prefix_l
    pop     rdi
    push    rdi
    call    strlen_of
    mov     rdx, rax
    pop     rsi
    mov     rax, SYS_WRITE
    mov     rdi, STDERR_FILENO
    syscall
    write   STDERR_FILENO, e_nofile, e_nofile_l
.out:
    ret
