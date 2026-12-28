; src/ptx.asm -- ptx(1): a permuted index of the words of the input.
;
; Supported usage
;   ptx [-AfRrt] [-b FILE] [-F TEXT] [-g WIDTH] [-i FILE] [-M NAME] [-o FILE]
;       [-S EXPRESSION] [-W EXPRESSION] [-w WIDTH] [-O | -T] [FILE...]
;   ptx -G [OPTION...] [FILE [OUTPUT]]
;
; There is a line for each word, which is a run of letters, in the order of
; the words. The word begins in the second half of the 72 columns, after its
; context: the sentence that it is in, as far as there is room. What does not
; fit goes to the other end of the line, and a "/" shows where something is
; missing.
;
;   -A          in front of each line, the file and the number of the line
;   -b FILE     the characters in it are those that are not a part of words
;   -F TEXT     in place of the "/"
;   -f          sort small letters like capital ones
;   -G          like the ptx of System V: words end at white space, contexts
;               at the end of a line, and the output is like that of -O
;   -g WIDTH    of the gap in the middle: 3
;   -i FILE     words to leave out
;   -o FILE     only these words
;   -O, -T      output for roff or TeX, with the macro .xx or \xx, or that of -M
;   -R          references go to the right
;   -r          the first field of each line is a reference, and not text
;   -S, -W      expressions, like those of Emacs, for what ends a context, and
;               for words
;   -w WIDTH    of a line
;
; In the texts of -F, -M, -S and -W, there can be a \n and the like. Bytes
; that are not in ASCII are not letters, as in the C locale.

    %include "include/sysdefs.inc"

    %define PROG "ptx"

    %include "include/util.inc"
    %include "include/slurp.inc"
    %include "include/permute.inc"
    %include "include/longopts.inc"
    %include "include/msort.inc"
    %include "include/regex.inc"

    %define SYS_DUP2 33
    %define OUT_FLAGS 0x241             ;O_WRONLY | O_CREAT | O_TRUNC
    %define SENTENCES 0                 ;what ends a context
    %define LINES 1
    %define FILES 2
    %define EXPRESSION 3

; an occurrence of a word
    struc oc
    .word       resq 1                  ;address
    .len        resq 1
    .left       resq 1                  ;where its context begins and ends
    .right      resq 1
    .ref        resq 1                  ;where the reference is
    .line       resd 1                  ;or the number of the line
    .file       resd 1
.size_of:
    endstruc

    struc source
    .name       resq 1
    .start      resq 1                  ;offsets
    .end        resq 1
.size_of:
    endstruc

section .bss
    space       resb 256                ;1 for white space
    letter      resb 256                ;1 for what is a part of a word
    edited      resb 256                ;1 for what is not printed as it is
    files       resq 1
    file_count  resq 1
    occurs      resq 1
    occur_count resq 1
    occur_cap   resq 1
    longest     resq 1                  ;length of the longest word
    left        resq 1                  ;of the current one
    right       resq 1
    field_start resq 1
    after_s     resq 1                  ;the parts of a line: word and what
    after_e     resq 1                  ;follows it,
    before_s    resq 1                  ;what is before it,
    before_e    resq 1
    tail_s      resq 1                  ;what follows but did not fit there,
    tail_e      resq 1
    head_s      resq 1                  ;and what is before but did not fit
    head_e      resq 1
    after_t     resq 1                  ;length of the mark there, or 0
    before_t    resq 1
    tail_t      resq 1
    head_t      resq 1
    ref_width   resq 1
    ref_len     resq 1                  ;of the current one
    current     resq 1                  ;occurrence
    gap         resq 1
    line_w      resq 1
    half        resq 1                  ;half a line
    before_max  resq 1
    after_max   resq 1
    mark        resq 1                  ;"/"
    mark_len    resq 1
    macro_name  resq 1
    context_exp resq 1                  ;texts of -S and -W
    word_exp    resq 1
    context_re  resq 1                  ;programs
    word_re     resq 1
    break_file  resq 1
    ignore_file resq 1
    only_file   resq 1
    output      resq 1
    source_ptr  resq 1                  ;for find_words: the current file,
    line_start  resq 1                  ;line,
    line_scan   resq 1                  ;up to where it was looked for,
    line_no     resq 1
    text_end    resq 1
    contexts    resb 1                  ;how they end
    style       resb 1                  ;0, or 'O' or 'T'
    opt_auto    resb 1
    opt_fold    resb 1
    opt_old     resb 1                  ;-G
    opt_right   resb 1
    opt_refs    resb 1                  ;-r
    status      resb 1

section .rodata
    optstring   db "AfGRrTOtb:F:g:i:M:o:S:W:w:", 1, ":", 0
    long_names  db "auto-reference", 0, "A", "traditional", 0, "G"
    db "flag-truncation", 0, "F", "macro-name", 0, "M"
    db "format", 0, 1, "right-side-refs", 0, "R"
    db "sentence-regexp", 0, "S", "word-regexp", 0, "W"
    db "break-file", 0, "b", "ignore-case", 0, "f"
    db "gap-size", 0, "g", "ignore-file", 0, "i", "only-file", 0
    db "o", "references", 0, "r", "typeset-mode", 0, "t"
    db "width", 0, "w", 0
    dash        db "-", 0
    slash       db "/", 0
    default_macro db "xx", 0
    word_roff   db "roff", 0
    word_tex    db "tex", 0
    escapes     db "abfnrtv"
    escaped     db 7, 8, 12, 10, 13, 9, 11
    tex_special db "$%&#_{}\", 0
    tex_back    db "\backslash{}", 0
    roff_next   db '" "', 0
    re_error    db ": ", 0
    re_for      db " (in the expression '", 0
    re_close    db "')", 10, 0

