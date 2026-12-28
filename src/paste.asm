; src/paste.asm -- paste(1): merge corresponding lines of files.
; Usage: paste [-s] [-d LIST] [FILE...]   ("-" or no FILE = stdin).
;
; Default (parallel) mode reads one line from each file per output row, joined
; by the delimiter list (default tab), and keeps going until every file is
; exhausted; an exhausted file contributes an empty field. -s (serial) folds
; each file's lines onto a single output line. -d gives the delimiter list,
; cycled per gap; a delimiter unit may be an escape (\0 = none, \t, \n, \\) or
; a UTF-8 character with trailing zero-width combining marks.

    %include "include/sysdefs.inc"

    %define PROG "paste"

    %include "include/util.inc"
    %include "include/permute.inc"
    %include "include/lines.inc"

section .bss
    reader      resb LR_SIZE            ;standard input, or the file with -s
    readers     resq 1                  ;one pointer for each FILE, 0 at its end
    names       resq 1                  ;the operands
    nfiles      resq 1
    s_flag      resb 1
    status      resb 1
    dstr        resq 1                  ;delimiter list pointer
    dpos        resq 1                  ;current position in the list
    d_start     resq 1                  ;start of the current delimiter unit
    d_len       resq 1                  ;byte length of the current unit
    d_is_esc    resq 1                  ;unit is a single unescaped char
    esc_char    resb 1

section .rodata
    optstring   db "d:s", 0
    def_tab     db 9, 0
    dash        db "-", 0
    one_dash    dq dash

zw_ranges:
    dq 0x0300, 0x036F
    dq 0x0483, 0x0489
    dq 0x0591, 0x05BD
    dq 0x0610, 0x061A
    dq 0x064B, 0x065F
    dq 0x06D6, 0x06DC
    dq 0x1AB0, 0x1AFF
    dq 0x1DC0, 0x1DFF
    dq 0x200B, 0x200F
    dq 0x20D0, 0x20FF
    dq 0xFE20, 0xFE2F
    dq 0

wide_ranges:
    dq 0x1100, 0x115F
    dq 0x2329, 0x232A
    dq 0x2E80, 0x303E
    dq 0x3041, 0x33FF
    dq 0x3400, 0x4DBF
    dq 0x4E00, 0x9FFF
    dq 0xA000, 0xA4CF
    dq 0xAC00, 0xD7A3
    dq 0xF900, 0xFAFF
    dq 0xFE10, 0xFE19
    dq 0xFE30, 0xFE6F
    dq 0xFF00, 0xFF60
    dq 0xFFE0, 0xFFE6
    dq 0x20000, 0x3FFFD
    dq 0

section .text
global _start

_start:
    args_init
    mov     qword [dstr], def_tab
.options:
    mov     rdi, optstring
    call    getopt_any
    test    al, al
    jz      .parsed
    cmp     al, '?'
    je      .usage
    cmp     al, 's'
    je      .serially
    mov     rax, [opt_arg]
    mov     [dstr], rax
    jmp     .options
.serially:
    mov     byte [s_flag], 1
    jmp     .options

.parsed:
    mov     rax, [opt_idx]
    mov     rcx, [opt_argc]
    mov     rdx, [opt_argv]
    lea     rdx, [rdx + rax*8]
    sub     rcx, rax
    ja      .named
    mov     rdx, one_dash
    mov     ecx, 1
.named:
    mov     [names], rdx
    mov     [nfiles], rcx
    cmp     byte [s_flag], 0
    jne     .serial

    lea     rdi, [rcx*8]
    call    xalloc
    mov     [readers], rax
    mov     rdi, [nfiles]
    imul    rdi, rdi, LR_SIZE
    call    xalloc
    mov     r13, rax
    xor     ebx, ebx
.open:
    mov     rax, [names]
    mov     rdi, [rax + rbx*8]
    call    open_in
    jc      .openfail
    mov     rcx, [readers]
    mov     rdx, reader                 ;each "-" takes turns with the others
    test    rax, rax
    jz      .opened
    mov     rdx, r13
    mov     [rdx + LR_FD], rax
    add     r13, LR_SIZE
.opened:
    mov     [rcx + rbx*8], rdx
    inc     rbx
    cmp     rbx, [nfiles]
    jb      .open
    call    paste_parallel
    jmp     .done
.openfail:
    finish  1

.serial:
    xor     ebx, ebx
