; ---------------------------------------------------------------------------
; Compiling a pattern. The result is a chain of nodes; a group becomes a
; start marker, the chain inside it, and an end marker, so that matching
; never has to look at the pattern text again.
; ---------------------------------------------------------------------------

; node_new: a node of type rdi. rax is its index.
node_new:
    mov     rax, [nodecount]
    test    rax, rax
    jnz     .allocate
    mov     rax, 1                      ;nought stands for no node at all
.allocate:
    lea     rcx, [rax + 1]
    mov     [nodecount], rcx
    imul    rcx, rax, ND_SIZE
    add     rcx, nodes
    mov     [rcx + ND_TYPE], rdi
    mov     qword [rcx + ND_A], 0
    mov     qword [rcx + ND_B], 0
    mov     qword [rcx + ND_C], 0
    mov     qword [rcx + ND_NEXT], 0
    ret

; node_at: rax points at node rdi.
node_at:
    imul    rax, rdi, ND_SIZE
    add     rax, nodes
    ret

; chain_tail: the last node of the chain starting at rdi.
chain_tail:
    mov     rax, rdi
.walk:
    imul    rcx, rax, ND_SIZE
    add     rcx, nodes
    mov     rdx, [rcx + ND_NEXT]
    test    rdx, rdx
    jz      .out
    mov     rax, rdx
    jmp     .walk
.out:
    ret

; regex_compile: rdi is the pattern text; rax is the head of its chain.
regex_compile:
    push    rbx
    mov     [rx_p], rdi
    mov     qword [rx_group], 1
    call    rx_alt
    mov     rcx, [rx_p]
    cmp     byte [rcx], 0
    jne     bad_regex
    pop     rbx
    ret

too_large:
    call    out_flush
    write   STDERR_FILENO, e_toolarge, e_toolarge_l
    exit    2

bad_regex:
    call    out_flush
    write   STDERR_FILENO, e_badregex, e_badregex_l
    exit    2

; rx_alt: one or more branches separated by a bar.
rx_alt:
    push    rbx
    push    r12
    push    r13
    sub     rsp, 8 * MAXBRANCH
    xor     r12, r12                    ;branches so far
.branch:
    call    rx_concat
    mov     [rsp + r12 * 8], rax
    inc     r12
    call    rx_at_bar
    test    al, al
    jz      .done
    call    rx_skip_bar
    cmp     r12, MAXBRANCH
    jae     too_large
    jmp     .branch
.done:
    cmp     r12, 1
    jne     .alternation
    mov     rax, [rsp]
    jmp     .out
.alternation:
    mov     r13, [altcount]
    lea     rax, [r13 + r12]
    cmp     rax, MAXALTS
    ja      too_large
    xor     rcx, rcx
.copy:
    cmp     rcx, r12
    jae     .copied
    mov     rax, [rsp + rcx * 8]
    mov     rdx, r13
    add     rdx, rcx
    mov     [altlist + rdx * 8], rax
    inc     rcx
    jmp     .copy
.copied:
    add     rcx, r13
    mov     [altcount], rcx
    mov     rdi, N_ALT
    call    node_new
    mov     rbx, rax
    mov     rdi, rbx
    call    node_at
    mov     [rax + ND_A], r13
    mov     [rax + ND_B], r12
    mov     rax, rbx
.out:
    add     rsp, 8 * MAXBRANCH
    pop     r13
    pop     r12
    pop     rbx
    ret

; rx_concat: pieces one after another until a bar, a closing bracket or the
; end of the pattern.
rx_concat:
    push    rbx
    push    r12
    xor     rbx, rbx                    ;head
    xor     r12, r12                    ;tail
    mov     qword [rx_atstart], 1
.piece:
    mov     rcx, [rx_p]
    cmp     byte [rcx], 0
    je      .out
    call    rx_at_bar
    test    al, al
    jnz     .out
    call    rx_at_close
    test    al, al
    jnz     .out
    call    rx_repeat
    mov     qword [rx_atstart], 0
    test    rax, rax
    jz      .piece
    test    rbx, rbx
    jnz     .link
    mov     rbx, rax
    mov     rdi, rax
    call    chain_tail
    mov     r12, rax
    jmp     .piece
