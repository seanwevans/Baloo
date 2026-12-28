; include/regex.inc -- regular expressions, with groups and back references.
;
;   rx_compile   rsi, rdx = the expression, edi = flags -> rax = a program for
;                it. CF set, and rsi = what is wrong, when there is something.
;   rx_search    rdi = program, rsi, rdx = text, rcx = where to begin in it.
;                CF clear when it matches there or later. Then [rx_caps] has
;                the start and end of the match, and those of the groups 1 to
;                9 after it, as offsets in the text or -1.
;   rx_match     the same, but only for a match right at the beginning
;
; Flags: RX_ERE for extended expressions, RX_ICASE to ignore case, RX_LINES to
; have "^" and "$" match at each line and "." not match a newline, and RX_EMACS
; for the syntax of m4: "+" and "?" without a backslash, no "\{" or [:digit:].
;
; Of all matches at the first place, the longest is the result. Extensions of
; GNU are there: \+ \? \| \w \W \s \S \b \B \< \> \` and \'. Text is bytes.
;
; An expression becomes steps that are followed with a stack of places to go
; back to. A step is not done twice at the same place, so the time is limited
; by steps * text, unless there are back references.
;
; Clobbers all but rbx, rbp and r12-r15. Needs include/util.inc and
; include/slurp.inc.

    %ifndef BALOO_REGEX_INC
    %define BALOO_REGEX_INC

    %define RX_ERE 1
    %define RX_ICASE 2
    %define RX_LINES 4
    %define RX_EMACS 8

    %ifndef SYS_MUNMAP
    %define SYS_MUNMAP 11
    %endif
    %define RX_MAX_STEPS (1 << 20)
    %define RX_MAX_LOOPS 1000
    %define RX_STACK (1 << 28)
    %define RX_DUP_MAX 32767

    struc rx                            ;the program: this, then the steps
    .flags      resq 1
    .count      resq 1
    .refs       resq 1                  ;1 when there are back references
    .first      resq 1                  ;the first character, or -1
.size:
    endstruc

    struc rx_step                       ;distances are in steps
    .op         resd 1
    .a          resd 1
    .b          resq 1
.size:
    endstruc

    %define RXO_CHAR 0                  ;a = the character
    %define RXO_ANY 1
    %define RXO_LINE 2                  ;anything but a newline
    %define RXO_SET 3                   ;b = the bits
    %define RXO_FOLD 4                  ;a = a small letter
    %define RXO_SPLIT 5                 ;on to the next, or later a further
    %define RXO_JUMP 6                  ;a further
    %define RXO_SAVE 7                  ;put the place in slot a
    %define RXO_MOVED 8                 ;is this another place than in slot a?
    %define RXO_BOL 9
    %define RXO_EOL 10
    %define RXO_REF 11                  ;the text of group a again
    %define RXO_BOT 12                  ;start and end of the text
    %define RXO_EOT 13
    %define RXO_EDGE 14                 ;of a word
    %define RXO_INSIDE 15
    %define RXO_WORD 16                 ;start and end of a word
    %define RXO_WEND 17
    %define RXO_MATCH 18

section .rodata
    rx_classes  db "alnum", 0, "alpha", 0, "blank", 0, "cntrl", 0, "digit", 0
    db "graph", 0, "lower", 0, "print", 0, "punct", 0, "space", 0, "upper", 0
    db "xdigit", 0, 0
    align       8
    rx_ops      dq rx_run.char, rx_run.any, rx_run.line, rx_run.set, rx_run.fold
    dq rx_run.split, rx_run.jump, rx_run.save, rx_run.moved, rx_run.bol, rx_run.eol
    dq rx_run.ref, rx_run.bot, rx_run.eot, rx_run.edge, rx_run.inside, rx_run.word
    dq rx_run.wend, rx_run.match
    rxe_paren   db "unmatched ( or \( in expression", 0
    rxe_close   db "unmatched ) or \) in expression", 0
    rxe_bracket db "unmatched [ in expression", 0
    rxe_class   db "unknown character class in expression", 0
    rxe_brace   db "invalid interval in expression", 0
    rxe_range   db "invalid range in expression", 0
    rxe_escape  db "expression ends in a backslash", 0
    rxe_ref     db "invalid back reference in expression", 0
    rxe_large   db "expression is too large", 0
    rxe_repeat  db "nothing to repeat in expression", 0

section .bss
    alignb 8
    rx_caps     resq 20
    rx_slots    resq 20 + RX_MAX_LOOPS
    rx_stack    resq 1
    rx_seen     resq 1                  ;bits: which steps were done where
    rx_seen_size resq 1
    rx_best     resq 1
    rx_from     resq 1                  ;where in the text rx_seen begins
    rx_text_len resq 1
    rx_flags    resq 1
    rx_sets     resq 1                  ;free space for bits
    rx_limit    resq 1
    rx_error_sp resq 1
    rx_loops    resd 1
    rx_groups   resd 1
    rx_open     resd 1                  ;depth of the groups
    rx_closed   resb 10                 ;groups that are complete
    rx_has_refs resb 1

section .text

; r12 = position, r13 = end, r14 = the next step, rbp = flags
rx_compile:
    push    rbx
    push    rbp
    push    r12
    push    r13
    push    r14
    push    r15
    mov     r12, rsi
    lea     r13, [rsi + rdx]
    mov     ebp, edi
    mov     [rx_error_sp], rsp
    lea     rdi, [rdx + 4]
    shl     rdi, 5
    call    xalloc
    mov     [rx_sets], rax
    mov     rdi, RX_MAX_STEPS * rx_step.size
    call    xalloc
    push    rax
    lea     rcx, [rax + (RX_MAX_STEPS - 8) * rx_step.size]
    mov     [rx_limit], rcx
    mov     [rax + rx.flags], rbp
    lea     r14, [rax + rx.size]
    xor     eax, eax
    mov     [rx_loops], eax
    mov     [rx_groups], eax
    mov     [rx_open], eax
    mov     [rx_closed], rax
    mov     [rx_closed + 8], ax
    mov     [rx_has_refs], al
    call    rx_alternatives
    cmp     r12, r13                    ;only a ")" can end it before that
    mov     rsi, rxe_close
    jne     rx_fail
    mov     eax, RXO_MATCH
    call    rx_emit
    pop     rbx
    lea     rcx, [rbx + rx.size]
    mov     rax, r14
    sub     rax, rcx
    shr     rax, 4
    mov     [rbx + rx.count], rax
    movzx   eax, byte [rx_has_refs]
    mov     [rbx + rx.refs], rax
    mov     rax, -1
    cmp     dword [rcx + rx_step.op], RXO_CHAR
    jne     .first
    mov     eax, [rcx + rx_step.a]
.first:
    mov     [rbx + rx.first], rax
    mov     rax, rbx
    clc
    jmp     rx_compiled
rx_fail:                                ;rsi = the reason, from any depth
    mov     rsp, [rx_error_sp]
    stc
rx_compiled:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbp
    pop     rbx
    ret

; rx_emit: add a step eax with a = edx and b = rcx
rx_emit:
    cmp     r14, [rx_limit]
    jae     .large
    mov     [r14 + rx_step.op], eax
    mov     [r14 + rx_step.a], edx
    mov     [r14 + rx_step.b], rcx
    add     r14, rx_step.size
    ret
.large:
    mov     rsi, rxe_large
    jmp     rx_fail

; rx_insert: make room for a step at rdi
rx_insert:
    cmp     r14, [rx_limit]
    jae     rx_emit.large
    mov     rax, r14
.next:
    cmp     rax, rdi
    je      .done
    movups  xmm0, [rax - rx_step.size]
    movups  [rax], xmm0
    sub     rax, rx_step.size
    jmp     .next
.done:
    add     r14, rx_step.size
    ret

; rx_token: is there an operator at r12? eax = one of ( ) | { } + ? or 0, with
; ecx = its length. The syntax says if it needs a backslash.
rx_token:
    xor     eax, eax
    cmp     r12, r13
    jae     .none
    movzx   eax, byte [r12]
    mov     ecx, 1
    cmp     al, '\'
    je      .escaped
    cmp     al, '+'
    je      .repeat
    cmp     al, '?'
    je      .repeat
    test    ebp, RX_ERE
    jz      .none
    jmp     .known
.repeat:
    test    ebp, RX_ERE | RX_EMACS
    jnz     .out
.none:
    xor     eax, eax
.out:
    ret
.escaped:
    lea     rdx, [r12 + 1]
    cmp     rdx, r13
    jae     .none
    test    ebp, RX_ERE
    jnz     .none
    movzx   eax, byte [rdx]
    mov     ecx, 2
    test    ebp, RX_EMACS
    jz      .known
    cmp     al, '{'                     ;just characters there
    je      .none
    cmp     al, '}'
    je      .none
    cmp     al, '+'
    je      .none
    cmp     al, '?'
    je      .none
.known:
    cmp     al, '('
    je      .out
    cmp     al, ')'
    je      .out
    cmp     al, '|'
    je      .out
    cmp     al, '{'
    je      .out
    cmp     al, '}'
    je      .out
    cmp     al, '+'
    je      .out
    cmp     al, '?'
    je      .out
    jmp     .none

; rx_alternatives: branches with "|" between them
rx_alternatives:
    push    rbx
    mov     rbx, r14
    call    rx_branch
    call    rx_token
    cmp     eax, '|'
    jne     .out
    add     r12, rcx
    mov     rdi, rbx
    call    rx_insert
    mov     eax, RXO_JUMP
    call    rx_emit
    mov     rax, r14                    ;the second one is after the jump
    sub     rax, rbx
    shr     rax, 4
    mov     dword [rbx + rx_step.op], RXO_SPLIT
    mov     [rbx + rx_step.a], eax
    mov     rbx, r14
    call    rx_alternatives
    mov     rax, r14
    sub     rax, rbx
    shr     rax, 4
    inc     eax
    mov     [rbx - rx_step.size + rx_step.a], eax
.out:
    pop     rbx
    ret

; rx_branch: pieces, one after the other. rbx = start of the last one, r15 = 1
; at the beginning, where "*" and "^" are special
rx_branch:
    push    rbx
    push    r15
    mov     r15d, 1
.next:
    cmp     r12, r13
    jae     .out
    call    rx_token
    cmp     eax, '|'
    je      .out
    cmp     eax, ')'
    jne     .piece
    test    ebp, RX_ERE                 ;alone it is a character there
    jz      .out
    cmp     dword [rx_open], 0
    jne     .out
.piece:
    mov     rbx, r14
    cmp     eax, '('
    je      .group
    movzx   edx, byte [r12]
    cmp     edx, '^'
    je      .caret
    cmp     edx, '$'
    je      .dollar
    test    r15d, r15d
    jz      .atom
    cmp     edx, '*'                    ;an ordinary character here
    je      .literal
    test    eax, eax
    jz      .atom
    cmp     eax, '{'
    je      .literal
    cmp     eax, '+'
    je      .literal
    cmp     eax, '?'
    je      .literal
    jmp     .atom
.literal:
    test    ebp, RX_ERE
    jz      .literal_bre
    mov     rsi, rxe_repeat
    cmp     eax, '{'
    jne     rx_fail
.literal_bre:
    test    eax, eax
    jz      .one
    lea     r12, [r12 + rcx - 1]
.one:
    movzx   edx, byte [r12]
    inc     r12
    call    rx_char
    jmp     .repeats
.group:
    add     r12, rcx
    call    rx_group
    jmp     .repeats
.caret:
    test    ebp, RX_ERE
    jnz     .is_bol
    cmp     r15d, 1
    jne     .atom
    inc     r15d                        ;a second one is a character
.is_bol:
    inc     r12
    mov     eax, RXO_BOL
    call    rx_emit
    test    ebp, RX_ERE
    jz      .next                       ;a "*" after it is a character
    jmp     .repeats
.dollar:
    test    ebp, RX_ERE
    jnz     .is_eol
    inc     r12
    cmp     r12, r13
    je      .eol
    call    rx_token
    cmp     eax, '|'
    je      .eol
    cmp     eax, ')'
    je      .eol
    dec     r12
    jmp     .atom
.is_eol:
    inc     r12
.eol:
    mov     eax, RXO_EOL
    call    rx_emit
    jmp     .repeats
.atom:
    call    rx_atom
.repeats:
    xor     r15d, r15d
    call    rx_repeats
    jmp     .next
.out:
    pop     r15
    pop     rbx
    ret

; rx_group: what follows a "("
rx_group:
    push    rbx
    inc     dword [rx_open]
    inc     dword [rx_groups]
    mov     ebx, [rx_groups]
    cmp     ebx, 9
    ja      .inner
    lea     edx, [rbx*2]
    mov     eax, RXO_SAVE
    call    rx_emit
.inner:
    call    rx_alternatives
    call    rx_token
    mov     rsi, rxe_paren
    cmp     eax, ')'
    jne     rx_fail
    add     r12, rcx
    dec     dword [rx_open]
    cmp     ebx, 9
    ja      .out
    mov     byte [rx_closed + rbx], 1
    lea     edx, [rbx*2 + 1]
    mov     eax, RXO_SAVE
    call    rx_emit
.out:
    pop     rbx
    ret

; rx_char: a step for the character edx
rx_char:
    mov     eax, RXO_CHAR
    test    ebp, RX_ICASE
    jz      rx_emit
    mov     ecx, edx
    or      ecx, 0x20
    lea     r8d, [rcx - 'a']
    cmp     r8d, 26
    jae     rx_emit
    mov     edx, ecx
    mov     eax, RXO_FOLD
    jmp     rx_emit

; rx_atom: one character, set or reference at r12
rx_atom:
    movzx   edx, byte [r12]
    inc     r12
    cmp     dl, '['
    je      rx_bracket
    cmp     dl, '.'
    je      .any
    cmp     dl, '\'
    jne     rx_char
    mov     rsi, rxe_escape
    cmp     r12, r13
    jae     rx_fail
    movzx   edx, byte [r12]
    inc     r12
    lea     eax, [rdx - '1']
    cmp     eax, 9
    jb      .reference
    mov     eax, RXO_EDGE
    cmp     dl, 'b'
    je      .assert
    mov     eax, RXO_INSIDE
    cmp     dl, 'B'
    je      .assert
    mov     eax, RXO_WORD
    cmp     dl, '<'
    je      .assert
    mov     eax, RXO_WEND
    cmp     dl, '>'
    je      .assert
    mov     eax, RXO_BOT
    cmp     dl, '`'
    je      .assert
    mov     eax, RXO_EOT
    cmp     dl, "'"
    je      .assert
    mov     ecx, edx
    or      ecx, 0x20
    cmp     cl, 'w'
    je      .set
    cmp     cl, 's'
    jne     rx_char