section .text
global _start

; skip_white REG, END: past white space
    %macro skip_white 2
%%more:
    cmp     %1, %2
    jae     %%done
    movzx   eax, byte [%1]
    cmp     byte [space + rax], 0
    je      %%done
    inc     %1
    jmp     %%more
%%done:
    %endmacro

; back_white REG, START: the same backwards
    %macro back_white 2
%%more:
    cmp     %1, %2
    jbe     %%done
    movzx   eax, byte [%1 - 1]
    cmp     byte [space + rax], 0
    je      %%done
    dec     %1
    jmp     %%more
%%done:
    %endmacro

_start:
    args_init
    mov     qword [gap], 3
    mov     qword [line_w], 72
    mov     qword [mark], slash
    mov     qword [macro_name], default_macro
    mov     rdi, optstring
    mov     rsi, long_names
    xor     edx, edx
    mov     ecx, 1
    call    long_args
.options:
    mov     rdi, optstring
    call    getopt_any
    mov     rdi, [opt_arg]
    test    al, al
    jz      .parsed
    cmp     al, '?'
    je      show_usage
    mov     rcx, opt_auto
    cmp     al, 'A'
    je      .flag
    mov     rcx, opt_fold
    cmp     al, 'f'
    je      .flag
    mov     rcx, opt_old
    cmp     al, 'G'
    je      .flag
    mov     rcx, opt_right
    cmp     al, 'R'
    je      .flag
    mov     rcx, opt_refs
    cmp     al, 'r'
    je      .flag
    cmp     al, 'O'
    je      .style
    cmp     al, 'T'
    je      .style
    cmp     al, 't'                     ;for typesetters that nobody has
    je      .options
    mov     rcx, break_file
    cmp     al, 'b'
    je      .string
    mov     rcx, ignore_file
    cmp     al, 'i'
    je      .string
    mov     rcx, only_file
    cmp     al, 'o'
    je      .string
    mov     rcx, mark
    cmp     al, 'F'
    je      .text
    mov     rcx, macro_name
    cmp     al, 'M'
    je      .text
    mov     rcx, context_exp
    cmp     al, 'S'
    je      .text
    mov     rcx, word_exp
    cmp     al, 'W'
    je      .text
    cmp     al, 1
    je      .format
    mov     rbx, line_w
    cmp     al, 'w'
    je      .width
    mov     rbx, gap
.width:
    call    parse_uint
    jc      .bad_width
    lea     rcx, [rax - 1]
    cmp     rcx, 1 << 30
    jae     .bad_width
    mov     [rbx], rax
    jmp     .options
.flag:
    mov     byte [rcx], 1
    jmp     .options
.style:
    mov     [style], al
    jmp     .options
.string:
    mov     [rcx], rdi
    jmp     .options
.text:
    mov     [rcx], rdi
    call    unescape
    jmp     .options
.format:
    mov     rsi, word_roff
    mov     bl, 'O'
    call    .begins
    je      .named
    mov     rsi, word_tex
    mov     bl, 'T'
    call    .begins
    je      .named
    die     1, "the format is not 'roff' or 'tex'"
.named:
    mov     [style], bl
    jmp     .options
.bad_width:
    die     1, "invalid width"
.begins:                                ;ZF when rdi is the beginning of rsi
    xor     ecx, ecx
    cmp     byte [rdi], 0
    je      .not
.letter:
    mov     al, [rdi + rcx]
    test    al, al
    jz      .out
    cmp     al, [rsi + rcx]
    jne     .out
    inc     rcx
    jmp     .letter
.not:
    or      al, 1
.out:
    ret

.parsed:
    call    read_files
    call    settle
    call    find_words
    cmp     byte [opt_auto], 0
    je      .widths
    call    measure_refs
.widths:
    call    set_widths

    mov     rbx, [occur_count]
    lea     rdi, [rbx*8 + 8]
    call    xalloc
    mov     r12, rax
    mov     rdx, [occurs]
    xor     ecx, ecx
.index:
    cmp     rcx, rbx
    jae     .sort
    mov     [r12 + rcx*8], rdx
    add     rdx, oc.size_of
    inc     rcx
    jmp     .index
.sort:
    mov     rdi, r12
    mov     rsi, rbx
    mov     rdx, compare
    call    msort
    mov     r12, rax
    call    open_output
    mov     r14, print
    cmp     byte [style], 0
    je      .styled
    mov     r14, print_roff
    cmp     byte [style], 'O'
    je      .styled
    mov     r14, print_tex
.styled:
    xor     ebp, ebp
.line:
    cmp     rbp, rbx
    jae     .done
    mov     rdi, [r12 + rbp*8]
    mov     [current], rdi
    call    arrange
    call    r14
    inc     rbp
    jmp     .line
.done:
    movzx   edi, byte [status]
    jmp     finish_rdi

show_usage:
    usage   1, "ptx [-AfGRrtOT] [-b FILE] [-F TEXT] [-g WIDTH] [-i FILE] [-M NAME] [-o FILE] [-S EXPRESSION] [-W EXPRESSION] [-w WIDTH] [FILE...]"

; unescape: change \n, \x41, \0101 and the like in the string rdi. Others
; stay as they are.
unescape:
    push    rbx
    mov     rsi, rdi
.next:
    lodsb
    cmp     al, '\'
    je      .escape
.put:
    stosb
    test    al, al
    jnz     .next
    pop     rbx
    ret
.escape:
    mov     bl, [rsi]
    test    bl, bl
    jz      .put
    inc     rsi
    xor     ecx, ecx
