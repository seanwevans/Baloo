; src/fmt.asm -- fmt(1): fill the lines of paragraphs evenly.
; Usage: fmt [-cstu] [-WIDTH | -w WIDTH] [-g GOAL] [-p PREFIX] [FILE...]
;   -c  the first two lines of a paragraph can be indented differently, and the
;       others are like the second one
;   -g  try to make lines that long; by default 93% of the width
;   -p  change only lines that begin with PREFIX, and keep it on every line
;   -s  split long lines, but do not join short ones
;   -t  like -c, but when the first two lines are indented alike, the first one
;       is a paragraph of its own
;   -u  one space between words, and two after a sentence
;   -w  lines are shorter than WIDTH, 75 by default, unless a word is not
;
; A paragraph ends where the indentation changes or at a blank line. Its lines
; are broken where the sum of the costs is least, by the rules of GNU fmt: a
; line costs more the more it differs from the goal and from the next line, and
; there are favorable places, like the end of a sentence, and bad ones, like
; after a single word of a new one. The best way to break the text from each
; word on is found from the end backwards.

    %include "include/sysdefs.inc"

    %define PROG "fmt"

    %include "include/util.inc"
    %include "include/permute.inc"
    %include "include/slurp.inc"
    %include "include/longopts.inc"

    %define DEFAULT_WIDTH 75
    %define MAX_WIDTH 2500
    %define DEFAULT_INDENT 3            ;of a paragraph with one line and -t

    %define MAP_FLAGS 0x4022            ;private, anonymous, not reserved
    %define SYS_MUNMAP 11

; a word
    %define W_TEXT 0
    %define W_LENGTH 8
    %define W_SPACE 12                  ;after it
    %define W_FLAGS 16
    %define W_LINE 20                   ;length of the line that begins with it
    %define W_COST 24                   ;of the best way to go on from here
    %define W_NEXT 32                   ;first word of the line after it
    %define W_SIZE 40

    %define F_PAREN 1                   ;begins with an opening one
    %define F_PERIOD 2                  ;ends like a sentence
    %define F_PUNCT 4                   ;ends with punctuation
    %define F_FINAL 8                   ;is the end of a sentence

    %define LINE_COST 70*70
    %define WIDOW_COST 200*200
    %define ORPHAN_COST 150*150
    %define SENTENCE_BONUS 50*50
    %define NOBREAK_COST 600*600
    %define PAREN_BONUS 40*40
    %define PUNCT_BONUS 40*40

section .bss
    width       resq 1
    goal        resq 1
    prefix      resq 1                  ;without the spaces around it
    prefix_len  resq 1
    prefix_all  resq 1                  ;with those after it
    prefix_lead resq 1                  ;those before it
    file        resq 1
    column      resq 1                  ;in the input
    out_column  resq 1
    line_indent resq 1                  ;where the prefix of the line begins
    para_indent resq 1                  ;the same for the paragraph
    first_indent resq 1
    other_indent resq 1
    words_size  resq 1
    opt_c       resb 1
    opt_s       resb 1
    opt_t       resb 1
    opt_u       resb 1
    tabs        resb 1                  ;there were some in the input
    status      resb 1

section .rodata
    optstring   db "cg:p:stuw:", 0
    long_names  db "crown-margin", 0, "c", "goal", 0, "g", "prefix", 0, "p"
    db "split-only", 0, "s", "tagged-paragraph", 0, "t"
    db "uniform-spacing", 0, "u", "width", 0, "w", 0
    dash        db "-", 0

section .text
global _start

_start:
    args_init
    mov     rax, [opt_argv]             ;-WIDTH has to be the first argument
    cmp     qword [opt_argc], 2
    jl      .options
    mov     rdi, [rax + 8]
    cmp     byte [rdi], '-'
    jne     .long
    movzx   ecx, byte [rdi + 1]
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .long
    inc     rdi
    call    parse_width
    mov     [width], rax
    mov     qword [opt_idx], 2