.set:
    push    rdx
    push    rcx
    call    rx_new_set
    pop     rcx
    mov     edi, 0                      ;"alnum"
    cmp     cl, 'w'
    je      .named
    mov     edi, 9                      ;"space"
.named:
    push    rcx
    call    rx_add_class
    pop     rcx
    cmp     cl, 'w'
    jne     .made
    or      byte [r8 + '_' / 8], 1 << ('_' % 8)
.made:
    pop     rdx
    test    dl, 0x20
    jnz     .emit_set
    call    rx_invert
.emit_set:
    mov     rcx, r8
    mov     eax, RXO_SET
    jmp     rx_emit
.any:
    mov     eax, RXO_ANY
    test    ebp, RX_LINES
    jz      rx_emit
    mov     eax, RXO_LINE
.assert:
    jmp     rx_emit
.reference:
    lea     edx, [rax + 1]
    mov     rsi, rxe_ref
    cmp     byte [rx_closed + rdx], 0
    je      rx_fail
    mov     byte [rx_has_refs], 1
    mov     eax, RXO_REF
    jmp     rx_emit

; rx_new_set: r8 = 32 free bytes for the bits of a set
rx_new_set:
    mov     r8, [rx_sets]
    add     qword [rx_sets], 32
    ret

rx_invert:
    xor     ecx, ecx
