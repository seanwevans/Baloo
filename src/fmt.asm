; src/fmt.asm -- fmt(1): reflow paragraphs to a target width.
; Usage: fmt [-w WIDTH] [FILE...]   (no FILE or "-" = stdin, default width 75).
;
; Consecutive non-blank lines form a paragraph whose words are re-wrapped so a
; line breaks before a word would reach the width (pos + word + separator >=
; width, matching toybox). A paragraph keeps the indentation of its first line;
; blank or whitespace-only lines are emitted as paragraph separators.

    %include "include/sysdefs.inc"

    %define PROG "fmt"

    %include "include/util.inc"
    %include "include/permute.inc"

    %define OBUFCAP 65536               ;output is flushed as it fills

section .bss
    obuf        resb OBUFCAP
    status      resb 1
    inlen       resq 1
    obuf_len    resq 1
    cur_fd      resq 1
    width       resq 1
    pos         resq 1
    level       resq 1
    fl_ptr      resq 1
    fl_len      resq 1
    fl_idx      resq 1
    fl_indent   resq 1
    fl_levelcols resq 1
    fl_wstart   resq 1
    fl_wlen     resq 1
    fl_cnt      resq 1

section .rodata
    optstring   db "w:", 0
    dash        db "-", 0

section .text
global _start

_start:
    args_init
    mov     qword [width], 75
.options:
    mov     rdi, optstring
    call    getopt_any
    test    al, al
    jz      .parsed
    cmp     al, '?'
    je      .usage
    mov     rdi, [opt_arg]
    call    parse_uint
    jc      .badwidth
    test    rax, rax
    jle     .badwidth
    mov     [width], rax
    jmp     .options

.parsed:
    xor     r15, r15                    ;bytes of input read
    call    next_arg
    test    rax, rax
    jnz     .file
    mov     rax, dash
.file:
    mov     r14, rax
    mov     rdi, rax
    call    open_in
    jc      .failed
    mov     [cur_fd], rax
    mov     rdi, rax
    call    slurp_append                ;grows as needed; keeps r12-r15
    mov     r15, rdx
    mov     rdi, [cur_fd]
    call    close_in
    mov     rax, [slurp_err]
    test    rax, rax
    jz      .next
    mov     qword [slurp_err], 0
    mov     rdi, r14
    call    warn_errno
.failed:
    mov     byte [status], 1
.next:
    call    next_arg
    test    rax, rax
    jnz     .file

.process:
    mov     [inlen], r15
    cmp     qword [slurp_ptr], 0
    jne     .havebuf
    xor     rdi, rdi                    ;nothing was readable: empty input
    call    xalloc
    mov     [slurp_ptr], rax
.havebuf:
    mov     rbp, [slurp_ptr]            ;input base (stable from here on)
    xor     r12, r12                    ;position in the input
.lineloop:
    cmp     r12, [inlen]
    jge     .flush
    mov     r14, r12
.findnl:
    cmp     r14, [inlen]
    jge     .gotline
    cmp     byte [rbp + r14], WHITESPACE_NL
    je      .gotline
    inc     r14
    jmp     .findnl
.gotline:
    lea     rax, [rbp + r12]
    mov     [fl_ptr], rax
    mov     rax, r14
    sub     rax, r12
    mov     [fl_len], rax
    call    fmt_line
    mov     r12, r14
    cmp     r12, [inlen]
    jge     .flush
    inc     r12
    jmp     .lineloop
.flush:
    cmp     qword [pos], 0
    je      .write
    mov     al, WHITESPACE_NL
    call    append_byte
.write:
    call    obuf_flush
    movzx   edi, byte [status]
    jmp     finish_rdi
.badwidth:
    die     1, "invalid width"
.usage:
    usage   1, "fmt [-w WIDTH] [FILE...]"

; fmt_line: reflow the line at [fl_ptr]/[fl_len]. Preserves r12/r14.
fmt_line:
    mov     qword [fl_idx], 0
    mov     qword [fl_levelcols], 0
.imeas:
    mov     rax, [fl_idx]
    cmp     rax, [fl_len]
    jge     .iend
    mov     rsi, [fl_ptr]
    movzx   eax, byte [rsi + rax]
    call    isws
    test    rax, rax
    jz      .iend
    mov     rsi, [fl_ptr]
    mov     rcx, [fl_idx]
    movzx   eax, byte [rsi + rcx]
    cmp     al, 9
    jne     .isp
    mov     rax, [fl_levelcols]
    and     rax, 7
    mov     rcx, 8
    sub     rcx, rax
    add     [fl_levelcols], rcx
    jmp     .inext