.long:
    mov     rdi, optstring
    mov     rsi, long_names
    xor     edx, edx
    mov     ecx, 1
    call    long_args
.options:
    mov     rdi, optstring
    call    getopt_any
    test    al, al
    jz      .parsed
    mov     rdi, [opt_arg]
    cmp     al, 'g'
    je      .goal
    cmp     al, 'p'
    je      .prefix
    cmp     al, 'w'
    je      .width
    mov     rcx, opt_c
    cmp     al, 'c'
    je      .flag
    mov     rcx, opt_s
    cmp     al, 's'
    je      .flag
    mov     rcx, opt_t
    cmp     al, 't'
    je      .flag
    mov     rcx, opt_u
    cmp     al, 'u'
    jne     .usage
.flag:
    mov     byte [rcx], 1
    jmp     .options
.width:
    call    parse_width
    mov     [width], rax
    jmp     .options
.goal:
    call    parse_width
    inc     rax                         ;0 is a goal, too
    mov     [goal], rax
    jmp     .options
.prefix:
    call    parse_prefix
    jmp     .options
.usage:
    usage   1, "fmt [-cstu] [-WIDTH | -w WIDTH] [-g GOAL] [-p PREFIX] [FILE...]"

.parsed:
    mov     rax, [width]
    mov     rcx, [goal]
    dec     rcx
    js      .no_goal
    test    rax, rax
    jnz     .compare
    lea     rax, [rcx + 10]
.compare:
    cmp     rcx, rax
    ja      bad_width
    jmp     .set
.no_goal:
    test    rax, rax
    jnz     .portion
    mov     eax, DEFAULT_WIDTH
.portion:
    imul    rcx, rax, 2*93 + 1
    push    rax
    mov     rax, rcx
    xor     edx, edx
    mov     ecx, 200
    div     rcx
    mov     rcx, rax
    pop     rax
.set:
    mov     [width], rax
    mov     [goal], rcx
    call    next_arg
    test    rax, rax
    jnz     .file
    mov     rax, dash
.file:
    mov     [file], rax
    mov     rdi, rax
    call    open_in
    jc      .failed
    mov     rbx, rax
    mov     rdi, rax
    call    slurp
    mov     rdi, rbx
    call    close_in
    call    format
    mov     rax, [slurp_err]
    test    rax, rax
    jz      .next
    mov     rdi, [file]
    call    warn_errno
.failed:
    mov     byte [status], 1
.next:
    call    next_arg
    test    rax, rax
    jnz     .file
    movzx   edi, byte [status]
    jmp     finish_rdi

parse_width:
    call    parse_uint
    jc      bad_width
    cmp     rax, MAX_WIDTH
    ja      bad_width
    ret
bad_width:
    die     1, "invalid width"

; parse_prefix: rdi = the text with -p
parse_prefix:
    xor     eax, eax
.lead:
    cmp     byte [rdi], ' '
    jne     .begins
    inc     rdi
    inc     rax
    jmp     .lead
.begins:
    mov     [prefix_lead], rax
    mov     [prefix], rdi
    xor     ecx, ecx                    ;length
    xor     edx, edx                    ;the same without spaces at the end
.byte:
    mov     al, [rdi + rcx]
    test    al, al
    jz      .out
    inc     rcx
    cmp     al, ' '
    je      .byte
    mov     rdx, rcx
    jmp     .byte
.out:
    mov     [prefix_all], rcx
    mov     [prefix_len], rdx
    ret