.next:
    not     qword [r8 + rcx]
    add     ecx, 8
    cmp     ecx, 32
    jne     .next
    ret

; rx_add_class: the characters of class edi to the set r8
rx_add_class:
    xor     esi, esi
.next:
    mov     eax, esi
    call    rx_in_class
    jnc     .not
    bts     [r8], esi
.not:
    inc     esi
    cmp     esi, 128
    jne     .next
    ret

; rx_in_class: CF set when the character eax is in class edi
rx_in_class:
    mov     ecx, eax
    or      ecx, 0x20
    sub     ecx, 'a'                    ;below 26 for a letter
    lea     edx, [rax - '0']            ;below 10 for a digit
    cmp     edi, 1
    jb      .alnum
    je      .alpha
    cmp     edi, 3
    jb      .blank
    je      .cntrl
    cmp     edi, 5
    jb      .digit
    je      .graph
    cmp     edi, 7
    jb      .lower
    je      .print
    cmp     edi, 9
    jb      .punct
    je      .space
    cmp     edi, 11
    jb      .upper
    cmp     edx, 10
    jb      .out
    cmp     ecx, 6
    ret
.alnum:
    cmp     edx, 10
    jb      .out
.alpha:
    cmp     ecx, 26
.out:
    ret
.blank:
    cmp     eax, 9
    je      .yes
    cmp     eax, ' '
    je      .yes
    clc
    ret