.link:
    push    rax
    mov     rdi, r12
    call    node_at
    mov     rcx, [rsp]
    mov     [rax + ND_NEXT], rcx
    pop     rdi
    call    chain_tail
    mov     r12, rax
    jmp     .piece
.out:
    mov     rax, rbx
    pop     r12
    pop     rbx
    ret

; rx_repeat: an atom, and whatever repeat markers follow it.
rx_repeat:
    push    rbx
    push    r12
    push    r13
    call    rx_atom
    mov     rbx, rax
    test    rbx, rbx
    jz      .out
.more:
    call    rx_repeat_kind              ;-> al kind, and the cursor moved on
    test    al, al
    jz      .out
    cmp     al, 1
    je      .star
    cmp     al, 2
    je      .plus
    cmp     al, 3
    je      .question
    call    rx_interval                 ;-> rax min, rdx max
    mov     r12, rax
    mov     r13, rdx
    jmp     .wrap
.star:
    xor     r12, r12
    mov     r13, -1
    jmp     .wrap
.plus:
    mov     r12, 1
    mov     r13, -1
    jmp     .wrap
.question:
    xor     r12, r12
    mov     r13, 1
.wrap:
    mov     rdi, N_REP
    call    node_new
    push    rax
    mov     rdi, rax
    call    node_at
    mov     [rax + ND_A], rbx
    mov     [rax + ND_B], r12
    mov     [rax + ND_C], r13
    pop     rbx
    jmp     .more
.out:
    mov     rax, rbx
    pop     r13
    pop     r12
    pop     rbx
    ret

; rx_repeat_kind: al is 0 for none, 1 star, 2 plus, 3 question, 4 interval.
rx_repeat_kind:
    mov     rcx, [rx_p]
    movzx   eax, byte [rcx]
    cmp     al, '*'
    je      .star
    cmp     byte [opt_E], 0
    jne     .extended
    cmp     al, '\'
    jne     .none
    movzx   eax, byte [rcx + 1]
    cmp     al, '+'
    je      .escplus
    cmp     al, '?'
    je      .escquestion
    cmp     al, '{'
    je      .escbrace
    jmp     .none
.escplus:
    add     qword [rx_p], 2
    mov     al, 2
    ret
.escquestion:
    add     qword [rx_p], 2
    mov     al, 3
    ret
.escbrace:
    add     qword [rx_p], 2
    mov     al, 4
    ret
.extended:
    cmp     al, '+'
    je      .plus
    cmp     al, '?'
    je      .question
    cmp     al, '{'
    je      .brace
    jmp     .none
.star:
    inc     qword [rx_p]
    mov     al, 1
    ret
.plus:
    inc     qword [rx_p]
    mov     al, 2
    ret
.question:
    inc     qword [rx_p]
    mov     al, 3
    ret
.brace:
    inc     qword [rx_p]
    mov     al, 4
    ret
.none:
    xor     al, al
    ret

; rx_interval: the counts inside braces. rax is the least, rdx the most, or
; minus one when there is no limit.
rx_interval:
    push    rbx
    push    r12
    mov     rbx, [rx_p]
    xor     r12, r12
.mindigit:
    movzx   eax, byte [rbx]
    sub     al, '0'
    cmp     al, 9
    ja      .mindone
    imul    r12, r12, 10
    movzx   ecx, al
    add     r12, rcx
    inc     rbx
    jmp     .mindigit
.mindone:
    mov     rdx, r12
    cmp     byte [rbx], ','
    jne     .close
    inc     rbx
    movzx   eax, byte [rbx]
    sub     al, '0'
    cmp     al, 9
    jbe     .maxdigits
    mov     rdx, -1
    jmp     .close
.maxdigits:
    xor     rdx, rdx
.maxdigit:
    movzx   eax, byte [rbx]
    sub     al, '0'
    cmp     al, 9
    ja      .close
    imul    rdx, rdx, 10
    movzx   ecx, al
    add     rdx, rcx
    inc     rbx
    jmp     .maxdigit