.known:
    cmp     bl, [escapes + rcx]
    je      .found
    inc     ecx
    cmp     ecx, escaped - escapes
    jb      .known
    xor     edx, edx
    mov     ecx, 3                      ;digits at most
    cmp     bl, '0'
    je      .octal
    cmp     bl, 'x'
    je      .hex
    stosb                               ;the backslash stays
    mov     al, bl
    jmp     .put
.found:
    mov     al, [escaped + rcx]
    jmp     .put
.octal:
    movzx   eax, byte [rsi]
    sub     eax, '0'
    cmp     eax, 7
    ja      .code
    lea     edx, [rax + rdx*8]
    inc     rsi
    dec     ecx
    jnz     .octal
.code:
    mov     al, dl
    stosb
    jmp     .next
.hex:
    movzx   eax, byte [rsi]
    sub     eax, '0'
    cmp     eax, 9
    jbe     .hex_digit
    or      eax, 32
    sub     eax, 'a' - '0'
    cmp     eax, 5
    ja      .code
    add     eax, 10
.hex_digit:
    shl     edx, 4
    add     edx, eax
    inc     rsi
    dec     ecx
    jnz     .hex
    jmp     .code

; read_files: all operands go to the buffer of slurp, with a table of them
read_files:
    push    rbx
    push    r12
    push    r13
    mov     rdi, [opt_argc]
    inc     rdi
    imul    rdi, rdi, source.size_of
    call    xalloc
    mov     [files], rax
    mov     r13, rax
    call    next_arg
    test    rax, rax
    jnz     .file
    mov     rax, dash
.file:
    mov     rbx, rax
    mov     rdi, rax
    call    open_in
    jc      .failed
    mov     r12, rax
    mov     rax, [slurp_len]
    mov     [r13 + source.start], rax
    mov     rdi, r12
    call    slurp_append
    mov     rdx, [slurp_len]
    mov     [r13 + source.end], rdx
    mov     byte [rax + rdx], 0         ;between two files
    inc     qword [slurp_len]
    mov     [r13 + source.name], rbx
    cmp     word [rbx], '-'
    jne     .named
    inc     qword [r13 + source.name]   ;no name
.named:
    add     r13, source.size_of
    inc     qword [file_count]
    mov     rdi, r12
    call    close_in
    mov     rax, [slurp_err]
    test    rax, rax
    jz      .next
    mov     rdi, rbx
    call    warn_errno
.failed:
    mov     byte [status], 1
.next:
    call    next_arg
    cmp     byte [opt_old], 0
    je      .more
    test    rax, rax
    jz      .out
    cmp     qword [output], 0
    jne     .extra
    mov     [output], rax
    jmp     .next
.extra:
    die     1, "too many operands for -G"
.more:
    test    rax, rax
    jnz     .file
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret

; open_output: the second operand with -G
open_output:
    mov     rdi, [output]
    test    rdi, rdi
    jz      .out
    mov     eax, SYS_OPEN
    mov     esi, OUT_FLAGS
    mov     edx, 0o666
    syscall
    test    rax, rax
    js      .failed
    mov     rdi, rax
    mov     esi, STDOUT_FILENO
    mov     eax, SYS_DUP2
    syscall
.out:
    ret
.failed:
    mov     rdi, [output]
    call    warn_errno
    finish  1

; settle: tables and expressions
settle:
    push    rbx
    mov     dword [space + 9], 0x01010101
    mov     byte [space + 13], 1
    mov     byte [space + ' '], 1

    mov     rax, [break_file]
    test    rax, rax
    jnz     .breaks
    cmp     byte [opt_old], 0
    jne     .old
    mov     ecx, 25
.letters:
    mov     byte [letter + 'a' + rcx], 1
    mov     byte [letter + 'A' + rcx], 1
    dec     ecx
    jns     .letters
    jmp     .words
.old:
    call    .all
    jmp     .white
.breaks:
    call    .all
    mov     rdi, rax
    call    read_other
.break:
    test    rdx, rdx
    jz      .broken
    movzx   ecx, byte [rax]
    mov     byte [letter + rcx], 0
    inc     rax
    dec     rdx
    jmp     .break
.broken:
    cmp     byte [opt_old], 0
    je      .words
.white:
    mov     byte [letter + ' '], 0
    mov     word [letter + 9], 0
.words:

    mov     rdi, ignore_file
    call    word_list
    mov     rdi, only_file
    call    word_list

    mov     rsi, [word_exp]
    call    .compile
    mov     [word_re], rax
    mov     rsi, [context_exp]
    test    rsi, rsi
    jz      .usual
    mov     byte [contexts], FILES
    call    .compile
    mov     [context_re], rax
    test    rax, rax
    jz      .marks
    mov     byte [contexts], EXPRESSION
    jmp     .marks
.usual:
    mov     al, [opt_old]
    or      al, [opt_refs]
    mov     [contexts], al              ;SENTENCES or LINES
.marks:

    cmp     byte [style], 0
    jne     .style
    cmp     byte [opt_old], 0
    je      .plain
    mov     byte [style], 'O'
.style:
    cmp     byte [style], 'T'
    je      .tex
    mov     byte [edited + '"'], 1
    jmp     .plain
.tex:
    mov     rsi, tex_special
    xor     eax, eax
.special:
    lodsb
    mov     byte [edited + rax], 1
    test    al, al
    jnz     .special
    mov     byte [edited], 0
.plain:
    pop     rbx
    ret

.all:
    mov     ecx, 255
.each:
    mov     byte [letter + rcx], 1
    dec     ecx
    jns     .each
    ret