.yes:
    stc
    ret
.cntrl:
    cmp     eax, 127
    je      .yes
    cmp     eax, 32
    ret
.digit:
    cmp     edx, 10
    ret
.graph:
    sub     eax, 33
    cmp     eax, 94
    ret
.print:
    sub     eax, 32
    cmp     eax, 95
    ret
.lower:
    sub     eax, 'a'
    cmp     eax, 26
    ret
.upper:
    sub     eax, 'A'
    cmp     eax, 26
    ret
.punct:
    cmp     edx, 10
    jb      .no
    cmp     ecx, 26
    jb      .no
    jmp     .graph
.no:
    clc
    ret
.space:
    cmp     eax, ' '
    je      .yes
    sub     eax, 9
    cmp     eax, 5
    ret

; rx_bracket: what follows a "[". rbx = 1 when it is inverted
rx_bracket:
    push    rbx
    push    r15
    call    rx_new_set
    xor     ebx, ebx
    cmp     r12, r13
    jae     .unmatched
    cmp     byte [r12], '^'
    jne     .begin
    inc     ebx
    inc     r12
.begin:
    mov     r15, r12                    ;a "]" is a character here
.next:
    cmp     r12, r13
    jae     .unmatched
    movzx   eax, byte [r12]
    cmp     al, ']'
    jne     .item
    cmp     r12, r15
    jne     .end
