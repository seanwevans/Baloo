; src/ptx.asm -- ptx(1): a permuted index of the words of the input.
; Usage: ptx [FILE...]   (no FILE or "-" = stdin)
;
; There is a line for each word, which is a run of letters, in the order of
; the words. The word begins in the second half of the 72 columns, after its
; context: the sentence that it is in, as far as there is room. What does not
; fit goes to the other end of the line, and a "/" shows where something is
; missing.
;
; This is what GNU ptx does without options, in the C locale. Its options are
; not implemented.

    %include "include/sysdefs.inc"

    %define PROG "ptx"

    %include "include/util.inc"
    %include "include/slurp.inc"
    %include "include/msort.inc"

    %define HALF 36                     ;half a line
    %define GAP 3
    %define BEFORE_MAX (HALF - GAP - 2) ;room left for two "/"
    %define AFTER_MAX (HALF - 2)

; an occurrence of a word
    %define OC_WORD 0                   ;address
    %define OC_LEN 8
    %define OC_LEFT 16                  ;where its context begins and ends
    %define OC_RIGHT 24
    %define OC_SIZE 32

section .bss
    space       resb 256                ;1 for white space
    letter      resb 256                ;1 for letters
    occurs      resq 1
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
    after_t     resb 1                  ;1 for a "/"
    before_t    resb 1
    tail_t      resb 1
    head_t      resb 1
    status      resb 1

section .rodata
    no_options  db 0
    dash        db "-", 0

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
    mov     rdi, no_options
    call    getopt
    cmp     al, '?'
    je      .usage
    mov     dword [space + 9], 0x01010101
    mov     byte [space + 13], 1
    mov     byte [space + ' '], 1
    mov     ecx, 25
.letters:
    mov     byte [letter + 'a' + rcx], 1
    mov     byte [letter + 'A' + rcx], 1
    dec     ecx
    jns     .letters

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
    mov     rdi, rax
    call    slurp_append
    mov     byte [rax + rdx], 0         ;contexts end with the file
    inc     qword [slurp_len]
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
    test    rax, rax
    jnz     .file

    call    count_words
    mov     rbx, rax
    imul    rdi, rax, OC_SIZE
    call    xalloc
    mov     [occurs], rax
    call    find_words
    lea     rdi, [rbx * 8]
    call    xalloc
    mov     r12, rax
    mov     rdx, [occurs]
    xor     ecx, ecx
.index:
    cmp     rcx, rbx
    jae     .sort
    mov     [r12 + rcx*8], rdx
    add     rdx, OC_SIZE
    inc     rcx
    jmp     .index
.sort:
    mov     rdi, r12
    mov     rsi, rbx
    mov     rdx, compare
    call    msort
    mov     r12, rax
    xor     ebp, ebp
.line:
    cmp     rbp, rbx
    jae     .done
    mov     rdi, [r12 + rbp*8]
    call    arrange
    call    print
    inc     rbp
    jmp     .line
.done:
    movzx   edi, byte [status]
    jmp     finish_rdi
.usage:
    usage   1, "ptx [FILE...]"

; compare: the words of occurrences rdi and rsi
compare:
    mov     rcx, [rdi + OC_LEN]
    mov     rdx, [rsi + OC_LEN]
    mov     r8, rcx
    mov     r9, rdx
    cmp     rcx, rdx
    jbe     .shorter
    mov     rcx, rdx
.shorter:
    mov     rdi, [rdi + OC_WORD]
    mov     rsi, [rsi + OC_WORD]
.byte:
    mov     al, [rdi]
    cmp     al, [rsi]
    jne     .out
    inc     rdi
    inc     rsi
    dec     rcx
    jnz     .byte
    cmp     r8, r9
.out:
    ret

; count_words: rax = how many there are, and the length of the longest
count_words:
    xor     eax, eax
    mov     rsi, [slurp_ptr]
    mov     rdi, rsi
    add     rdi, [slurp_len]
.gap:
    cmp     rsi, rdi
    jae     .out
    movzx   ecx, byte [rsi]
    inc     rsi
    cmp     byte [letter + rcx], 0
    je      .gap
    inc     rax
    lea     rdx, [rsi - 1]
.word:                                  ;the NUL at the end is none
    movzx   ecx, byte [rsi]
    inc     rsi
    cmp     byte [letter + rcx], 0
    jne     .word
    lea     rcx, [rsi - 1]
    sub     rcx, rdx
    cmp     rcx, [longest]
    jbe     .gap
    mov     [longest], rcx
    jmp     .gap
.out:
    ret

; find_words: fill in the occurrences at rax
find_words:
    push    rbx
    push    r12
    push    r13
    push    r14
    mov     rbx, rax
    mov     r12, [slurp_ptr]            ;context
    mov     r13, r12
    add     r13, [slurp_len]
.context:
    cmp     r12, r13
    jae     .out
    mov     rdi, r12
    call    context_end                 ;rdi = start of the next one
    mov     r14, rdi
    mov     rdx, rdi
    back_white rdx, r12
    mov     rsi, r12
.gap:
    cmp     rsi, rdx
    jae     .next
    movzx   ecx, byte [rsi]
    inc     rsi
    cmp     byte [letter + rcx], 0
    je      .gap
    dec     rsi
    mov     [rbx + OC_WORD], rsi
    mov     [rbx + OC_LEFT], r12
    mov     [rbx + OC_RIGHT], rdx
.word:
    inc     rsi
    cmp     rsi, rdx
    jae     .ended
    movzx   ecx, byte [rsi]
    cmp     byte [letter + rcx], 0
    jne     .word