; ---------------------------------------------------------------------------
; format: the text that slurp has read. While it runs, r12 = next byte, r13 =
; end, ebp = the byte before r12 or -1 at the end, r14 = the words of the
; paragraph, and r15 = the end of those.
; ---------------------------------------------------------------------------
format:
    push    rbx
    push    rbp
    push    r12
    push    r13
    push    r14
    push    r15
    mov     r12, [slurp_ptr]
    mov     r13, r12
    add     r13, [slurp_len]
    mov     rax, [slurp_len]            ;room for as many words as there can be;
    shr     rax, 1                      ;the memory is only taken when used
    add     rax, 4
    imul    rsi, rax, W_SIZE
    mov     [words_size], rsi
    mov     eax, SYS_MMAP
    xor     edi, edi
    mov     edx, 3
    mov     r10d, MAP_FLAGS
    or      r8, -1
    xor     r9d, r9d
    syscall
    test    rax, rax
    js      .memory
    mov     r14, rax
    mov     byte [tabs], 0
    mov     qword [other_indent], 0
    call    next_byte
    call    get_prefix
.paragraph:
    call    get_paragraph
    jc      .done
    call    find_breaks
    call    put_paragraph
    jmp     .paragraph
.done:
    mov     eax, SYS_MUNMAP
    mov     rdi, r14
    mov     rsi, [words_size]
    syscall
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbp
    pop     rbx
    ret
.memory:
    xor     edi, edi
    call    warn_errno
    finish  1

next_byte:
    cmp     r12, r13
    jae     .end
    movzx   ebp, byte [r12]
    inc     r12
    ret
.end:
    or      ebp, -1
    ret

; get_space: skip spaces and tabs, and count [column]
get_space:
    cmp     ebp, ' '
    je      .space
    cmp     ebp, 9
    jne     .out
    mov     byte [tabs], 1
    or      qword [column], 7
.space:
    inc     qword [column]
    call    next_byte
    jmp     get_space
.out:
    ret

; get_prefix: go to the first byte after the indentation, or after the prefix
; and the spaces that follow it
get_prefix:
    mov     qword [column], 0
    call    get_space
    mov     rax, [column]
    cmp     qword [prefix_len], 0
    jne     .prefix
    cmp     rax, [prefix_lead]
    cmova   rax, [prefix_lead]
    mov     [line_indent], rax
    ret
.prefix:
    mov     [line_indent], rax
    push    rbx
    xor     ebx, ebx
.byte:
    mov     rax, [prefix]
    movzx   eax, byte [rax + rbx]
    cmp     ebp, eax
    jne     .out
    inc     qword [column]
    inc     rbx
    call    next_byte
    cmp     rbx, [prefix_len]
    jb      .byte
    call    get_space
.out:
    pop     rbx
    ret

; same_paragraph: ZF set when the line can belong to the paragraph
same_paragraph:
    mov     rax, [line_indent]
    cmp     rax, [para_indent]
    jne     .out
    add     rax, [prefix_all]
    cmp     [column], rax
    jl      .out
    cmp     ebp, 10
    je      .no
    cmp     ebp, -1
    je      .no
    cmp     eax, eax
    ret
.no:
    or      eax, 1                      ;ZF clear
.out:
    ret

; same_text: like that, and the indentation is [other_indent]
same_text:
    call    same_paragraph
    jne     .out
    mov     rax, [column]
    cmp     rax, [other_indent]
.out:
    ret

; get_paragraph: read the words of the next paragraph, and copy what is before
; it. CF set at the end.
get_paragraph:
.look:
    cmp     ebp, 10
    je      .copy
    cmp     ebp, -1
    je      .copy
    mov     rax, [line_indent]
    cmp     rax, [prefix_lead]
    jl      .copy
    add     rax, [prefix_all]
    cmp     [column], rax
    jge     .found
.copy:
    call    copy_line
    cmp     ebp, -1
    je      .end
    mov     al, 10
    call    out_byte
    call    next_byte
    call    get_prefix
    jmp     .look
.end:
    stc
    ret
.found:
    mov     rax, [line_indent]
    mov     [para_indent], rax
    mov     rax, [column]
    mov     [first_indent], rax
    mov     r15, r14
    call    get_line
    call    set_other_indent
    cmp     byte [opt_s], 0
    jne     .done
    cmp     byte [opt_c], 0
    jne     .crown
    cmp     byte [opt_t], 0
    jne     .tagged