.close:
    cmp     byte [opt_E], 0
    jne     .plainclose
    cmp     byte [rbx], '\'
    jne     bad_regex
    cmp     byte [rbx + 1], '}'
    jne     bad_regex
    add     rbx, 2
    jmp     .stored
.plainclose:
    cmp     byte [rbx], '}'
    jne     bad_regex
    inc     rbx
.stored:
    mov     [rx_p], rbx
    mov     rax, r12
    pop     r12
    pop     rbx
    ret

; rx_at_bar: al = 1 when the cursor sits on an alternation marker.
rx_at_bar:
    mov     rcx, [rx_p]
    cmp     byte [opt_E], 0
    je      .basic
    cmp     byte [rcx], '|'
    je      .yes
    jmp     .no
.basic:
    cmp     byte [rcx], '\'
    jne     .no
    cmp     byte [rcx + 1], '|'
    je      .yes
.no:
    xor     al, al
    ret
.yes:
    mov     al, 1
    ret

rx_skip_bar:
    cmp     byte [opt_E], 0
    je      .basic
    inc     qword [rx_p]
    ret
.basic:
    add     qword [rx_p], 2
    ret

; rx_at_close: al = 1 when the cursor sits on a closing group marker.
rx_at_close:
    mov     rcx, [rx_p]
    cmp     byte [opt_E], 0
    je      .basic
    cmp     byte [rcx], ')'
    je      .yes
    jmp     .no
.basic:
    cmp     byte [rcx], '\'
    jne     .no
    cmp     byte [rcx + 1], ')'
    je      .yes
.no:
    xor     al, al
    ret
.yes:
    mov     al, 1
    ret

; ---------------------------------------------------------------------------
; rx_atom: one piece of a pattern.
; ---------------------------------------------------------------------------
rx_atom:
    push    rbx
    push    r12
    push    r13
    mov     rbx, [rx_p]
    movzx   eax, byte [rbx]
    test    al, al
    jz      .none
    cmp     al, '.'
    je      .any
    cmp     al, '['
    je      .bracket
    cmp     al, '^'
    je      .caret
    cmp     al, '$'
    je      .dollar
    cmp     al, '\'
    je      .escape
    cmp     byte [opt_E], 0
    je      .literal
    cmp     al, '('
    je      .group
.literal:
    inc     qword [rx_p]
    mov     rdi, N_CHAR
    call    node_new
    push    rax
    mov     rdi, rax
    call    node_at
    movzx   ecx, byte [rbx]
    cmp     byte [opt_i], 0
    je      .storechar
    push    rax
    mov     al, cl
    call    upper_al
    movzx   ecx, al
    pop     rax
.storechar:
    mov     [rax + ND_A], rcx
    pop     rax
    jmp     .out
.any:
    inc     qword [rx_p]
    mov     rdi, N_ANY
    call    node_new
    jmp     .out
.bracket:
    call    rx_bracket                  ;-> rax = which set of bytes
    mov     r12, rax
    mov     rdi, N_CLASS
    call    node_new
    mov     r13, rax
    mov     rdi, rax
    call    node_at
    mov     [rax + ND_A], r12
    mov     rax, r13
    jmp     .out
.caret:
    cmp     byte [opt_E], 0
    jne     .isanchor
    cmp     qword [rx_atstart], 0
    je      .literal
.isanchor:
    inc     qword [rx_p]
    mov     rdi, N_BOL
    call    node_new
    jmp     .out
.dollar:
    cmp     byte [opt_E], 0
    jne     .isend
    cmp     byte [rbx + 1], 0
    je      .isend
    push    rbx
    inc     qword [rx_p]
    call    rx_at_bar
    mov     r12b, al
    call    rx_at_close
    or      al, r12b
    pop     rbx
    dec     qword [rx_p]
    test    al, al
    jz      .literal
.isend:
    inc     qword [rx_p]
    mov     rdi, N_EOL
    call    node_new
    jmp     .out
.group:
    inc     qword [rx_p]
    jmp     .groupbody
.escape:
    movzx   eax, byte [rbx + 1]
    test    al, al
    jz      .literal
    cmp     al, '1'
    jb      .escother
    cmp     al, '9'
    ja      .escother
    add     qword [rx_p], 2
    mov     rdi, N_BACKREF
    call    node_new
    push    rax
    mov     rdi, rax
    call    node_at
    movzx   ecx, byte [rbx + 1]
    sub     rcx, '0'
    mov     [rax + ND_A], rcx
    pop     rax
    jmp     .out