.compile:                               ;rsi = expression or 0 -> rax
    xor     eax, eax
    test    rsi, rsi
    jz      .none
    cmp     byte [rsi], 0
    je      .none
    mov     rbx, rsi
    call    length
    mov     edi, RX_EMACS | RX_LINES
    cmp     byte [opt_fold], 0
    je      .exact
    or      edi, RX_ICASE
.exact:
    call    rx_compile
    jc      .bad
.none:
    ret
.bad:
    push    rsi
    mov     rsi, util_prog
    call    err_str
    mov     rsi, re_error
    call    err_str
    pop     rsi
.bad_text:
    call    err_str
    mov     rsi, re_for
    call    err_str
    mov     rsi, rbx
    call    err_str
    mov     rsi, re_close
    call    err_str
    finish  1

; length: rsi = string -> rdx
length:
    xor     edx, edx
    cmp     byte [rsi], 0
    je      .out
.next:
    inc     rdx
    cmp     byte [rsi + rdx], 0
    jne     .next
.out:
    ret

; read_other: rdi = name of a file -> rax, rdx = its text, or exit
read_other:
    push    rbx
    push    r12
    push    r13
    push    r14
    mov     r12, [slurp_ptr]            ;the input stays where it is
    mov     r13, [slurp_len]
    mov     r14, [slurp_cap]
    mov     qword [slurp_ptr], 0
    mov     rbx, rdi
    call    open_in
    jc      .failed
    mov     rdi, rax
    call    slurp
    mov     rcx, [slurp_err]
    test    rcx, rcx
    jnz     .error
    mov     [slurp_ptr], r12
    mov     [slurp_len], r13
    mov     [slurp_cap], r14
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret
.error:
    mov     rdi, rbx
    mov     rax, rcx
    call    warn_errno
.failed:
    finish  1

; word_list: change the name of a file at rdi, if there is one, to a table of
; its lines: their number, then the address and length of each, sorted
word_list:
    push    rbx
    push    r12
    push    r13
    push    r14
    mov     rbx, rdi
    mov     rdi, [rdi]
    test    rdi, rdi
    jz      .out
    call    read_other
    mov     r12, rax
    lea     r13, [rax + rdx]
    mov     rdi, rdx
    shl     rdi, 3                      ;16 for each two characters
    add     rdi, 64
    call    xalloc
    mov     r14, rax
.line:
    cmp     r12, r13
    jae     .read
    mov     rsi, r12
.char:
    cmp     r12, r13
    jae     .end
    cmp     byte [r12], 10
    je      .end
    inc     r12
    jmp     .char
.end:
    mov     rdx, r12
    sub     rdx, rsi
    inc     r12
    test    rdx, rdx
    jz      .line
    mov     rax, [r14]
    inc     qword [r14]
    shl     rax, 4
    mov     [r14 + 8 + rax], rsi
    mov     [r14 + 16 + rax], rdx
    jmp     .line
.read:
    mov     r12, [r14]                  ;sort pointers to them
    xor     eax, eax                    ;an empty list is like none
    test    r12, r12
    jz      .set
    lea     rdi, [r12*8 + 8]
    call    xalloc
    lea     rdx, [r14 + 8]
    xor     ecx, ecx
.pointer:
    cmp     rcx, r12
    jae     .sort
    mov     [rax + rcx*8], rdx
    add     rdx, 16
    inc     rcx
    jmp     .pointer
.sort:
    mov     rdi, rax
    mov     rsi, r12
    mov     rdx, compare
    call    msort
    mov     r13, rax
    lea     rdi, [r12*8 + 8]
    push    rdi
    call    xalloc
    pop     rcx
    mov     [rax], r12
    lea     rdi, [rax + 8]
    mov     rsi, r13
    sub     rcx, 8
    rep     movsb
.set:
    mov     [rbx], rax
.out:
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; compare: the words of occurrences, or of a list, at rdi and rsi
compare:
    mov     rcx, [rdi + oc.len]
    mov     rdx, [rsi + oc.len]
    mov     r8, rcx
    mov     r9, rdx
    cmp     rcx, rdx
    jbe     .shorter
    mov     rcx, rdx
.shorter:
    mov     rdi, [rdi + oc.word]
    mov     rsi, [rsi + oc.word]
.byte:
    mov     al, [rdi]
    mov     r10b, [rsi]
    cmp     byte [opt_fold], 0
    je      .exact
    lea     r11d, [rax - 'a']
    cmp     r11b, 26
    jae     .capital
    sub     al, 32
.capital:
    lea     r11d, [r10 - 'a']
    cmp     r11b, 26
    jae     .exact
    sub     r10b, 32
.exact:
    cmp     al, r10b
    jne     .out
    inc     rdi
    inc     rsi
    dec     rcx
    jnz     .byte
    cmp     r8, r9
.out:
    ret

; in_list: r8, r9 = word; rdi = list -> ZF when it is there
in_list:
    push    rbx
    push    r12
    push    r13
    sub     rsp, 16
    mov     [rsp], r8
    mov     [rsp + 8], r9
    mov     rbx, rdi
    xor     r12d, r12d                  ;it is from r12 to before r13
    mov     r13, [rdi]
.half:
    cmp     r12, r13
    jae     .missing
    lea     rcx, [r12 + r13]
    shr     rcx, 1
    push    rcx
    lea     rdi, [rsp + 8]
    mov     rsi, [rbx + 8 + rcx*8]
    call    compare
    pop     rcx
    je      .out
    jb      .before
    lea     r12, [rcx + 1]
    jmp     .half
.before:
    mov     r13, rcx
    jmp     .half
.missing:
    or      eax, 1