.item:
    call    .element
    jc      .next                       ;that was a class
    mov     r9d, eax
    lea     rcx, [r12 + 1]
    cmp     rcx, r13
    jae     .single
    cmp     byte [r12], '-'
    jne     .single
    cmp     byte [rcx], ']'
    je      .single
    inc     r12
    call    .element
    mov     rsi, rxe_range
    jc      rx_fail
    cmp     r9d, eax
    jbe     .range
    test    ebp, RX_EMACS               ;just empty there
    jz      rx_fail
    jmp     .next
.range:
    bts     [r8], r9d
    inc     r9d
    cmp     r9d, eax
    jbe     .range
    jmp     .next
.single:
    bts     [r8], r9d
    jmp     .next
.end:
    inc     r12
    test    ebp, RX_ICASE
    jz      .folded
    mov     ecx, 'A'
.fold:
    lea     edx, [rcx + 32]
    bt      [r8], ecx
    jnc     .small
    bts     [r8], edx
.small:
    bt      [r8], edx
    jnc     .no_small
    bts     [r8], ecx
.no_small:
    inc     ecx
    cmp     ecx, 'Z'
    jbe     .fold
.folded:
    test    ebx, ebx
    jz      .emit
    call    rx_invert
    mov     eax, ebp
    and     eax, RX_LINES | RX_EMACS
    cmp     eax, RX_LINES
    jne     .emit
    and     byte [r8 + 1], ~(1 << 2)    ;not the newline
.emit:
    pop     r15
    pop     rbx
    mov     rcx, r8
    mov     eax, RXO_SET
    jmp     rx_emit
.unmatched:
    mov     rsi, rxe_bracket
    jmp     rx_fail
.element:                               ;eax = a character, or CF set for a class
    movzx   eax, byte [r12]
    inc     r12
    cmp     al, '['
    jne     .plain
    test    ebp, RX_EMACS
    jnz     .plain
    cmp     r12, r13
    jae     .unmatched
    movzx   ecx, byte [r12]
    cmp     cl, ':'
    je      .class
    cmp     cl, '.'
    je      .symbol
    cmp     cl, '='
    je      .symbol
.plain:
    clc
    ret
.symbol:                                ;only for one character
    lea     rdx, [r12 + 4]
    mov     rsi, rxe_class
    cmp     rdx, r13
    ja      rx_fail
    cmp     cl, [r12 + 2]
    jne     rx_fail
    cmp     byte [r12 + 3], ']'
    jne     rx_fail
    movzx   eax, byte [r12 + 1]
    mov     r12, rdx
    clc
    ret
.class:
    inc     r12
    mov     rsi, rx_classes
    xor     edi, edi
.name:
    cmp     byte [rsi], 0
    je      .bad_class
    xor     ecx, ecx
.letter:
    mov     al, [rsi + rcx]
    test    al, al
    jz      .name_end
    lea     rdx, [r12 + rcx]
    cmp     rdx, r13
    jae     .other
    cmp     al, [rdx]
    jne     .other
    inc     ecx
    jmp     .letter
.name_end:
    lea     rdx, [r12 + rcx + 2]
    cmp     rdx, r13
    ja      .other
    cmp     word [rdx - 2], ":]"
    je      .known
.other:
    inc     rsi
    cmp     byte [rsi - 1], 0
    jne     .other
    inc     edi
    jmp     .name
.bad_class:
    mov     rsi, rxe_class
    jmp     rx_fail
.known:
    mov     r12, rdx
    call    rx_add_class
    stc
    ret

; rx_repeats: the "*" and the like at r12, for the steps from rbx on
rx_repeats:
    cmp     r12, r13
    jae     .out
    cmp     byte [r12], '*'
    je      .star
    call    rx_token
    cmp     eax, '+'
    je      .plus
    cmp     eax, '?'
    je      .maybe
    cmp     eax, '{'
    je      .interval
.out:
    ret
.star:
    inc     r12
    xor     esi, esi
    mov     edi, -1
    jmp     .do
.plus:
    add     r12, rcx
    mov     esi, 1
    mov     edi, -1
    jmp     .do
.maybe:
    add     r12, rcx
    xor     esi, esi
    mov     edi, 1
    jmp     .do
.interval:
    push    r12
    add     r12, rcx
    call    .number
    mov     esi, eax                    ;-1 when there is none
    mov     edi, eax
    cmp     r12, r13
    jae     .bad
    cmp     byte [r12], ','
    jne     .closing
    inc     r12
    call    .number
    mov     edi, eax
    cmp     esi, -1
    jne     .closing
    xor     esi, esi