.next:
    call    same_text
    jne     .done
    call    get_line
    jmp     .next
.tagged:
    mov     rax, [column]
    cmp     rax, [first_indent]
    je      .done
.crown:
    call    same_paragraph
    jne     .done
    call    get_line
    jmp     .next
.done:
    or      byte [r15 - W_SIZE + W_FLAGS], F_PERIOD | F_FINAL
    clc
    ret

; set_other_indent: the indentation of the lines after the first one, seen
; from the start of the second one
set_other_indent:
    mov     rcx, [first_indent]
    cmp     byte [opt_s], 0
    jne     .set
    call    same_paragraph
    sete    dl
    mov     rax, [column]
    cmp     byte [opt_c], 0
    je      .tagged
    test    dl, dl
    cmovnz  rcx, rax
    jmp     .set
.tagged:
    cmp     byte [opt_t], 0
    je      .set
    test    dl, dl
    jz      .alone
    cmp     rax, rcx
    mov     rdx, rcx
    mov     rcx, rax
    jne     .set
    mov     rcx, rdx
.alone:                                 ;only the first line: make up another
    cmp     [other_indent], rcx
    jne     .out
    mov     eax, DEFAULT_INDENT
    xor     edx, edx
    test    rcx, rcx
    mov     rcx, rdx
    cmovz   rcx, rax
.set:
    mov     [other_indent], rcx
.out:
    ret

; copy_line: a line that is not changed, without the newline
copy_line:
    push    rbx
    mov     qword [out_column], 0
    mov     rax, [column]
    cmp     rax, [line_indent]
    jg      .indent
    cmp     ebp, 10
    je      .rest
    cmp     ebp, -1
    je      .rest
.indent:
    mov     rdi, [line_indent]
    call    put_space
    xor     ebx, ebx
.prefix:
    mov     rax, [out_column]
    cmp     rax, [column]
    je      .after
    cmp     rbx, [prefix_len]
    jae     .after
    mov     rax, [prefix]
    mov     al, [rax + rbx]
    call    out_byte
    inc     rbx
    inc     qword [out_column]
    jmp     .prefix
.after:
    cmp     ebp, 10
    je      .rest
    cmp     ebp, -1
    je      .last
    mov     rdi, [column]
    sub     rdi, [out_column]
    call    put_space
    jmp     .rest
.last:
    mov     rax, [line_indent]
    add     rax, [prefix_len]
    cmp     [column], rax
    jl      .rest
    mov     al, 10
    call    out_byte
.rest:
    cmp     ebp, 10
    je      .out
    cmp     ebp, -1
    je      .out
    mov     eax, ebp
    call    out_byte
    call    next_byte
    jmp     .rest
.out:
    pop     rbx
    ret

; get_line: add the words of a line, and go to the next one
get_line:
    push    rbx
.word:
    lea     rbx, [r12 - 1]
    mov     [r15 + W_TEXT], rbx
.byte:
    call    next_byte
    cmp     ebp, -1
    je      .ended
    cmp     ebp, ' '
    je      .ended
    lea     eax, [rbp - 9]
    cmp     eax, 13 - 9
    ja      .byte
.ended:
    mov     rax, r12
    cmp     ebp, -1
    je      .length
    dec     rax
.length:
    sub     rax, rbx
    mov     [r15 + W_LENGTH], eax
    add     [column], rax
    call    look_at_word                ;-> ecx = flags
    mov     rbx, [column]
    push    rcx
    call    get_space
    pop     rcx
    mov     rax, [column]
    sub     rax, rbx                    ;space after it
    xor     edx, edx                    ;1 at the end of the line
    cmp     ebp, 10
    sete    dl
    cmp     ebp, -1
    jne     .sentence
    or      ecx, F_FINAL
    inc     edx