.escother:
    cmp     byte [opt_E], 0
    jne     .escliteral
    cmp     al, '('
    jne     .escliteral
    add     qword [rx_p], 2
    jmp     .groupbody
.escliteral:
    inc     rbx
    add     qword [rx_p], 2
    mov     rdi, N_CHAR
    call    node_new
    push    rax
    mov     rdi, rax
    call    node_at
    movzx   ecx, byte [rbx]
    cmp     byte [opt_i], 0
    je      .storeesc
    push    rax
    mov     al, cl
    call    upper_al
    movzx   ecx, al
    pop     rax
.storeesc:
    mov     [rax + ND_A], rcx
    pop     rax
    jmp     .out

.groupbody:
    mov     r13, [rx_group]
    inc     qword [rx_group]
    mov     rdi, N_GSTART
    call    node_new
    mov     rbx, rax
    mov     rdi, rbx
    call    node_at
    mov     [rax + ND_A], r13
    call    rx_alt
    mov     r12, rax                    ;the chain inside the group
    call    rx_at_close
    test    al, al
    jz      bad_regex
    call    rx_skip_close
    mov     rdi, N_GEND
    call    node_new
    push    rax
    mov     rdi, rax
    call    node_at
    mov     [rax + ND_A], r13
    pop     r13                         ;the end marker
    test    r12, r12
    jnz     .joinbody
    mov     rdi, rbx
    call    node_at
    mov     [rax + ND_NEXT], r13
    jmp     .grouped
.joinbody:
    mov     rdi, rbx
    call    node_at
    mov     [rax + ND_NEXT], r12
    mov     rdi, r12
    call    chain_tail
    mov     rdi, rax
    call    node_at
    mov     [rax + ND_NEXT], r13
.grouped:
    mov     rax, rbx
    jmp     .out
.none:
    xor     rax, rax
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret

rx_skip_close:
    cmp     byte [opt_E], 0
    je      .basic
    inc     qword [rx_p]
    ret
.basic:
    add     qword [rx_p], 2
    ret


; ---------------------------------------------------------------------------
; rx_bracket: a bracket expression, kept as a bitmap of the bytes it accepts,
; so that matching one is a single bit test.
; ---------------------------------------------------------------------------
rx_bracket:
    push    rbx
    push    r12
    push    r13
    push    r14
    mov     r14, [classcount]
    cmp     r14, MAXCLASS
    jae     too_large
    inc     qword [classcount]
    imul    rdi, r14, 32
    add     rdi, classes
    mov     rsi, 32
    call    zero_bytes
    mov     rbx, [rx_p]
    inc     rbx
    xor     r13, r13                    ;whether the set is turned inside out
    cmp     byte [rbx], '^'
    jne     .nonegate
    mov     r13, 1
    inc     rbx
.nonegate:
    xor     r12, r12                    ;items taken so far
.item:
    movzx   eax, byte [rbx]
    test    al, al
    jz      bad_regex
    cmp     al, ']'
    jne     .notclose
    test    r12, r12
    jnz     .close
.notclose:
    cmp     al, '['
    jne     .plain
    movzx   eax, byte [rbx + 1]
    cmp     al, ':'
    je      .named
    cmp     al, '='
    je      .bracketed
    cmp     al, '.'
    je      .bracketed
.plain:
; a range needs a dash with something other than the closing bracket after it
    cmp     byte [rbx + 1], '-'
    jne     .single
    movzx   eax, byte [rbx + 2]
    test    al, al
    jz      .single
    cmp     al, ']'
    je      .single
    movzx   edi, byte [rbx]
    movzx   esi, byte [rbx + 2]
    mov     rdx, r14
    call    class_add_range
    add     rbx, 3
    inc     r12
    jmp     .item
.single:
    movzx   edi, byte [rbx]
    mov     rsi, rdi
    mov     rdx, r14
    call    class_add_range
    inc     rbx
    inc     r12
    jmp     .item