.closing:
    call    rx_token
    cmp     eax, '}'
    jne     .bad
    add     r12, rcx
    cmp     esi, -1
    je      .bad
    cmp     esi, RX_DUP_MAX
    ja      .bad
    cmp     edi, -1
    je      .good
    cmp     edi, RX_DUP_MAX
    ja      .bad
    cmp     esi, edi
    ja      .bad
.good:
    pop     rax
.do:
    call    rx_repeat
    jmp     rx_repeats
.bad:
    pop     r12                         ;an extended one can have a "{" alone
    test    ebp, RX_ERE
    jz      .invalid
    mov     al, [r12 + 1]
    cmp     r12, r13
    jae     .invalid
    sub     al, '0'
    cmp     al, 10
    jae     .out_literal
.invalid:
    mov     rsi, rxe_brace
    jmp     rx_fail
.out_literal:
    mov     edx, '{'
    inc     r12
    mov     rbx, r14
    call    rx_char
    jmp     rx_repeats
.number:                                ;eax, or -1
    mov     eax, -1
.digit:
    cmp     r12, r13
    jae     .number_end
    movzx   ecx, byte [r12]
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .number_end
    inc     r12
    cmp     eax, -1
    jne     .more
    xor     eax, eax
.more:
    cmp     eax, RX_DUP_MAX
    ja      .digit
    imul    eax, eax, 10
    add     eax, ecx
    jmp     .digit
.number_end:
    ret

; rx_repeat: change the steps from rbx on to esi up to edi (-1 for any number)
; times those steps. A loop has to move on, or it could go on forever.
rx_repeat:
    push    r15
    push    r12
    push    r13
    mov     r12d, esi
    mov     r13d, edi
    mov     r15, r14                    ;the size of one
    sub     r15, rbx
    test    r13d, r13d
    jnz     .some
    mov     r14, rbx                    ;none at all
    jmp     .out
.some:
    mov     r8, rbx                     ;what to copy
    xor     r10d, r10d                  ;the slot for a loop to look at, or 0
    cmp     r13d, -1
    jne     .guarded
    cmp     r15, rx_step.size
    jne     .guard
    cmp     dword [rbx + rx_step.op], RXO_FOLD
    jbe     .guarded
.guard:
    cmp     dword [rx_loops], RX_MAX_LOOPS
    mov     rsi, rxe_large
    jae     rx_fail
    mov     r10d, [rx_loops]
    add     r10d, 20
    inc     dword [rx_loops]
.guarded:
    test    r12d, r12d
    jnz     .more
    mov     rdi, rbx                    ;the first one is optional too
    call    rx_insert
    mov     dword [rbx + rx_step.op], RXO_SPLIT
    lea     r8, [rbx + rx_step.size]
    cmp     r13d, -1
    je      .loop_first
    mov     qword [rbx + rx_step.b], 0
    mov     r9, rbx                     ;the last split
    dec     r13d
    jmp     .optional
.loop_first:
    test    r10d, r10d
    jz      .loop
    mov     rdi, r8
    call    rx_insert
    mov     dword [r8 + rx_step.op], RXO_SAVE
    mov     [r8 + rx_step.a], r10d
    jmp     .loop
.more:                                  ;those that have to be there
    cmp     r13d, -1
    je      .must
    sub     r13d, r12d
.must:
    dec     r12d
    jz      .rest
    call    .copy
    jmp     .must
.rest:
    cmp     r13d, -1
    je      .star
    xor     r9d, r9d
.optional:
    dec     r13d
    js      .link
    mov     rdi, r9
    mov     eax, RXO_SPLIT
    mov     r9, r14
    mov     rcx, rdi                    ;a list of the splits
    call    rx_emit
    call    .copy
    jmp     .optional
.link:                                  ;they all go to the end
    test    r9, r9
    jz      .out
    mov     rax, r14
    sub     rax, r9
    shr     rax, 4
    mov     [r9 + rx_step.a], eax
    mov     r9, [r9 + rx_step.b]
    jmp     .link
.star:                                  ;one more split and the loop
    mov     rbx, r14
    mov     eax, RXO_SPLIT
    call    rx_emit
    test    r10d, r10d
    jz      .body
    mov     eax, RXO_SAVE
    mov     edx, r10d
    call    rx_emit
.body:
    call    .copy
.loop:
    test    r10d, r10d
    jz      .back_to
    mov     eax, RXO_MOVED
    mov     edx, r10d
    call    rx_emit
.back_to:
    mov     rax, rbx
    sub     rax, r14
    sar     rax, 4
    mov     edx, eax
    mov     eax, RXO_JUMP
    call    rx_emit
    mov     rax, r14
    sub     rax, rbx
    shr     rax, 4
    mov     [rbx + rx_step.a], eax
.out:
    pop     r13
    pop     r12
    pop     r15
    ret
