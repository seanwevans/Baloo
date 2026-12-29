; ---------------------------------------------------------------------------
; do_grep: one file, from its descriptor rdi, called rsi.
; ---------------------------------------------------------------------------
do_grep:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    mov     r15, rdi
    mov     [curname], rsi
    cmp     byte [opt_r], 0
    jne     .named
    inc     qword [tried]
.named:
    test    r15, r15
    jnz     .binary
    mov     qword [curname], s_stdin
.binary:
    mov     qword [is_binary], 0
    cmp     byte [opt_a], 0
    jne     .start
    mov     rdi, r15
    call    check_binary
    cmp     qword [is_binary], 0
    je      .start
    cmp     byte [opt_I], 0
    je      .start
    jmp     .out
.start:
    mov     rdi, r15
    call    reader_init
    mov     qword [g_lcount], 0
    mov     qword [g_mcount], 0
    mov     qword [g_offset], 0
    mov     qword [g_after], 0
    mov     qword [g_before], 0
    mov     qword [g_new], 1
    mov     qword [barspending], 0
    mov     qword [ctx_head], 0
    mov     qword [ctx_tail], 0
.line:
    call    read_line
    test    rax, rax
    jz      .eof
    mov     [g_rawlen], rax
    inc     qword [g_lcount]
    mov     qword [g_start], 0
    mov     qword [g_matched], 0
    mov     qword [g_move], 0
    xor     rcx, rcx
.clearrx:
    cmp     rcx, [regexcount]
    jae     .cleared
    mov     qword [rx_rc + rcx * 8], 0
    inc     rcx
    jmp     .clearrx
.cleared:
    cmp     qword [g_new], 0
    je      .afterline

.matchloop:
    call    line_match
; a match of no length under -o gets us nowhere, so step past it
    cmp     qword [g_rc], 0
    jne     .checkx
    cmp     byte [opt_o], 0
    je      .checkx
    mov     al, [opt_v]
    or      al, [opt_x]
    or      al, [opt_c]
    or      al, [opt_l]
    or      al, [opt_L]
    or      al, [opt_q]
    jnz     .checkx
    mov     rax, [g_meo]
    cmp     rax, [g_mso]
    jne     .checkx
    inc     qword [g_matched]           ;it is one, though there is nothing
    mov     qword [found], 1            ;to print
    inc     rax
    mov     [g_move], rax
    jmp     .advance
.checkx:
    cmp     qword [g_rc], 0
    jne     .invert
    cmp     byte [opt_x], 0
    je      .invert
    cmp     qword [g_mso], 0
    jne     .notwhole
    mov     rax, [g_ulen]
    sub     rax, [g_start]
    cmp     rax, [g_meo]
    je      .invert
.notwhole:
    mov     qword [g_rc], 1
.invert:
    cmp     byte [opt_v], 0
    je      .plain
    cmp     byte [opt_o], 0
    je      .vwhole
    cmp     qword [g_rc], 0
    jne     .vnomatch
    cmp     qword [g_mso], 0
    jne     .vtrim
    mov     rax, [g_meo]
    mov     [g_move], rax
    jmp     .advance
.vtrim:
    mov     rax, [g_mso]
    mov     [g_meo], rax
    jmp     .vdone
.vnomatch:
    mov     rax, [g_ulen]
    sub     rax, [g_start]
    mov     [g_meo], rax
    jmp     .vdone
.vwhole:
    cmp     qword [g_rc], 0
    je      .endmatch
    mov     rax, [g_ulen]
    sub     rax, [g_start]
    mov     [g_meo], rax
.vdone:
    mov     qword [g_mso], 0
    jmp     .accept
.plain:
    cmp     qword [g_rc], 0
    jne     .endmatch
.accept:
    cmp     qword [barspending], 0
    je      .nobars
    mov     rdi, s_bars
    mov     rsi, 3
    call    out_bytes
    mov     qword [barspending], 0