.bracketed:
; [=x=] and [.x.] stand for the single character between the markers
    movzx   edi, byte [rbx + 2]
    mov     rsi, rdi
    mov     rdx, r14
    call    class_add_range
    add     rbx, 5
    inc     r12
    jmp     .item
.named:
    lea     rdi, [rbx + 2]
    mov     rsi, r14
    call    class_add_named             ;-> rax = characters consumed
    add     rbx, rax
    inc     r12
    jmp     .item
.close:
    inc     rbx
    mov     [rx_p], rbx
    test    r13, r13
    jz      .done
    imul    rcx, r14, 32
    add     rcx, classes
    xor     rdx, rdx
.invert:
    cmp     rdx, 32
    jae     .done
    not     byte [rcx + rdx]
    inc     rdx
    jmp     .invert
.done:
    mov     rax, r14
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; class_add_range: the bytes rdi through rsi join set rdx, and their other
; case with them when the match is to ignore case.
class_add_range:
    push    rbx
    imul    rbx, rdx, 32
    add     rbx, classes
    mov     rcx, rdi
.byte:
    cmp     rcx, rsi
    ja      .out
    mov     rax, rcx
    call    class_set_bit
    cmp     byte [opt_i], 0
    je      .next
    mov     rax, rcx
    cmp     al, 'a'
    jb      .upper
    cmp     al, 'z'
    ja      .next
    sub     al, 32
    call    class_set_bit
    jmp     .next
.upper:
    cmp     al, 'A'
    jb      .next
    cmp     al, 'Z'
    ja      .next
    add     al, 32
    call    class_set_bit
.next:
    inc     rcx
    jmp     .byte
.out:
    pop     rbx
    ret

; class_set_bit: byte al joins the set whose bitmap starts at rbx.
class_set_bit:
    push    rcx
    push    rdx
    movzx   eax, al
    mov     rdx, rax
    shr     rdx, 3
    and     rax, 7
    mov     cl, al
    mov     al, 1
    shl     al, cl
    or      [rbx + rdx], al
    pop     rdx
    pop     rcx
    ret

; class_add_named: the named class at rdi joins set rsi. rax is how many
; characters of the pattern it took, counting the brackets and colons.
class_add_named:
    push    rbx
    push    r12
    push    r13
    push    r14
    mov     r12, rdi
    imul    rbx, rsi, 32
    add     rbx, classes
    xor     r13, r13
.len:
    movzx   eax, byte [r12 + r13]
    cmp     al, ':'
    je      .named
    test    al, al
    jz      bad_regex
    inc     r13
    jmp     .len
.named:
    xor     r14, r14                    ;the byte being considered
.byte:
    cmp     r14, 256
    jae     .done
    mov     rdi, r12
    mov     rsi, r13
    mov     rdx, r14
    call    in_named_class
    test    al, al
    jz      .nextbyte
    mov     rax, r14
    call    class_set_bit
    cmp     byte [opt_i], 0             ;and its other case
    je      .nextbyte
    mov     rdi, r12
    mov     rsi, r13
    mov     rdx, r14
    call    is_alpha_dl
    test    al, al
    jz      .nextbyte
    mov     rax, r14
    xor     al, 0x20
    call    class_set_bit
.nextbyte:
    inc     r14
    jmp     .byte
.done:
    lea     rax, [r13 + 4]              ;"[:" name ":]"
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; in_named_class: does byte rdx belong to the class named by the rsi
; characters at rdi?
in_named_class:
    push    rbx
    push    r12
    mov     rbx, rdi
    mov     r12, rsi
    mov     rdi, rbx
    mov     rsi, r12
    mov     rcx, cls_alpha
    call    name_is
    test    al, al
    jnz     .alpha
    mov     rcx, cls_digit
    call    name_is
    test    al, al
    jnz     .digit
    mov     rcx, cls_alnum
    call    name_is
    test    al, al
    jnz     .alnum
    mov     rcx, cls_upper
    call    name_is
    test    al, al
    jnz     .upper
    mov     rcx, cls_lower
    call    name_is
    test    al, al
    jnz     .lower
    mov     rcx, cls_space
    call    name_is
    test    al, al
    jnz     .space
    mov     rcx, cls_blank
    call    name_is
    test    al, al
    jnz     .blank
    mov     rcx, cls_punct
    call    name_is
    test    al, al
    jnz     .punct
    mov     rcx, cls_print
    call    name_is
    test    al, al
    jnz     .print
    mov     rcx, cls_graph
    call    name_is
    test    al, al
    jnz     .graph
    mov     rcx, cls_cntrl
    call    name_is
    test    al, al
    jnz     .cntrl
    mov     rcx, cls_xdigit
    call    name_is
    test    al, al
    jnz     .xdigit
    jmp     bad_regex