.out:
    lea     rsp, [rsp + 16]
    pop     r13
    pop     r12
    pop     rbx
    ret

; find_words: the table of occurrences, and the length of the longest word
find_words:
    push    rbx
    push    r12
    push    r13
    push    r14
    mov     rax, [files]
    mov     [source_ptr], rax
    mov     rbx, [file_count]
.file:
    dec     rbx
    js      .out
    mov     rax, [source_ptr]
    mov     r12, [rax + source.start]
    mov     r13, [rax + source.end]
    add     r12, [slurp_ptr]
    add     r13, [slurp_ptr]
    mov     [text_end], r13
    mov     [line_start], r12
    mov     [line_scan], r12
    mov     qword [line_no], 1
    cmp     byte [opt_refs], 0
    je      .context
    mov     rdi, r12                    ;the first reference
    call    skip_field
    mov     [line_scan], rdi
    skip_white rdi, r13
    mov     [line_scan], rdi
.context:                               ;from r12 to r13, the next is at r14
    cmp     r12, [text_end]
    jae     .next_file
    mov     rdi, r12
    call    context_end
    mov     r14, rdi
    mov     r13, rdi
    back_white r13, r12
    call    context_words
    mov     r12, r14
    jmp     .context
.next_file:
    add     qword [source_ptr], source.size_of
    jmp     .file
.out:
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; skip_field: rdi = after what is not white space
skip_field:
    cmp     rdi, [text_end]
    jae     .out
    movzx   eax, byte [rdi]
    cmp     byte [space + rax], 0
    jne     .out
    inc     rdi
    jmp     skip_field
.out:
    ret

; count_lines: go on with [line_scan] to rax, and skip the reference of each
; line with -r
count_lines:
    mov     rcx, [line_scan]
.next:
    cmp     rcx, rax
    jae     .out
    mov     dl, [rcx]
    inc     rcx
    cmp     dl, 10
    jne     .next
    inc     qword [line_no]
    mov     [line_start], rcx
    cmp     byte [opt_refs], 0
    je      .next
    push    rax
    mov     rdi, rcx
    call    skip_field
    mov     rcx, rdi
    pop     rax
    jmp     .next
.out:
    mov     [line_scan], rcx
    ret

; context_words: the words from r12 to r13
context_words:
    push    rbx
    push    rbp
    push    r14
    push    r15
    mov     rbx, r12                    ;where to look
    mov     r15, r12                    ;where the context begins
.next:
    cmp     rbx, r13
    jae     .out
    mov     rdi, [word_re]
    test    rdi, rdi
    jnz     .search
    movzx   ecx, byte [rbx]
    cmp     byte [letter + rcx], 0
    jne     .begin
    inc     rbx
    jmp     .next
.begin:
    mov     rbp, rbx
.letter:
    inc     rbp
    cmp     rbp, r13
    jae     .word
    movzx   ecx, byte [rbp]
    cmp     byte [letter + rcx], 0
    jne     .letter
    jmp     .word
.search:
    mov     rsi, rbx
    mov     rdx, r13
    sub     rdx, rbx
    xor     ecx, ecx
    call    rx_search
    jc      .out
    mov     rbp, rbx
    add     rbx, [rx_caps]
    add     rbp, [rx_caps + 8]
    cmp     rbp, rbx
    jne     .word
    inc     rbx                         ;nothing there
    jmp     .next

.word:                                  ;from rbx to rbp
    mov     rcx, rbp
    sub     rcx, rbx
    cmp     rcx, [longest]
    jbe     .length
    mov     [longest], rcx
.length:
    mov     rax, rbx
    call    count_lines
    cmp     byte [opt_refs], 0
    je      .wanted
    cmp     [line_scan], rbx            ;inside of a reference
    ja      .skip
.wanted:
    mov     r8, rbx
    mov     r9, rbp
    sub     r9, rbx
    mov     rdi, [ignore_file]
    test    rdi, rdi
    jz      .any
    push    r8
    push    r9
    call    in_list
    pop     r9
    pop     r8
    je      .skip
.any:
    mov     rdi, [only_file]
    test    rdi, rdi
    jz      .take
    call    in_list
    jne     .skip
.take:
    cmp     byte [opt_refs], 0
    je      .bounds
    cmp     [line_start], r15           ;leave the reference out
    jne     .reference
    mov     rdi, r15
    call    skip_field
    cmp     rdi, r13
    cmova   rdi, r13
    skip_white rdi, r13
    mov     r15, rdi
.reference:
    mov     rdi, [line_start]
    call    skip_field
    sub     rdi, [line_start]
    cmp     rdi, [ref_width]
    jbe     .bounds
    mov     [ref_width], rdi
.bounds:
    call    new_occurrence
    mov     [rax + oc.word], rbx
    mov     rcx, rbp
    sub     rcx, rbx
    mov     [rax + oc.len], rcx
    mov     [rax + oc.left], r15
    mov     [rax + oc.right], r13
    mov     rcx, [line_start]
    mov     [rax + oc.ref], rcx
    mov     rcx, [line_no]
    mov     [rax + oc.line], ecx
    mov     rcx, [source_ptr]
    sub     rcx, [files]
    mov     [rax + oc.file], ecx        ;an offset
.skip:
    mov     rbx, rbp
    jmp     .next
.out:
    pop     r15
    pop     r14
    pop     rbp
    pop     rbx
    ret

; new_occurrence: rax = room for one more
new_occurrence:
    mov     rcx, [occur_count]
    imul    rax, rcx, oc.size_of
    lea     rdx, [rax + oc.size_of]
    cmp     rdx, [occur_cap]
    ja      .grow
    inc     qword [occur_count]
    add     rax, [occurs]
    ret
