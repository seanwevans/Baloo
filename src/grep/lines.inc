; ---------------------------------------------------------------------------
; The direct match. A plain pattern is filed under its first literal
; character, so at each position only the patterns that could possibly start
; there are tried, longest first.
;
; The pattern cursor moves on its own: a backslash steps it forward so that
; the character after it is compared, while the position in the line keeps
; counting from where the match began.
; ---------------------------------------------------------------------------

; fast_match: look for a plain pattern in the line from g_start onwards.
;   al = 1 on a match, with g_so and g_eo bracketing it, measured from
;   g_start.
fast_match:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    cmp     qword [patcount], 0
    je      .nomatch
    mov     r12, [g_start]              ;the position being tried
.position:
    mov     rax, [g_ulen]
    cmp     r12, rax
    ja      .nomatch
    mov     rcx, [g_line]
    movzx   eax, byte [rcx + r12]
    cmp     r12, [g_ulen]
    jne     .havechar
    xor     eax, eax                    ;past the end, nothing stands there
.havechar:
    cmp     byte [opt_i], 0
    je      .keyready
    call    upper_al
    movzx   eax, al
.keyready:
    mov     r13, [bucket + rax * 8]
.pattern:
    cmp     r13, -1
    je      .nextposition
    mov     rbx, [pat_ptr + r13 * 8]
    cmp     byte [opt_F], 0
    jne     .nocaret
    cmp     byte [rbx], '^'
    jne     .nocaret
    test    r12, r12
    jnz     .nextpattern
    inc     rbx
.nocaret:
    xor     r14, r14                    ;characters matched so far
.compare:
    movzx   eax, byte [rbx + r14]
    test    al, al
    jz      .ended
    mov     rcx, r12
    add     rcx, r14
    cmp     rcx, [g_ulen]
    jae     .ended
    cmp     byte [opt_F], 0
    jne     .literal
    cmp     al, '.'
    je      .anychar
    cmp     al, '\'
    jne     .maybedollar
    cmp     byte [rbx + r14 + 1], 0
    je      .literal
    inc     rbx
    jmp     .literal
.maybedollar:
    cmp     al, '$'
    jne     .literal
    cmp     byte [rbx + r14 + 1], 0
    je      .ended
.literal:
    movzx   eax, byte [rbx + r14]
    mov     rcx, [g_line]
    mov     rdx, r12
    add     rdx, r14
    movzx   ecx, byte [rcx + rdx]
    cmp     byte [opt_i], 0
    je      .compareraw
    push    rcx
    call    upper_al
    pop     rcx
    push    rax
    mov     al, cl
    call    upper_al
    mov     rcx, rax
    pop     rax
.compareraw:
    cmp     al, cl
    jne     .nextpattern
.anychar:
    inc     r14
    jmp     .compare
.ended:
; the pattern is spent, unless what is left of it is a trailing dollar
; standing at the end of the line
    movzx   eax, byte [rbx + r14]
    test    al, al
    jz      .matched
    cmp     al, '$'
    jne     .nextpattern
    cmp     byte [rbx + r14 + 1], 0
    jne     .nextpattern
    mov     rcx, r12
    add     rcx, r14
    cmp     rcx, [g_ulen]
    jb      .nextpattern
.matched:
    mov     rax, r12
    sub     rax, [g_start]
    mov     [g_so], rax
    add     rax, r14
    mov     [g_eo], rax
    mov     rdi, [g_so]
    mov     rsi, [g_eo]
    call    match_word
    test    al, al
    jz      .nextpattern
    mov     al, 1
    jmp     .out
.nextpattern:
    mov     r13, [pat_next + r13 * 8]
    jmp     .pattern
.nextposition:
    cmp     byte [opt_x], 0
    jne     .nomatch
    inc     r12
    jmp     .position
.nomatch:
    xor     al, al
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; match_word: under -w a match has to be bounded by something that is not
; part of a word. rdi and rsi bracket it, measured from g_start.
match_word:
    cmp     byte [opt_w], 0
    je      .yes
    mov     rax, rdi
    add     rax, [g_start]
    test    rax, rax
    jz      .after
    mov     rcx, [g_line]
    add     rcx, [g_start]
    add     rcx, rdi
    movzx   eax, byte [rcx - 1]
    call    is_word_char
    test    al, al
    jnz     .no
.after:
    mov     rcx, [g_line]
    add     rcx, [g_start]
    movzx   eax, byte [rcx + rsi]
    call    is_word_char
    test    al, al
    jnz     .no