.alpha:
    call    is_alpha_dl
    jmp     .out
.digit:
    call    is_digit_dl
    jmp     .out
.alnum:
    call    is_alpha_dl
    test    al, al
    jnz     .out
    call    is_digit_dl
    jmp     .out
.upper:
    xor     al, al
    cmp     dl, 'A'
    jb      .out
    cmp     dl, 'Z'
    ja      .out
    mov     al, 1
    jmp     .out
.lower:
    xor     al, al
    cmp     dl, 'a'
    jb      .out
    cmp     dl, 'z'
    ja      .out
    mov     al, 1
    jmp     .out
.space:
    xor     al, al
    cmp     dl, WHITESPACE_SPACE
    je      .yes
    cmp     dl, 9
    jb      .out
    cmp     dl, 13
    jbe     .yes
    jmp     .out
.blank:
    xor     al, al
    cmp     dl, WHITESPACE_SPACE
    je      .yes
    cmp     dl, 9
    je      .yes
    jmp     .out
.punct:
    xor     al, al
    cmp     dl, 33
    jb      .out
    cmp     dl, 126
    ja      .out
    call    is_alpha_dl
    test    al, al
    jnz     .no
    call    is_digit_dl
    test    al, al
    jnz     .no
    mov     al, 1
    jmp     .out
.print:
    xor     al, al
    cmp     dl, 32
    jb      .out
    cmp     dl, 126
    ja      .out
    mov     al, 1
    jmp     .out
.graph:
    xor     al, al
    cmp     dl, 33
    jb      .out
    cmp     dl, 126
    ja      .out
    mov     al, 1
    jmp     .out
.cntrl:
    xor     al, al
    cmp     dl, 32
    jb      .yes
    cmp     dl, 127
    je      .yes
    jmp     .out
.xdigit:
    call    is_digit_dl
    test    al, al
    jnz     .out
    xor     al, al
    cmp     dl, 'a'
    jb      .xupper
    cmp     dl, 'f'
    jbe     .yes
    jmp     .out
.xupper:
    cmp     dl, 'A'
    jb      .out
    cmp     dl, 'F'
    jbe     .yes
    jmp     .out
.yes:
    mov     al, 1
    jmp     .out
.no:
    xor     al, al
.out:
    pop     r12
    pop     rbx
    ret

is_alpha_dl:
    xor     al, al
    cmp     dl, 'A'
    jb      .out
    cmp     dl, 'Z'
    jbe     .yes
    cmp     dl, 'a'
    jb      .out
    cmp     dl, 'z'
    ja      .out
.yes:
    mov     al, 1
.out:
    ret

is_digit_dl:
    xor     al, al
    cmp     dl, '0'
    jb      .out
    cmp     dl, '9'
    ja      .out
    mov     al, 1
.out:
    ret

; name_is: al = 1 when the rsi characters at rdi are exactly the name at rcx.
name_is:
    push    rbx
    xor     rbx, rbx
.byte:
    movzx   eax, byte [rcx + rbx]
    test    al, al
    jz      .ended
    cmp     rbx, rsi
    jae     .no
    cmp     al, [rdi + rbx]
    jne     .no
    inc     rbx
    jmp     .byte
.ended:
    cmp     rbx, rsi
    jne     .no
    mov     al, 1
    pop     rbx
    ret
.no:
    xor     al, al
    pop     rbx
    ret

zero_bytes:
    test    rsi, rsi
    jz      .out
    mov     byte [rdi], 0
    inc     rdi
    dec     rsi
    jmp     zero_bytes
.out:
    ret