.grow:
    mov     rdi, [occurs]
    test    rdi, rdi
    jnz     .remap
    mov     edi, 1 << 20
    mov     [occur_cap], rdi
    call    xalloc
    jmp     .set
.remap:
    mov     rsi, [occur_cap]
    lea     rdx, [rsi*2]
    mov     r10d, SLURP_MAYMOVE
    mov     eax, SYS_MREMAP
    syscall
    cmp     rax, -4095
    jae     .no_memory
    shl     qword [occur_cap], 1
.set:
    mov     [occurs], rax
    jmp     new_occurrence
.no_memory:
    die     1, "out of memory"

; context_end: rdi = after the context that begins at rdi and what ends it. A
; sentence ends with one of ".?!", any of "]\"')}", and the end of the line, a
; tab or two spaces, and the white space after that.
context_end:
    mov     rdx, [text_end]
    cmp     byte [contexts], LINES
    je      .line
    cmp     byte [contexts], FILES
    je      .file
    cmp     byte [contexts], EXPRESSION
    je      .expression
.sentence:
    cmp     rdi, rdx
    jae     .file
    mov     al, [rdi]
    inc     rdi
    cmp     al, '.'
    je      .stop
    cmp     al, '?'
    je      .stop
    cmp     al, '!'
    jne     .sentence
.stop:
    mov     rsi, rdi
.closing:
    cmp     rsi, rdx
    jae     .file
    mov     al, [rsi]
    inc     rsi
    cmp     al, ']'
    je      .closing
    cmp     al, '"'
    je      .closing
    cmp     al, "'"
    je      .closing
    cmp     al, ')'
    je      .closing
    cmp     al, '}'
    je      .closing
    dec     rsi
    cmp     al, 10
    je      .white
    cmp     al, 9
    je      .white
    cmp     word [rsi], 0x2020
    jne     .sentence
.white:
    cmp     rsi, rdx
    jae     .file
    mov     al, [rsi]
    inc     rsi
    cmp     al, ' '
    je      .white
    cmp     al, 9
    je      .white
    cmp     al, 10
    je      .white
    lea     rdi, [rsi - 1]
    ret
.line:
    cmp     rdi, rdx
    jae     .file
    mov     al, [rdi]
    inc     rdi
    cmp     al, 10
    jne     .line
    ret
.file:
    mov     rdi, rdx
    ret
.expression:
    push    rdi
    mov     rsi, rdi
    sub     rdx, rdi
    xor     ecx, ecx
    mov     rdi, [context_re]
    call    rx_search
    pop     rdi
    mov     rdx, [text_end]
    jc      .file
    add     rdi, [rx_caps + 8]
    mov     rax, [rx_caps]
    cmp     rax, [rx_caps + 8]
    jne     .found
    die     1, "the expression of -S matches where there is nothing"
.found:
    ret

; measure_refs: the width of the references with -A
measure_refs:
    mov     qword [ref_width], 0
    mov     r8, [files]                 ;wide enough for each line of a file
    mov     r9, [file_count]
.file:
    dec     r9
    js      .out
    mov     rsi, [r8 + source.name]
    call    length
    push    rdx
    mov     rax, 1
    mov     rsi, [r8 + source.start]
    mov     rdx, [r8 + source.end]
    add     rsi, [slurp_ptr]
    add     rdx, [slurp_ptr]
.line:
    cmp     rsi, rdx
    jae     .lines
    cmp     byte [rsi], 10
    lea     rsi, [rsi + 1]
    jne     .line
    inc     rax
    jmp     .line
.lines:
    push    r8
    push    r9
    call    fmt_uint
    pop     r9
    pop     r8
    pop     rax
    lea     rax, [rax + rdx + 1]
    add     r8, source.size_of
    cmp     rax, [ref_width]
    jbe     .file
    mov     [ref_width], rax
    jmp     .file
.out:
    ret

; set_widths: of the halves of a line
set_widths:
    mov     rax, [line_w]
    mov     cl, [opt_auto]
    or      cl, [opt_refs]
    jz      .half
    cmp     byte [opt_right], 0
    jne     .half
    sub     rax, [ref_width]
    sub     rax, [gap]
    jns     .half
    xor     eax, eax
.half:
    shr     rax, 1
    mov     [half], rax
    mov     rsi, [mark]
    call    length
    mov     [mark_len], rdx
    add     rdx, rdx
    mov     rcx, rax
    sub     rcx, [gap]
    cmp     byte [opt_old], 0
    jne     .old
    sub     rax, rdx
    sub     rcx, rdx
    jns     .set
    xor     ecx, ecx
    jmp     .set
.old:
    sub     rax, rdx
    dec     rax
.set:
    mov     [after_max], rax
    mov     [before_max], rcx
    ret

; skip_some: rdi = after the word, or the one byte, at rdi; at most rsi
skip_some:
    cmp     qword [word_re], 0
    jne     .match
    movzx   eax, byte [rdi]
    inc     rdi
    cmp     byte [letter + rax], 0
    je      .out
.word:
    cmp     rdi, rsi
    jae     .out
    movzx   eax, byte [rdi]
    cmp     byte [letter + rax], 0
    je      .out
    inc     rdi
    jmp     .word
.out:
    ret
.match:
    push    rdi
    push    rsi
    mov     rdx, rsi
    sub     rdx, rdi
    mov     rsi, rdi
    xor     ecx, ecx
    mov     rdi, [word_re]
    call    rx_match
    pop     rsi
    pop     rdi
    jc      .one
    mov     rax, [rx_caps + 8]
    test    rax, rax
    jz      .one
    add     rdi, rax
    ret