.sentence:
    test    ecx, F_PERIOD
    jz      .space
    test    edx, edx
    jnz     .final
    cmp     rax, 1
    jle     .space
.final:
    or      ecx, F_FINAL
.space:
    test    edx, edx
    jnz     .even
    cmp     byte [opt_u], 0
    je      .set
.even:
    mov     eax, 1
    test    ecx, F_FINAL
    jz      .set
    inc     eax
.set:
    mov     [r15 + W_SPACE], eax
    mov     [r15 + W_FLAGS], ecx
    add     r15, W_SIZE
    test    edx, edx
    jz      .word
    pop     rbx
    call    next_byte
    jmp     get_prefix

; look_at_word: ecx = the flags of the word at r15, but for F_FINAL
look_at_word:
    mov     rsi, [r15 + W_TEXT]
    mov     edx, [r15 + W_LENGTH]
    lea     rdi, [rsi + rdx - 1]
    xor     ecx, ecx
    mov     al, [rsi]
    cmp     al, '('
    je      .open
    cmp     al, '['
    je      .open
    cmp     al, '`'
    je      .open
    cmp     al, "'"
    je      .open
    cmp     al, '"'
    jne     .last
.open:
    or      ecx, F_PAREN
.last:
    mov     al, [rdi]
    cmp     al, '!'
    jb      .period
    cmp     al, '~'
    ja      .period
    cmp     al, '0'
    jb      .punct
    cmp     al, '9'
    jbe     .period
    or      al, 0x20
    cmp     al, 'a'
    jb      .punct
    cmp     al, 'z'
    jbe     .period
.punct:
    or      ecx, F_PUNCT
.period:                                ;before any quotes and brackets?
    mov     al, [rdi]
    cmp     al, '.'
    je      .sentence
    cmp     al, '?'
    je      .sentence
    cmp     al, '!'
    je      .sentence
    cmp     rdi, rsi
    jbe     .out
    dec     rdi
    cmp     al, ')'
    je      .period
    cmp     al, ']'
    je      .period
    cmp     al, "'"
    je      .period
    cmp     al, '"'
    je      .period
    ret
.sentence:
    or      ecx, F_PERIOD
.out:
    ret

; ---------------------------------------------------------------------------
; find_breaks: set W_NEXT, W_LINE and W_COST of the words, from the last one on
; ---------------------------------------------------------------------------
find_breaks:
    push    rbx
    push    rbp
    push    r12
    push    r13
    mov     qword [r15 + W_COST], 0
    mov     rbx, r15                    ;start of the line
.start:
    sub     rbx, W_SIZE
    cmp     rbx, r14
    jb      .done
    mov     r12, [other_indent]         ;length of the line
    cmp     rbx, r14
    cmove   r12, [first_indent]
    mov     eax, [rbx + W_LENGTH]
    add     r12, rax
    mov     r13, 0x7FFFFFFFFFFFFFFF     ;least cost
    mov     rbp, rbx                    ;start of the next line
.next:
    add     rbp, W_SIZE
    xor     eax, eax
    cmp     rbp, r15
    je      .cost
    mov     rax, [goal]
    sub     rax, r12
    imul    rax, 10
    imul    rax, rax
    cmp     [rbp + W_NEXT], r15
    je      .cost
    movsxd  rcx, dword [rbp + W_LINE]
    neg     rcx
    add     rcx, r12
    imul    rcx, 10
    imul    rcx, rcx
    shr     rcx, 1
    add     rax, rcx
.cost:
    add     rax, [rbp + W_COST]
    cmp     rax, r13
    jge     .longer
    mov     r13, rax
    mov     [rbx + W_NEXT], rbp
    mov     [rbx + W_LINE], r12d
.longer:
    cmp     rbp, r15
    je      .found
    mov     eax, [rbp - W_SIZE + W_SPACE]
    add     r12, rax
    mov     eax, [rbp + W_LENGTH]
    add     r12, rax
    cmp     r12, [width]
    jl      .next