.ended:
    mov     rcx, rsi
    sub     rcx, [rbx + OC_WORD]
    mov     [rbx + OC_LEN], rcx
    add     rbx, OC_SIZE
    jmp     .gap
.next:
    mov     r12, r14
    cmp     byte [r12], 0               ;the end of a file
    jne     .context
    inc     r12
    jmp     .context
.out:
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; context_end: rdi = after the sentence that begins at rdi and the white space
; after it. One ends with one of ".?!", any of "]\"')}", and the end of the
; line, a tab or two spaces.
context_end:
    mov     al, [rdi]
    inc     rdi
    test    al, al
    jz      .file
    cmp     al, '.'
    je      .stop
    cmp     al, '?'
    je      .stop
    cmp     al, '!'
    jne     context_end
.stop:
    mov     rsi, rdi
.closing:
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
    test    al, al
    jz      .end
    cmp     al, 10
    je      .white
    cmp     al, 9
    je      .white
    cmp     word [rsi], 0x2020
    jne     context_end
.white:
    mov     al, [rsi]
    inc     rsi
    cmp     al, ' '
    je      .white
    cmp     al, 9
    je      .white
    cmp     al, 10
    je      .white
    dec     rsi
.end:
    mov     rdi, rsi
    ret
.file:
    dec     rdi
    ret

; skip_some: rdi = after the word, or the one byte, at rdi; at most rsi
skip_some:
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

; arrange: work out the parts of the line for the occurrence rdi
arrange:
    push    rbx
    push    r12
    push    r13
    xor     eax, eax
    mov     [tail_s], rax
    mov     [tail_e], rax
    mov     [tail_t], al
    mov     [head_s], rax
    mov     [head_e], rax
    mov     [head_t], al
    mov     rax, [rdi + OC_LEFT]
    mov     [left], rax
    mov     rax, [rdi + OC_RIGHT]
    mov     [right], rax

; as many words as fit in the second half
    mov     rbx, [rdi + OC_WORD]
    mov     [after_s], rbx
    lea     r12, [rbx + AFTER_MAX]
    add     rbx, [rdi + OC_LEN]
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
    setb    [after_t]
    back_white rbx, [after_s]
    mov     [after_e], rbx

; no need to look at more of what is before
    mov     rbx, [left]
    mov     rsi, [after_s]
    mov     rax, rsi
    sub     rax, rbx
    mov     rcx, [longest]
    add     rcx, HALF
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
    lea     rax, [rdi + BEFORE_MAX]
    cmp     rax, r12
    jae     .found
    call    skip_some
    jmp     .before
.found:
    mov     rcx, rdi
    back_white rcx, [left]
    cmp     rcx, [left]
    seta    [before_t]
    mov     rdx, [after_s]
    skip_white rdi, rdx
    mov     [before_s], rdi

; what follows, before that
    mov     r13, BEFORE_MAX - GAP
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
    mov     byte [after_t], 0
    cmp     rbx, rsi
    setb    [tail_t]
.tailend:
    back_white rbx, [tail_s]
    mov     [tail_e], rbx
.notail:

; what comes before, after the rest
    mov     r13, AFTER_MAX - GAP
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
    mov     byte [before_t], 0
    cmp     rdi, [left]
    seta    [head_t]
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
    mov     ebx, GAP                    ;after the references that there are not
    call    put_spaces
    mov     rbx, HALF - GAP
    sub     rbx, [before_e]
    add     rbx, [before_s]
    movzx   eax, byte [before_t]
    sub     rbx, rax
    mov     rsi, [tail_s]
    mov     rdx, [tail_e]
    cmp     rsi, rdx
    jae     .indent
    sub     rbx, rdx
    add     rbx, rsi
    call    put_field
    movzx   eax, byte [tail_t]
    sub     rbx, rax
    call    put_mark
.indent:
    call    put_spaces
    mov     al, [before_t]
    call    put_mark
    mov     rsi, [before_s]
    mov     rdx, [before_e]
    call    put_field
    mov     ebx, GAP
    call    put_spaces
    mov     rsi, [after_s]
    mov     rdx, [after_e]
    call    put_field
    mov     al, [after_t]
    call    put_mark
    mov     rsi, [head_s]
    mov     rdx, [head_e]
    cmp     rsi, rdx
    jae     .end
    mov     rbx, HALF
    sub     rbx, [after_e]
    add     rbx, [after_s]
    movzx   eax, byte [after_t]
    sub     rbx, rax
    sub     rbx, rdx
    add     rbx, rsi
    movzx   eax, byte [head_t]
    sub     rbx, rax
    call    put_spaces
    mov     al, [head_t]
    call    put_mark
    mov     rsi, [head_s]
    mov     rdx, [head_e]
    call    put_field
.end:
    mov     al, 10
    call    out_byte
    pop     rbx
    ret

put_spaces:
    test    rbx, rbx
    jle     .out
    mov     al, ' '
    call    out_byte
    dec     rbx
    jmp     put_spaces
.out:
    ret

put_mark:
    test    al, al
    jz      .out
    mov     al, '/'
    jmp     out_byte
.out:
    ret

; put_field: from rsi to rdx, with a space for each white space
put_field:
    cmp     rsi, rdx
    jae     .out
    movzx   eax, byte [rsi]
    inc     rsi
    cmp     byte [space + rax], 0
    je      .put
    mov     al, ' '
.put:
    push    rsi
    push    rdx
    call    out_byte
    pop     rdx
    pop     rsi
    jmp     put_field
.out:
    ret