.copy:                                  ;r15 bytes from r8 to the end
    lea     rax, [r14 + r15]
    cmp     rax, [rx_limit]
    jae     rx_emit.large
    mov     rsi, r8
    mov     rdi, r14
    mov     rcx, r15
    rep     movsb
    mov     r14, rdi
    ret

; --------------------------------------------------------------------- matching

rx_match:
    push    rbx
    push    rbp
    push    r12
    push    r13
    push    r14
    push    r15
    call    rx_prepare
    call    rx_run
    jmp     rx_result

rx_search:
    push    rbx
    push    rbp
    push    r12
    push    r13
    push    r14
    push    r15
    call    rx_prepare
.next:
    mov     rax, [rbp + rx.first]
    cmp     rax, -1
    je      .try
.skip:                                  ;to where it can begin
    cmp     r12, r14
    jae     rx_result.none
    cmp     al, [r12]
    je      .try
    inc     r12
    jmp     .skip
.try:
    push    r12
    call    rx_run
    pop     r12
    cmp     qword [rx_best], -1
    jne     rx_result
    inc     r12
    cmp     r12, r14
    jbe     .next
rx_result:
    cmp     qword [rx_best], -1
    je      .none
    clc
    jmp     .out
.none:
    stc
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbp
    pop     rbx
    ret

; rx_prepare: rbp = program, r12 = where to begin, r13 = text, r14 = its end
rx_prepare:
    mov     rbp, rdi
    mov     r13, rsi
    lea     r14, [rsi + rdx]
    lea     r12, [rsi + rcx]
    mov     [rx_from], r12
    mov     qword [rx_best], -1
    cmp     qword [rx_stack], 0
    jne     .stack
    mov     rdi, RX_STACK
    call    xalloc
    mov     [rx_stack], rax
.stack:
    cmp     qword [rbp + rx.refs], 0
    jne     .out
    mov     rbx, r14                    ;a bit for each place and step
    sub     rbx, r12
    inc     rbx
    mov     [rx_text_len], rbx
    imul    rbx, [rbp + rx.count]
    shr     rbx, 6
    inc     rbx                         ;in 8 bytes
    cmp     rbx, [rx_seen_size]
    jbe     .clear
    mov     rdi, [rx_seen]
    test    rdi, rdi
    jz      .new
    mov     rsi, [rx_seen_size]
    shl     rsi, 3
    mov     eax, SYS_MUNMAP
    syscall
.new:
    mov     rdi, rbx
    cmp     rdi, 1024
    jae     .size
    mov     edi, 1024
.size:
    add     rdi, rdi
    mov     [rx_seen_size], rdi
    shl     rdi, 3
    call    xalloc
    mov     [rx_seen], rax
    ret
.clear:
    mov     rdi, [rx_seen]
    mov     rcx, rbx
    xor     eax, eax
    rep     stosq
.out:
    ret

; rx_run: follow the steps from r12 on, rbx = step, r15 = the stack. An entry of
; the stack is a step and a place, or a slot (below 65536) and its old value.
rx_run:
    mov     rdi, rx_slots
    mov     ecx, 20
    mov     rax, -1
    rep     stosq
    mov     rax, r12
    sub     rax, r13
    mov     [rx_slots], rax
    mov     r15, [rx_stack]
    lea     rbx, [rbp + rx.size]
.step:
    mov     eax, [rbx + rx_step.op]
    mov     edx, [rbx + rx_step.a]
    jmp     [rx_ops + rax*8]
.char:
    cmp     r12, r14
    jae     .back
    cmp     dl, [r12]
    jne     .back
.eat:
    inc     r12
.on:
    add     rbx, rx_step.size
    jmp     .step
.any:
    cmp     r12, r14
    jb      .eat
    jmp     .back
.line:
    cmp     r12, r14
    jae     .back
    cmp     byte [r12], 10
    jne     .eat
    jmp     .back
.set:
    cmp     r12, r14
    jae     .back
    movzx   eax, byte [r12]
    mov     rcx, [rbx + rx_step.b]
    bt      [rcx], eax
    jc      .eat
    jmp     .back
.fold:
    cmp     r12, r14
    jae     .back
    mov     al, [r12]
    or      al, 0x20
    cmp     al, dl
    je      .eat
    jmp     .back
.split:
    call    .seen
    jc      .back
    movsxd  rdx, edx
    shl     rdx, 4
    add     rdx, rbx
    mov     [r15], rdx
    mov     [r15 + 8], r12
    call    .pushed
    jmp     .on
.jump:
    movsxd  rdx, edx
    shl     rdx, 4
    add     rbx, rdx
    jmp     .step