.isp:
    cmp     al, ' '
    jne     .inext
    inc     qword [fl_levelcols]
.inext:
    inc     qword [fl_idx]
    jmp     .imeas
.iend:
    mov     rax, [fl_idx]
    mov     [fl_indent], rax
    cmp     rax, [fl_len]
    jne     .notblank
    mov     al, WHITESPACE_NL
    call    append_byte
    mov     qword [level], 0
    cmp     qword [pos], 0
    je      .b2
    mov     al, WHITESPACE_NL
    call    append_byte
.b2:
    mov     qword [pos], 0
    ret
.notblank:
    mov     rax, [fl_levelcols]
    cmp     rax, [level]
    je      .samelevel
    cmp     qword [pos], 0
    je      .lvlset
    mov     al, WHITESPACE_NL
    call    append_byte
    mov     qword [pos], 0
.lvlset:
.samelevel:
    mov     rax, [fl_levelcols]
    mov     [level], rax
.wloop:
    mov     rax, [fl_idx]
    cmp     rax, [fl_len]
    jge     .wdone
    mov     [fl_wstart], rax
.wscan:
    mov     rax, [fl_idx]
    cmp     rax, [fl_len]
    jge     .wend
    mov     rsi, [fl_ptr]
    movzx   eax, byte [rsi + rax]
    call    isws
    test    rax, rax
    jnz     .wend
    inc     qword [fl_idx]
    jmp     .wscan
.wend:
    mov     rax, [fl_idx]
    sub     rax, [fl_wstart]
    mov     [fl_wlen], rax
    mov     [fl_cnt], rax
    mov     rax, [pos]
    add     rax, [fl_cnt]
    cmp     qword [pos], 0
    je      .ns
    inc     rax
.ns:
    cmp     rax, [width]
    jl      .place
    cmp     qword [pos], 0
    je      .place
    mov     al, WHITESPACE_NL
    call    append_byte
    mov     qword [pos], 0
.place:
    cmp     qword [pos], 0
    jne     .notfirst
    mov     rax, [level]
    mov     [pos], rax
    cmp     qword [fl_indent], 0
    je      .pw
    mov     rsi, [fl_ptr]
    mov     rdx, [fl_indent]
    call    append_range
    jmp     .pw
.notfirst:
    mov     al, ' '
    call    append_byte
    inc     qword [fl_cnt]
.pw:
    mov     rsi, [fl_ptr]
    add     rsi, [fl_wstart]
    mov     rdx, [fl_wlen]
    call    append_range
    mov     rax, [fl_cnt]
    add     [pos], rax
.skipws:
    mov     rax, [fl_idx]
    cmp     rax, [fl_len]
    jge     .wloop
    mov     rsi, [fl_ptr]
    movzx   eax, byte [rsi + rax]
    call    isws
    test    rax, rax
    jz      .wloop
    inc     qword [fl_idx]
    jmp     .skipws
.wdone:
    ret

; isws: al = byte -> rax = 1 if ASCII whitespace else 0.
isws:
    cmp     al, ' '
    je      .y
    cmp     al, 9
    jb      .n
    cmp     al, 13
    jbe     .y
.n:
    xor     rax, rax
    ret
.y:
    mov     rax, 1
    ret

; append_byte: al -> obuf (flushing first when it is full).
append_byte:
    cmp     qword [obuf_len], OBUFCAP
    jb      .store
    call    obuf_flush
.store:
    mov     rcx, [obuf_len]
    mov     [obuf + rcx], al
    inc     qword [obuf_len]
    ret

; append_range: rsi = ptr, rdx = length -> obuf.
append_range:
    xor     rcx, rcx
.l:
    cmp     rcx, rdx
    jge     .d
    cmp     qword [obuf_len], OBUFCAP
    jb      .store
    call    obuf_flush
.store:
    mov     al, [rsi + rcx]
    mov     r8, [obuf_len]
    mov     [obuf + r8], al
    inc     qword [obuf_len]
    inc     rcx
    jmp     .l
.d:
    ret

; obuf_flush: write obuf to stdout, resuming after short writes, and empty
; it. Preserves every register its callers keep live.
obuf_flush:
    push    rax
    push    rcx
    push    rdx
    push    rsi
    push    rdi
    push    r11
    mov     rsi, obuf
    mov     rdx, [obuf_len]
    mov     rdi, STDOUT_FILENO
    call    write_all
    jc      out_failed
    mov     qword [obuf_len], 0
    pop     r11
    pop     rdi
    pop     rsi
    pop     rdx
    pop     rcx
    pop     rax
    ret