.found:
    call    start_cost
    add     rax, r13
    mov     [rbx + W_COST], rax
    jmp     .start
.done:
    pop     r13
    pop     r12
    pop     rbp
    pop     rbx
    ret

; start_cost: rax = the cost of a line that starts with the word rbx
start_cost:
    mov     r8d, LINE_COST
    cmp     rbx, r14
    je      .this
    mov     ecx, [rbx - W_SIZE + W_FLAGS]
    test    ecx, F_PERIOD
    jz      .punct
    test    ecx, F_FINAL
    jz      .no_break
    sub     r8, SENTENCE_BONUS
    jmp     .this
.no_break:                              ;perhaps an abbreviation
    add     r8, NOBREAK_COST
    jmp     .this
.punct:
    test    ecx, F_PUNCT
    jz      .widow
    sub     r8, PUNCT_BONUS
    jmp     .this
.widow:                                 ;after the first word of a sentence
    lea     rax, [r14 + W_SIZE]
    cmp     rbx, rax
    jbe     .this
    test    byte [rbx - 2*W_SIZE + W_FLAGS], F_FINAL
    jz      .this
    mov     eax, WIDOW_COST
    mov     ecx, [rbx - W_SIZE + W_LENGTH]
    call    .share
.this:
    mov     ecx, [rbx + W_FLAGS]
    test    ecx, F_PAREN
    jz      .orphan
    sub     r8, PAREN_BONUS
    jmp     .out
.orphan:                                ;before the last word of a sentence
    test    ecx, F_FINAL
    jz      .out
    mov     eax, ORPHAN_COST
    mov     ecx, [rbx + W_LENGTH]
    call    .share
.out:
    mov     rax, r8
    ret
.share:
    add     ecx, 2
    xor     edx, edx
    div     ecx
    add     r8, rax
    ret

; ---------------------------------------------------------------------------
; Output
; ---------------------------------------------------------------------------
put_paragraph:
    push    rbx
    push    rbp
    mov     rbx, r14
    mov     rbp, [first_indent]
.line:
    mov     qword [out_column], 0
    mov     rdi, [para_indent]
    call    put_space
    mov     rsi, [prefix]
    mov     rdx, [prefix_len]
    add     [out_column], rdx
    call    out_buf
    mov     rdi, rbp
    sub     rdi, [out_column]
    call    put_space
    mov     rbp, [rbx + W_NEXT]
.word:
    mov     rsi, [rbx + W_TEXT]
    mov     edx, [rbx + W_LENGTH]
    add     [out_column], rdx
    call    out_buf
    add     rbx, W_SIZE
    cmp     rbx, rbp
    je      .end
    mov     edi, [rbx - W_SIZE + W_SPACE]
    call    put_space
    jmp     .word
.end:
    mov     al, 10
    call    out_byte
    mov     rbp, [other_indent]
    cmp     rbx, r15
    jb      .line
    pop     rbp
    pop     rbx
    ret

; put_space: move rdi columns on, with tabs if there were some in the input
put_space:
    push    rbx
    push    rbp
    mov     rbx, [out_column]
    lea     rbp, [rbx + rdi]            ;where to go
    cmp     byte [tabs], 0
    je      .spaces
    mov     rax, rbp
    and     rax, -8
    lea     rcx, [rbx + 1]
    cmp     rcx, rax
    jge     .spaces
.tab:
    mov     rax, rbp
    and     rax, -8
    cmp     rbx, rax
    jge     .spaces
    mov     al, 9
    call    out_byte
    or      rbx, 7
    inc     rbx
    jmp     .tab
.spaces:
    cmp     rbx, rbp
    jge     .out
    mov     al, ' '
    call    out_byte
    inc     rbx
    jmp     .spaces
.out:
    mov     [out_column], rbx
    pop     rbp
    pop     rbx
    ret