.one:
    inc     rdi
    ret

; arrange: work out the parts of the line for the occurrence rdi
arrange:
    push    rbx
    push    r12
    push    r13
    xor     eax, eax
    mov     [tail_s], rax
    mov     [tail_e], rax
    mov     [tail_t], rax
    mov     [head_s], rax
    mov     [head_e], rax
    mov     [head_t], rax
    mov     rax, [rdi + oc.left]
    mov     [left], rax
    mov     rax, [rdi + oc.right]
    mov     [right], rax

; as many words as fit in the second half
    mov     rbx, [rdi + oc.word]
    mov     [after_s], rbx
    mov     r12, [after_max]
    add     r12, rbx
    add     rbx, [rdi + oc.len]
    mov     rdi, rbx                    ;rbx = what fits so far
    mov     rsi, [right]
.after:
    cmp     rdi, r12
    ja      .afterwards
    mov     rbx, rdi
    cmp     rdi, rsi
    jae     .afterwards
    call    skip_some
    jmp     .after
.afterwards:
    cmp     rbx, rsi
    sbb     rax, rax
    and     rax, [mark_len]
    mov     [after_t], rax
    back_white rbx, [after_s]
    mov     [after_e], rbx

; no need to look at more of what is before
    mov     rbx, [left]
    mov     rsi, [after_s]
    mov     rax, rsi
    sub     rax, rbx
    mov     rcx, [longest]
    add     rcx, [half]
    cmp     rax, rcx
    jle     .field
    mov     rdi, rsi
    sub     rdi, rcx
    call    skip_some
    mov     rbx, rdi
.field:
    mov     [field_start], rbx

    mov     r12, rsi
    back_white r12, rbx
    mov     [before_e], r12
    mov     rdi, rbx
    mov     rsi, r12
.before:
    mov     rax, [before_max]
    add     rax, rdi
    cmp     rax, r12
    jae     .found
    call    skip_some
    jmp     .before
.found:
    mov     rcx, rdi
    mov     rdx, [slurp_ptr]
    back_white rcx, rdx
    mov     rax, [left]
    cmp     rax, rcx
    sbb     rax, rax
    and     rax, [mark_len]
    mov     [before_t], rax
    mov     rdx, [after_s]
    skip_white rdi, rdx
    mov     [before_s], rdi

; what follows, before that
    mov     r13, [before_max]
    sub     r13, [gap]
    sub     r13, r12
    add     r13, rdi
    jle     .notail
    mov     rdi, [after_e]
    mov     rsi, [right]
    skip_white rdi, rsi
    mov     [tail_s], rdi
    mov     rbx, rdi
    add     r13, rdi
.tail:
    cmp     rdi, r13
    jae     .tailed
    mov     rbx, rdi
    cmp     rdi, rsi
    jae     .tailed
    call    skip_some
    jmp     .tail
.tailed:
    cmp     rbx, [tail_s]
    jbe     .tailend
    mov     qword [after_t], 0
    cmp     rbx, rsi
    sbb     rax, rax
    and     rax, [mark_len]
    mov     [tail_t], rax
.tailend:
    back_white rbx, [tail_s]
    mov     [tail_e], rbx
.notail:

; what comes before, after the rest
    mov     r13, [after_max]
    sub     r13, [gap]
    sub     r13, [after_e]
    add     r13, [after_s]
    jle     .out
    mov     rsi, [before_s]
    back_white rsi, [left]
    mov     [head_e], rsi
    mov     rdi, [field_start]
.head:
    lea     rax, [rdi + r13]
    cmp     rax, rsi
    jae     .headed
    call    skip_some
    jmp     .head
.headed:
    cmp     rsi, rdi
    jbe     .headstart
    mov     qword [before_t], 0
    mov     rax, [left]
    cmp     rax, rdi
    sbb     rax, rax
    and     rax, [mark_len]
    mov     [head_t], rax
.headstart:
    skip_white rdi, rsi
    mov     [head_s], rdi
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret

; print: the line that arrange has made
print:
    push    rbx
    mov     al, [opt_auto]
    or      al, [opt_refs]
    jz      .no_ref
    cmp     byte [opt_right], 0
    jne     .tail
    call    put_reference
    mov     rbx, [ref_width]
    sub     rbx, [ref_len]
    cmp     byte [opt_auto], 0
    je      .ref_gap
    mov     al, ':'
    call    out_byte
    dec     rbx
.ref_gap:
    add     rbx, [gap]
    call    put_spaces
    jmp     .tail
.no_ref:
    cmp     byte [opt_right], 0
    jne     .tail
    mov     rbx, [gap]                  ;after the references that there are not
    call    put_spaces
.tail:
    mov     rbx, [half]
    sub     rbx, [gap]
    sub     rbx, [before_e]
    add     rbx, [before_s]
    sub     rbx, [before_t]
    mov     rsi, [tail_s]
    mov     rdx, [tail_e]
    cmp     rsi, rdx
    jae     .indent
    sub     rbx, rdx
    add     rbx, rsi
    sub     rbx, [tail_t]
    call    put_field
    mov     rdi, [tail_t]
    call    put_mark
.indent:
    call    put_spaces
    call    put_before
    mov     rbx, [gap]
    call    put_spaces
    call    put_after
    mov     rbx, [half]
    sub     rbx, [after_e]
    add     rbx, [after_s]
    sub     rbx, [after_t]
    mov     rsi, [head_s]
    mov     rdx, [head_e]
    cmp     rsi, rdx
    jae     .right
    sub     rbx, rdx
    add     rbx, rsi
    sub     rbx, [head_t]
    call    put_spaces
    call    put_head
    xor     ebx, ebx