.file:
    mov     rax, [names]
    mov     rdi, [rax + rbx*8]
    call    open_in
    jc      .skip
    mov     r12, reader                 ;start over, but keep its buffer
    mov     [r12 + LR_FD], rax
    xor     eax, eax
    mov     [r12 + LR_POS], rax
    mov     [r12 + LR_END], rax
    mov     [r12 + LR_EOF], rax
    mov     [r12 + LR_ERR], rax
    call    paste_seq
    mov     rdi, [r12 + LR_FD]
    call    close_in
    jmp     .next
.skip:
    mov     byte [status], 1
.next:
    inc     rbx
    cmp     rbx, [nfiles]
    jb      .file
.done:
    movzx   edi, byte [status]
    jmp     finish_rdi
.usage:
    usage   1, "paste [-s] [-d LIST] [FILE...]"

; line: the next one of reader number rbx, r12 -> rsi, rdx; CF set at the end
line:
    mov     rdi, r12
    call    lr_next
    jnc     .out
    mov     rax, [r12 + LR_ERR]
    test    rax, rax
    jz      .end
    mov     qword [r12 + LR_ERR], 0
    mov     byte [status], 1
    mov     rdi, [names]
    mov     rdi, [rdi + rbx*8]
    call    warn_errno
.end:
    stc
.out:
    ret

; paste_parallel: one line per file per row until all are exhausted.
paste_parallel:
.row:
    mov     rax, [dstr]
    mov     [dpos], rax                 ;reset the delimiter cycle
    xor     ebx, ebx                    ;file
    xor     r13d, r13d                  ;any output this row
    xor     r14d, r14d                  ;delimiters due
.slot:
    mov     rax, [readers]
    mov     r12, [rax + rbx*8]
    test    r12, r12
    jz      .empty
    call    line
    jnc     .field
    mov     rdi, [r12 + LR_FD]
    call    close_in
    mov     rax, [readers]
    mov     qword [rax + rbx*8], 0
.empty:
    test    r13d, r13d
    jz      .next                       ;only if others still have a line
    xor     edx, edx
.field:
    mov     r13d, 1
    mov     rbp, rdx
    mov     r12, rsi
.delimiter:
    test    r14, r14
    jz      .text
    call    emit_one_delim
    dec     r14
    jmp     .delimiter
.text:
    mov     rsi, r12
    mov     rdx, rbp
    call    out_buf
.next:
    inc     r14
    inc     rbx
    cmp     rbx, [nfiles]
    jb      .slot
    test    r13d, r13d
    jz      .done
    mov     al, 10
    call    out_byte
    jmp     .row
.done:
    ret

; paste_seq: put all lines of the reader r12 on one line.
paste_seq:
    push    r13
    push    r14
    mov     rax, [dstr]
    mov     [dpos], rax
    call    line
    jc      .done
.line:
    call    out_buf
    call    line
    jc      .done
    mov     r13, rsi
    mov     r14, rdx
    call    emit_one_delim
    mov     rsi, r13
    mov     rdx, r14
    jmp     .line
.done:
    mov     al, 10
    call    out_byte
    pop     r14
    pop     r13
    ret

; emit_one_delim: output the next delimiter unit and advance [dpos]. Cycles the
; list; preserves r12-r15.
emit_one_delim:
    mov     qword [d_is_esc], 0
    mov     qword [d_len], 0
    mov     rsi, [dstr]
    cmp     byte [rsi], 0
    je      .wrap                       ;empty list: emit nothing
    mov     rsi, [dpos]
    mov     [d_start], rsi
    movzx   eax, byte [rsi]
    cmp     al, 0x5C                    ;backslash
    je      .escape
.utf:
    mov     rdi, [dpos]
    call    utf8_char                   ;rax = byte length, rdx = codepoint
    test    rax, rax
    jle     .utf_end
    add     [dpos], rax
    mov     rdi, rdx
    call    wcwidth
    test    rax, rax
    jz      .utf                        ;zero width: accumulate combining marks
    jns     .utf_end                    ;positive width: this char ends the unit
    mov     rax, [d_start]              ;control: unit is one byte
    inc     rax
    mov     [dpos], rax
.utf_end:
    mov     rax, [dpos]
    sub     rax, [d_start]
    mov     [d_len], rax
    jmp     .wrap
.escape:
    inc     qword [dpos]                ;skip the backslash
    mov     rax, [dpos]
    movzx   ecx, byte [rax]
    cmp     cl, '0'
    jne     .esc_other
    inc     qword [dpos]                ;\0 -> emit nothing
    mov     qword [d_len], 0
    jmp     .wrap
.esc_other:
    movzx   edi, cl
    call    unescape
    test    al, al
    jz      .esc_literal
    mov     [esc_char], al
    mov     qword [d_is_esc], 1
    mov     qword [d_len], 1
    inc     qword [dpos]
    jmp     .wrap