.nobars:
    inc     qword [g_matched]
    mov     qword [found], 1
    cmp     byte [opt_q], 0
    je      .notquiet
    mov     qword [exitcode], 0
    call    out_flush
    mov     rax, SYS_EXIT
    xor     rdi, rdi
    syscall
.notquiet:
    cmp     byte [opt_L], 0
    jne     .out
    cmp     byte [opt_l], 0
    je      .display
    mov     rdi, [curname]
    call    out_str
    xor     eax, eax
    cmp     byte [opt_Z], 0
    jne     .lnodelim
    mov     al, WHITESPACE_NL
.lnodelim:
    call    out_char
    jmp     .out
.display:
    cmp     byte [opt_c], 0
    jne     .step
; the byte the match starts at, counted from the beginning of the file
    mov     r13, 1
    add     r13, [g_offset]
    add     r13, [g_start]
    cmp     byte [opt_o], 0
    je      .havebcount
    add     r13, [g_mso]
.havebcount:
    cmp     qword [is_binary], 0
    je      .notbinary
    cmp     qword [g_matched], 1
    jne     .step
    mov     rdi, s_binary1
    mov     rsi, s_binary1_l
    call    out_bytes
    mov     rdi, [curname]
    call    out_str
    mov     rdi, s_binary2
    mov     rsi, s_binary2_l
    call    out_bytes
    jmp     .step
.notbinary:
    cmp     byte [opt_o], 0
    je      .wholeline
    mov     rdi, [g_line]
    add     rdi, [g_start]
    add     rdi, [g_mso]
    mov     sil, ':'
    mov     rdx, [curname]
    mov     rcx, [g_lcount]
    mov     r8, r13
    mov     r9, [g_meo]
    sub     r9, [g_mso]
    call    outline
    jmp     .step
.wholeline:
    call    flush_context
    cmp     qword [g_matched], 1
    jne     .colorpart
    mov     rdi, [g_line]
    cmp     byte [opt_color], 0
    je      .haveline
    xor     rdi, rdi
.haveline:
    mov     sil, ':'
    mov     rdx, [curname]
    mov     rcx, [g_lcount]
    mov     r8, r13
    mov     r9, [g_ulen]
    call    outline
.colorpart:
    cmp     byte [opt_color], 0
    je      .setafter
    mov     rdi, c_grey
    call    out_str
    mov     rdi, [g_line]
    add     rdi, [g_start]
    mov     rsi, [g_mso]
    call    out_bytes
    mov     rdi, c_red
    call    out_str
    mov     rdi, [g_line]
    add     rdi, [g_start]
    add     rdi, [g_mso]
    mov     rsi, [g_meo]
    sub     rsi, [g_mso]
    call    out_bytes
.setafter:
    cmp     qword [opt_A], 0
    je      .step
    mov     rax, [opt_A]
    inc     rax
    mov     [g_after], rax
.step:
    mov     rax, [g_meo]
    mov     [g_move], rax
    cmp     rax, [g_mso]
    je      .endmatch
.advance:
    mov     rax, [g_start]
    add     rax, [g_move]
    mov     [g_start], rax
    cmp     rax, [g_ulen]
    jae     .endmatch
    mov     rcx, [g_line]
    cmp     byte [rcx + rax], 0
    je      .endmatch
    jmp     .matchloop

.endmatch:
.afterline:
    mov     rax, [g_rawlen]
    add     [g_offset], rax
    cmp     qword [g_matched], 0
    je      .nomatch
    cmp     byte [opt_color], 0
    je      .counted
    cmp     byte [opt_o], 0
    jne     .counted
    mov     rdi, c_grey
    call    out_str
    mov     rax, [g_ulen]
    cmp     rax, [g_start]
    jbe     .tailend
    mov     rdi, [g_line]
    add     rdi, [g_start]
    mov     rsi, [g_ulen]
    sub     rsi, [g_start]
    call    out_bytes