.right:
    cmp     byte [opt_right], 0
    je      .end
    mov     al, [opt_auto]
    or      al, [opt_refs]
    jz      .end
    call    put_spaces
    mov     rbx, [gap]
    call    put_spaces
    call    put_reference
.end:
    mov     al, 10
    call    out_byte
    pop     rbx
    ret

; the parts with their marks
put_before:
    mov     rdi, [before_t]
    call    put_mark
    mov     rsi, [before_s]
    mov     rdx, [before_e]
    jmp     put_field
put_after:
    mov     rsi, [after_s]
    mov     rdx, [after_e]
    call    put_field
    mov     rdi, [after_t]
    jmp     put_mark
put_head:
    mov     rdi, [head_t]
    call    put_mark
    mov     rsi, [head_s]
    mov     rdx, [head_e]
    jmp     put_field
put_tail:
    mov     rsi, [tail_s]
    mov     rdx, [tail_e]
    call    put_field
    mov     rdi, [tail_t]
    jmp     put_mark

; print_roff: .xx "tail" "before" "after" "head" "reference"
print_roff:
    mov     al, '.'
    call    out_byte
    mov     rsi, [macro_name]
    call    out_str
    mov     al, ' '
    call    out_byte
    mov     al, '"'
    call    out_byte
    call    put_tail
    call    .next
    call    put_before
    call    .next
    call    put_after
    call    .next
    call    put_head
    mov     al, [opt_auto]
    or      al, [opt_refs]
    jz      .end
    call    .next
    call    put_reference
.end:
    mov     al, '"'
    call    out_byte
    mov     al, 10
    jmp     out_byte
.next:
    mov     rsi, roff_next
    jmp     out_str

; print_tex: \xx {tail}{before}{word}{after}{head}{reference}, without marks
print_tex:
    push    rbx
    mov     al, '\'
    call    out_byte
    mov     rsi, [macro_name]
    call    out_str
    mov     al, ' '
    call    out_byte
    mov     al, '{'
    call    out_byte
    mov     rsi, [tail_s]
    mov     rdx, [tail_e]
    call    .field
    mov     rsi, [before_s]
    mov     rdx, [before_e]
    call    .field
    mov     rdi, [after_s]
    mov     rsi, [after_e]
    mov     rbx, rdi
    cmp     rdi, rsi
    jae     .word
    call    skip_some
    mov     rbx, rdi
.word:
    mov     rsi, [after_s]
    mov     rdx, rbx
    call    .field
    mov     rsi, rbx
    mov     rdx, [after_e]
    call    .field
    mov     rsi, [head_s]
    mov     rdx, [head_e]
    call    put_field
    mov     al, [opt_auto]
    or      al, [opt_refs]
    jz      .end
    call    .next
    call    put_reference
.end:
    mov     al, '}'
    call    out_byte
    mov     al, 10
    pop     rbx
    jmp     out_byte
.field:
    call    put_field
.next:
    mov     al, '}'
    call    out_byte
    mov     al, '{'
    jmp     out_byte

; put_reference: that of the current word, and its length in [ref_len]
put_reference:
    push    rbx
    push    r12
    mov     rbx, [current]
    cmp     byte [opt_auto], 0
    jne     .auto
    mov     rdi, [rbx + oc.ref]
    mov     rsi, rdi
    mov     ecx, [rbx + oc.file]
    add     rcx, [files]
    mov     rcx, [rcx + source.end]
    add     rcx, [slurp_ptr]
    mov     [text_end], rcx
    call    skip_field
    mov     rdx, rdi
    sub     rdi, rsi
    mov     [ref_len], rdi
    pop     r12
    pop     rbx
    jmp     put_field
.auto:
    mov     ecx, [rbx + oc.file]
    add     rcx, [files]
    mov     rsi, [rcx + source.name]
    call    length
    mov     r12, rdx
    add     rdx, rsi
    call    put_field
    mov     al, ':'
    call    out_byte
    mov     eax, [rbx + oc.line]
    call    fmt_uint
    lea     r12, [r12 + rdx + 1]
    mov     [ref_len], r12
    pop     r12
    pop     rbx
    jmp     out_buf

put_spaces:
    test    rbx, rbx
    jle     .out
    mov     al, ' '
    call    out_byte
    dec     rbx
    jmp     put_spaces
.out:
    ret

; put_mark: "/" unless rdi is 0
put_mark:
    test    rdi, rdi
    jz      .out
    mov     rsi, [mark]
    jmp     out_str
.out:
    ret

; put_field: from rsi to rdx, with a space for each white space, and what roff
; or TeX need for special characters
put_field:
    cmp     rsi, rdx
    jae     .out
    movzx   eax, byte [rsi]
    inc     rsi
    push    rsi
    push    rdx
    cmp     byte [space + rax], 0
    jne     .space
    cmp     byte [edited + rax], 0
    jne     .special
.put:
    call    out_byte
.next:
    pop     rdx
    pop     rsi
    jmp     put_field
.space:
    mov     al, ' '
    jmp     .put
.special:
    push    rax
    cmp     al, '"'
    je      .twice
    cmp     al, '\'
    je      .backslash
    cmp     al, '{'
    je      .math
    cmp     al, '}'
    je      .math
    mov     al, '\'
.twice:
    call    out_byte
    pop     rax
    jmp     .put
.math:
    mov     al, '$'
    call    out_byte
    mov     al, '\'
    call    out_byte
    pop     rax
    call    out_byte
    mov     al, '$'
    jmp     .put
.backslash:
    pop     rax
    mov     rsi, tex_back
    call    out_str
    jmp     .next
.out:
    ret