.esc_literal:
    mov     qword [d_len], 1            ;unknown escape: emit the backslash
.wrap:
    mov     rax, [dpos]
    cmp     byte [rax], 0
    jne     .doemit
    mov     rax, [dstr]
    mov     [dpos], rax
.doemit:
    cmp     qword [d_len], 0
    je      .ret
    cmp     qword [d_is_esc], 1
    jne     .emit_normal
    mov     rsi, esc_char
    mov     rdx, 1
    jmp     out_buf
.emit_normal:
    mov     rsi, [d_start]
    mov     rdx, [d_len]
    call    out_buf
.ret:
    ret

; utf8_char: rdi = ptr -> rax = byte length, rdx = codepoint.
utf8_char:
    movzx   eax, byte [rdi]
    test    al, al
    jz      .zero
    cmp     al, 0x80
    jb      .one
    mov     cl, al
    and     cl, 0xE0
    cmp     cl, 0xC0
    je      .two
    mov     cl, al
    and     cl, 0xF0
    cmp     cl, 0xE0
    je      .three
    mov     cl, al
    and     cl, 0xF8
    cmp     cl, 0xF0
    je      .four
.one:
    mov     rdx, rax
    mov     rax, 1
    ret
.two:
    movzx   r8d, byte [rdi + 1]
    and     eax, 0x1F
    shl     eax, 6
    and     r8d, 0x3F
    or      eax, r8d
    mov     rdx, rax
    mov     rax, 2
    ret
.three:
    movzx   r8d, byte [rdi + 1]
    movzx   r9d, byte [rdi + 2]
    and     eax, 0x0F
    shl     eax, 12
    and     r8d, 0x3F
    shl     r8d, 6
    or      eax, r8d
    and     r9d, 0x3F
    or      eax, r9d
    mov     rdx, rax
    mov     rax, 3
    ret
.four:
    movzx   r8d, byte [rdi + 1]
    movzx   r9d, byte [rdi + 2]
    movzx   ecx, byte [rdi + 3]
    and     eax, 0x07
    shl     eax, 18
    and     r8d, 0x3F
    shl     r8d, 12
    or      eax, r8d
    and     r9d, 0x3F
    shl     r9d, 6
    or      eax, r9d
    and     ecx, 0x3F
    or      eax, ecx
    mov     rdx, rax
    mov     rax, 4
    ret
.zero:
    xor     rdx, rdx
    xor     rax, rax
    ret

; wcwidth: rdi = codepoint -> rax width (-1 control, 0, 1, 2).
wcwidth:
    test    rdi, rdi
    jz      .zero
    cmp     rdi, 32
    jb      .neg
    cmp     rdi, 0x7F
    jb      .width1
    cmp     rdi, 0xA0
    jb      .neg
    mov     rsi, zw_ranges
    call    range_check
    test    rax, rax
    jnz     .zero
    mov     rsi, wide_ranges
    call    range_check
    test    rax, rax
    jnz     .two
.width1:
    mov     rax, 1
    ret
.two:
    mov     rax, 2
    ret
.zero:
    xor     rax, rax
    ret
.neg:
    mov     rax, -1
    ret

; range_check: rdi = codepoint, rsi = lo/hi table (0 sentinel) -> rax 1/0.
range_check:
.l:
    mov     rax, [rsi]
    test    rax, rax
    jz      .no
    mov     rdx, [rsi + 8]
    cmp     rdi, rax
    jb      .next
    cmp     rdi, rdx
    jbe     .yes
.next:
    add     rsi, 16
    jmp     .l
.yes:
    mov     rax, 1
    ret
.no:
    xor     rax, rax
    ret

; unescape: dil = escape letter -> al = byte value, or 0 if unknown.
unescape:
    movzx   eax, dil
    cmp     al, 'n'
    je      .n
    cmp     al, 't'
    je      .t
    cmp     al, 'r'
    je      .r
    cmp     al, 0x5C
    je      .bs
    cmp     al, 'a'
    je      .a
    cmp     al, 'b'
    je      .b
    cmp     al, 'f'
    je      .f
    cmp     al, 'v'
    je      .v
    xor     al, al
    ret
.n:
    mov     al, 10
    ret
.t:
    mov     al, 9
    ret
.r:
    mov     al, 13
    ret
.bs:
    mov     al, 0x5C
    ret
.a:
    mov     al, 7
    ret
.b:
    mov     al, 8
    ret
.f:
    mov     al, 12
    ret
.v:
    mov     al, 11
    ret