.save:
    mov     [r15], rdx
    mov     rax, [rx_slots + rdx*8]
    mov     [r15 + 8], rax
    call    .pushed
    mov     rax, r12
    sub     rax, r13
    mov     [rx_slots + rdx*8], rax
    jmp     .on
.moved:
    mov     rax, r12
    sub     rax, r13
    cmp     rax, [rx_slots + rdx*8]
    jne     .on
    jmp     .back
.bol:
    cmp     r12, r13
    je      .on
    test    byte [rbp + rx.flags], RX_LINES
    jz      .back
    cmp     byte [r12 - 1], 10
    je      .on
    jmp     .back
.eol:
    cmp     r12, r14
    je      .on
    test    byte [rbp + rx.flags], RX_LINES
    jz      .back
    cmp     byte [r12], 10
    je      .on
    jmp     .back
.bot:
    cmp     r12, r13
    je      .on
    jmp     .back
.eot:
    cmp     r12, r14
    je      .on
    jmp     .back
.edge:
    call    .around
    cmp     ecx, edx
    jne     .on
    jmp     .back
.inside:
    call    .around
    cmp     ecx, edx
    je      .on
    jmp     .back
.word:
    call    .around
    cmp     ecx, edx
    jb      .on
    jmp     .back
.wend:
    call    .around
    cmp     ecx, edx
    ja      .on
    jmp     .back
.ref:
    add     edx, edx
    mov     rsi, [rx_slots + rdx*8]
    mov     rcx, [rx_slots + rdx*8 + 8]
    cmp     rcx, -1
    je      .back
    sub     rcx, rsi
    jb      .back
    add     rsi, r13
    mov     rax, r14
    sub     rax, r12
    cmp     rax, rcx
    jb      .back
    test    byte [rbp + rx.flags], RX_ICASE
    jnz     .ref_fold
    mov     rdi, r12
    cmp     rcx, rcx                    ;ZF for an empty one
    repe    cmpsb
    jne     .back
    mov     r12, rdi
    jmp     .on
.ref_fold:
    dec     rcx
    js      .on
    mov     al, [rsi]
    call    .lower
    mov     dl, al
    mov     al, [r12]
    call    .lower
    cmp     al, dl
    jne     .back
    inc     rsi
    inc     r12
    jmp     .ref_fold
.match:
    mov     rax, r12
    sub     rax, r13
    cmp     qword [rx_best], -1
    je      .better
    cmp     rax, [rx_best]
    jbe     .back
.better:
    mov     [rx_best], rax
    mov     [rx_slots + 8], rax
    mov     rsi, rx_slots
    mov     rdi, rx_caps
    mov     ecx, 20
    rep     movsq
    cmp     r12, r14                    ;it cannot be longer
    je      .out
.back:
    cmp     r15, [rx_stack]
    je      .out
    sub     r15, 16
    mov     rbx, [r15]
    mov     rax, [r15 + 8]
    cmp     rbx, 65536
    jae     .resume
    mov     [rx_slots + rbx*8], rax
    jmp     .back
.resume:
    mov     r12, rax
    jmp     .step
.out:
    ret
.pushed:
    add     r15, 16
    mov     rax, r15
    sub     rax, [rx_stack]
    cmp     rax, RX_STACK - 16
    jae     .complex
    ret
.complex:
    mov     rsi, .m_complex
    call    err_str
    mov     edi, 2
    jmp     finish_rdi
.seen:                                  ;CF set when step rbx was done here before
    cmp     qword [rbp + rx.refs], 0
    jne     .unseen
    mov     rax, rbx
    sub     rax, rbp
    sub     rax, rx.size
    shr     rax, 4
    imul    rax, [rx_text_len]
    add     rax, r12
    sub     rax, [rx_from]
    mov     rcx, [rx_seen]
    bts     [rcx], rax
    ret
.unseen:
    clc
    ret
.lower:
    cmp     al, 'A'
    jb      .lowered
    cmp     al, 'Z'
    ja      .lowered
    add     al, 32
.lowered:
    ret
.around:                                ;is there a word character before (ecx)
    xor     ecx, ecx                    ;and after (edx) the place?
    xor     edx, edx
    cmp     r12, r13
    je      .after
    movzx   eax, byte [r12 - 1]
    call    .is_word
    adc     ecx, 0
.after:
    cmp     r12, r14
    je      .around_out
    movzx   eax, byte [r12]
    call    .is_word
    adc     edx, 0
.around_out:
    ret
.is_word:                               ;CF set when eax is one
    cmp     eax, '_'
    je      .yes
    lea     esi, [rax - '0']
    cmp     esi, 10
    jb      .word_out
    or      eax, 0x20
    sub     eax, 'a'
    cmp     eax, 26
.word_out:
    ret
.yes:
    stc
    ret

section .rodata
rx_run.m_complex: db "expression is too complex", 10, 0
section .text

    %endif