.tailend:
    movzx   eax, byte [delim]
    call    out_char
.counted:
    inc     qword [g_mcount]
    jmp     .limit
.nomatch:
    xor     r14, r14                    ;whether this line is being dropped
    cmp     qword [g_after], 0
    jne     .discarding
    cmp     qword [opt_B], 0
    je      .nodiscard
.discarding:
    mov     r14, 1
.nodiscard:
    cmp     qword [g_after], 0
    je      .holdback
    dec     qword [g_after]
    cmp     qword [g_after], 0
    je      .holdback
    mov     rdi, [g_line]
    mov     sil, '-'
    mov     rdx, [curname]
    mov     rcx, [g_lcount]
    mov     r8, [g_offset]              ;by now that of the next line
    sub     r8, [g_rawlen]
    inc     r8
    mov     r9, [g_ulen]
    call    outline
    xor     r14, r14
.holdback:
    test    r14, r14
    jz      .maybebars
    cmp     qword [opt_B], 0
    je      .maybebars
    call    push_context
    mov     rax, [g_before]
    inc     rax
    mov     [g_before], rax
    cmp     rax, [opt_B]
    ja      .dropoldest
    xor     r14, r14
    jmp     .maybebars
.dropoldest:
    call    pop_context
    dec     qword [g_before]
.maybebars:
    test    r14, r14
    jz      .limit
    cmp     qword [g_mcount], 0
    je      .limit
    mov     qword [barspending], 1
.limit:
    cmp     byte [have_m], 0
    je      .line
    mov     rax, [g_mcount]
    cmp     rax, [opt_m]
    jb      .line
    cmp     qword [g_after], 0
    je      .eof
    mov     qword [g_new], 0
    jmp     .line

.eof:
    cmp     byte [opt_L], 0
    je      .maybecount
    mov     rdi, [curname]
    call    out_str
    movzx   eax, byte [delim]
    call    out_char
    jmp     .out
.maybecount:
    cmp     byte [opt_c], 0
    je      .out
    xor     rdi, rdi
    mov     sil, ':'
    mov     rdx, [curname]
    mov     rcx, [g_mcount]
    xor     r8, r8
    mov     r9, 1
    call    outline
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; grow: make the mapping whose address and size are at rdi hold at least rsi
; bytes
grow:
    push    rbx
    push    r12
    mov     rbx, rdi
    mov     r12, [rbx + 8]
    test    r12, r12
    jnz     .double
    mov     r12, LINECAP / 2
.double:
    add     r12, r12
    cmp     r12, rsi
    jb      .double
    mov     rdi, [rbx]
    test    rdi, rdi
    jz      .first
    mov     eax, SYS_MREMAP
    mov     rsi, [rbx + 8]
    mov     rdx, r12
    mov     r10d, SLURP_MAYMOVE
    syscall
    cmp     rax, -4095
    jae     slurp_oom
    jmp     .set
.first:
    mov     rdi, r12
    call    xalloc
.set:
    mov     [rbx], rax
    mov     [rbx + 8], r12
    pop     r12
    pop     rbx
    ret

; push_context / pop_context / flush_context: the lines held back so that -B
; can show what came before a match.
push_context:
    mov     rax, [ctx_head]             ;when more than half is no longer
    cmp     rax, LINECAP                ;needed the rest moves to the front
    jb      .placed
    mov     rcx, [ctx_tail]
    sub     rcx, rax
    cmp     rcx, rax
    ja      .placed
    mov     rdi, [ctxbuf]
    lea     rsi, [rdi + rax]
    mov     [ctx_tail], rcx
    mov     qword [ctx_head], 0
    rep     movsb
.placed:
    mov     rsi, [ctx_tail]
    add     rsi, [g_ulen]
    add     rsi, 16
    cmp     rsi, [ctxcap]
    jbe     .room
    mov     rdi, ctxbuf
    call    grow