.yes:
    mov     al, 1
    ret
.no:
    xor     al, al
    ret

is_word_char:
    cmp     al, '_'
    je      .yes
    cmp     al, '0'
    jb      .no
    cmp     al, '9'
    jbe     .yes
    cmp     al, 'A'
    jb      .no
    cmp     al, 'Z'
    jbe     .yes
    cmp     al, 'a'
    jb      .no
    cmp     al, 'z'
    ja      .no
.yes:
    mov     al, 1
    ret
.no:
    xor     al, al
    ret

; ---------------------------------------------------------------------------
; line_match: the best match on the line from g_start -- the leftmost, and
; the longest of those. Plain patterns are tried first and a compiled one
; only replaces the answer when it reaches further left, or as far left and
; at least as far right.
;   al = 1 when something matched.
; ---------------------------------------------------------------------------
line_match:
    push    rbx
    push    r12
    push    r13
    mov     qword [g_so], 0
    mov     qword [g_eo], 0
    mov     qword [g_mso], 0
    mov     qword [g_meo], 0
    mov     qword [g_rc], 1
    call    fast_match
    test    al, al
    jz      .regexes
    mov     rax, [g_so]
    mov     [g_mso], rax
    mov     rax, [g_eo]
    mov     [g_meo], rax
    mov     qword [g_rc], 0
    mov     al, [opt_o]                 ;does it matter which match it is?
    or      al, [opt_x]
    or      al, [opt_color]
    jz      .done
.regexes:
    xor     r12, r12
.regex:
    cmp     r12, [regexcount]
    jae     .done
    cmp     qword [rx_rc + r12 * 8], 0
    jne     .nextregex
    mov     rax, [rx_so + r12 * 8]
    sub     rax, [g_move]
    mov     [rx_so + r12 * 8], rax
    mov     rcx, [rx_eo + r12 * 8]
    sub     rcx, [g_move]
    mov     [rx_eo + r12 * 8], rcx
    cmp     qword [g_matched], 0
    je      .execute
    cmp     rax, 0
    jge     .usecached
.execute:
    xor     r13, r13                    ;how far past the start to look
.retry:
    mov     rdi, [regexes + r12 * 8]
    mov     rsi, [g_line]
    add     rsi, [g_start]
    add     rsi, r13
    mov     rdx, [g_ulen]
    sub     rdx, [g_start]
    sub     rdx, r13
    xor     rcx, rcx
    mov     rax, [g_start]
    add     rax, r13
    test    rax, rax
    jz      .exec
    mov     rcx, 1
.exec:
    mov     r8d, [rx_entry + r12 * 4]
    mov     r9, [rx_first + r12 * 8]
    call    regex_exec
    test    al, al
    jz      .failed
    mov     rax, [rx_mso]
    add     rax, r13
    mov     [rx_so + r12 * 8], rax
    mov     rcx, [rx_meo]
    add     rcx, r13
    mov     [rx_eo + r12 * 8], rcx
; under -w a match that runs into a word is no use, but a later one may do
    mov     rdi, rax
    mov     rsi, rcx
    call    match_word
    test    al, al
    jnz     .accepted
    mov     r13, [rx_so + r12 * 8]
    inc     r13
    mov     rax, [g_ulen]
    sub     rax, [g_start]
    cmp     r13, rax
    ja      .failed
    jmp     .retry
.accepted:
    mov     qword [rx_rc + r12 * 8], 0
    jmp     .usecached
.failed:
    mov     qword [rx_rc + r12 * 8], 1
.usecached:
    cmp     qword [rx_rc + r12 * 8], 0
    jne     .nextregex
    mov     rdi, [rx_so + r12 * 8]
    mov     rsi, [rx_eo + r12 * 8]
    call    match_word
    test    al, al
    jz      .nextregex
    cmp     qword [g_rc], 0
    jne     .take
    mov     rax, [rx_so + r12 * 8]
    cmp     rax, [g_mso]
    jb      .take
    jne     .nextregex
    mov     rax, [rx_eo + r12 * 8]
    cmp     rax, [g_meo]
    jb      .nextregex
.take:
    mov     rax, [rx_so + r12 * 8]
    mov     [g_mso], rax
    mov     rax, [rx_eo + r12 * 8]
    mov     [g_meo], rax
    mov     qword [g_rc], 0
.nextregex:
    inc     r12
    jmp     .regex
.done:
    xor     al, al
    cmp     qword [g_rc], 0
    jne     .out
    mov     al, 1
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret

; ---------------------------------------------------------------------------
; outline: one line of output, with whichever prefixes are in force.
;   rdi = text or zero, sil = the character after a prefix, rdx = name,
;   rcx = line number, r8 = byte offset plus one, r9 = how much text
; ---------------------------------------------------------------------------
outline:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    mov     rbx, rdi
    mov     r12, rdx
    mov     r13, rcx
    mov     r14, r8
    mov     r15, r9
    mov     [g_dash], sil
    test    r15, r15
    jnz     .prefix
    cmp     byte [opt_o], 0
    jne     .out
.prefix:
    test    r12, r12
    jz      .nonames
    cmp     byte [opt_H], 0
    je      .nonames
    mov     rdi, c_purple
    call    out_color
    mov     rdi, r12
    call    out_str
    mov     rdi, c_cyan
    call    out_color
    movzx   eax, byte [g_dash]
    call    out_char
.nonames:
    cmp     byte [opt_c], 0
    je      .linenum
    mov     rdi, c_grey
    call    out_color
    mov     rdi, r13
    call    out_number
    movzx   eax, byte [delim]
    call    out_char
    jmp     .byteoff
.linenum:
    test    r13, r13
    jz      .byteoff
    cmp     byte [opt_n], 0
    je      .byteoff
    mov     rdi, r13
    call    out_numdash
.byteoff:
    test    r14, r14
    jz      .text
    cmp     byte [opt_b], 0
    je      .text
    lea     rdi, [r14 - 1]
    call    out_numdash
.text:
    test    rbx, rbx
    jz      .out
    cmp     byte [opt_color], 0
    je      .plain
    cmp     byte [opt_o], 0
    je      .greytext
    mov     rdi, c_red
    call    out_color
    jmp     .plain
.greytext:
    mov     rdi, c_grey
    call    out_color
.plain:
    mov     rdi, rbx
    mov     rsi, r15
    call    out_bytes
    movzx   eax, byte [delim]
    call    out_char
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

out_numdash:
    push    rbx
    mov     rbx, rdi
    mov     rdi, c_green
    call    out_color
    mov     rdi, rbx
    call    out_number
    mov     rdi, c_cyan
    call    out_color
    movzx   eax, byte [g_dash]
    call    out_char
    pop     rbx
    ret

out_color:
    cmp     byte [opt_color], 0
    je      .out
    jmp     out_str
.out:
    ret

; ---------------------------------------------------------------------------
; Reading a file a line at a time. The delimiter is a newline, or a NUL byte
; under -z.
; ---------------------------------------------------------------------------
reader_init:
    mov     [readfd], rdi
    mov     qword [readpos], 0
    mov     qword [readend], 0
    mov     qword [readeof], 0
    ret

; read_line: rax is how many bytes the line took up including its delimiter,
; or zero at the end. g_ulen is the length without it.
read_line:
    push    rbx
    push    r12
    xor     rbx, rbx                    ;bytes gathered
.byte:
    mov     rax, [readpos]
    cmp     rax, [readend]
    jb      .have
    cmp     qword [readeof], 0
    jne     .done
    mov     rax, SYS_READ
    mov     rdi, [readfd]
    mov     rsi, readbuf
    mov     rdx, READCAP
    syscall
    test    rax, rax
    jg      .filled
    mov     qword [readeof], 1
    jmp     .done
.filled:
    mov     qword [readpos], 0
    mov     [readend], rax
    jmp     .byte
.have:
    lea     rax, [rbx + 2]              ;the byte and a NUL after the last
    cmp     rax, [linecap]
    jbe     .store
    mov     rdi, linebuf
    mov     rsi, rax
    call    grow
.store:
    mov     rax, [readpos]
    movzx   ecx, byte [readbuf + rax]
    inc     rax
    mov     [readpos], rax
    mov     rdx, [linebuf]
    mov     [rdx + rbx], cl
    inc     rbx
    cmp     cl, [delim]
    jne     .byte
.done:
    test    rbx, rbx
    jz      .empty
    mov     r12, rbx
    mov     al, [delim]
    mov     rdx, [linebuf]
    cmp     [rdx + rbx - 1], al
    jne     .noterm
    dec     rbx
.noterm:
    mov     [g_ulen], rbx
    mov     byte [rdx + rbx], 0
    mov     [g_line], rdx
    mov     rax, r12
    pop     r12
    pop     rbx
    ret
.empty:
    xor     rax, rax
    pop     r12
    pop     rbx
    ret