.room:
    mov     rdi, [ctxbuf]
    add     rdi, [ctx_tail]
    mov     rcx, [g_ulen]
    mov     [rdi], rcx
    mov     rax, [g_offset]
    sub     rax, [g_rawlen]
    mov     [rdi + 8], rax
    add     rdi, 16
    lea     rax, [rcx + 16]
    add     [ctx_tail], rax
    mov     rsi, [g_line]
    rep     movsb
    ret

pop_context:
    mov     rax, [ctxbuf]
    mov     rcx, [ctx_head]
    add     rcx, [rax + rcx]
    add     rcx, 16
    mov     [ctx_head], rcx
    ret

flush_context:
    push    rbx
.entry:
    mov     rbx, [ctx_head]
    cmp     rbx, [ctx_tail]
    jae     .out
    add     rbx, [ctxbuf]
    lea     rdi, [rbx + 16]
    mov     sil, '-'
    mov     rdx, [curname]
    mov     rcx, [g_lcount]
    sub     rcx, [g_before]
    mov     r8, [rbx + 8]
    inc     r8
    mov     r9, [rbx]
    call    outline
    call    pop_context
    dec     qword [g_before]
    jmp     .entry
.out:
    pop     rbx
    ret

; check_binary: a file whose first bytes are not valid UTF-8 is treated as
; binary. Only a file that can be seeked is looked at, since a pipe cannot be
; put back.
check_binary:
    push    rbx
    push    r12
    push    r13
    mov     r13, rdi
    mov     rax, SYS_LSEEK_ID
    mov     rdi, r13
    xor     rsi, rsi
    mov     rdx, 1                      ;SEEK_CUR
    syscall
    test    rax, rax
    jnz     .out
    mov     rax, SYS_READ
    mov     rdi, r13
    mov     rsi, readbuf
    mov     rdx, 256
    syscall
    test    rax, rax
    jle     .out
    mov     r12, rax
    push    r12
    mov     rax, SYS_LSEEK_ID
    mov     rdi, r13
    mov     rsi, r12
    neg     rsi
    mov     rdx, 1
    syscall
    pop     r12
    xor     rbx, rbx
.scan:
    cmp     rbx, r12
    jae     .out
    mov     rdi, readbuf
    add     rdi, rbx
    mov     rsi, r12
    sub     rsi, rbx
    call    utf8_step                   ;-> rax bytes, or 0 when it is not
    test    rax, rax
    jz      .binary
    add     rbx, rax
    jmp     .scan
.binary:
    mov     qword [is_binary], 1
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret

; utf8_step: how many bytes the character at rdi takes, or zero when the rsi
; bytes there are not a whole valid one.
utf8_step:
    movzx   eax, byte [rdi]
    test    al, 0x80
    jz      .one
    mov     rcx, 1
    mov     dl, al
    and     dl, 0xE0
    cmp     dl, 0xC0
    je      .two
    mov     dl, al
    and     dl, 0xF0
    cmp     dl, 0xE0
    je      .three
    mov     dl, al
    and     dl, 0xF8
    cmp     dl, 0xF0
    je      .four
    xor     rax, rax
    ret
.two:
    mov     rcx, 2
    jmp     .check
.three:
    mov     rcx, 3
    jmp     .check
.four:
    mov     rcx, 4
.check:
    cmp     rcx, rsi
    ja      .truncated
    mov     rdx, 1
.cont:
    cmp     rdx, rcx
    jae     .ok
    movzx   eax, byte [rdi + rdx]
    and     al, 0xC0
    cmp     al, 0x80
    jne     .bad
    inc     rdx
    jmp     .cont
.ok:
    mov     rax, rcx
    ret
.bad:
    xor     rax, rax
    ret
.truncated:
    mov     rax, rsi                    ;a character cut short is not binary
    ret
.one:
    mov     rax, 1
    ret
