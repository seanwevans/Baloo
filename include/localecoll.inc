; include/localecoll.inc -- LC_COLLATE for localedef: the order of characters.
;
;   collate_category   read the category and make its file
; All elements are in one list, in their order, and a new one goes behind the cursor.
; An element has a list of others as its weight for each level. Only then do they
; get numbers, and the tables for bytes and for wide characters are made.
; Part of src/localedef.asm.

    %ifndef BALOO_LOCALECOLL_INC
    %define BALOO_LOCALECOLL_INC

; an element
    %define EL_NAME 0
    %define EL_MBS 8                    ;its bytes, or 0
    %define EL_WCS 16                   ;its wide characters, or 0
    %define EL_WEIGHTS 24               ;for each level: a list and its length
    %define EL_ORDER 32                 ;for each level: its number among bytes
    %define EL_FILE 40
    %define EL_LINE 48
    %define EL_SECTION 56
    %define EL_LAST 64
    %define EL_NEXT 72
    %define EL_MNEXT 80                 ;others with the same first byte
    %define EL_MLAST 88
    %define EL_WNEXT 96                 ;or the same first wide character
    %define EL_WLAST 104
    %define EL_NLEN 112
    %define EL_NMB 116
    %define EL_NWC 120
    %define EL_CHAR 124                 ;1 for a character
    %define EL_USED 128                 ;a bit for each level that it is a weight in
    %define EL_WCORDER 132
    %define EL_SEQ 136
    %define EL_SIZE 144

; a section
    %define SC_NAME 0
    %define SC_NLEN 8
    %define SC_FIRST 16
    %define SC_LAST 24
    %define SC_NEXT 32
    %define SC_RULES 40                 ;a byte for each level
    %define SC_INDEX 48
    %define SC_SIZE 56

    %define CO_LEVELS 32
    %define CO_ITSELF 1                 ;in a list of weights: the element of a range

    %define R_FORWARD 1
    %define R_BACKWARD 2
    %define R_POSITION 4

section .bss
    co_elems    resb MAP_SIZE           ;collating-element
    co_syms     resb MAP_SIZE           ;collating-symbol: to its element, or 0
    co_seq      resb MAP_SIZE           ;all others
    co_defined  resb MAP_SIZE           ;define: to 1, or 0 after undef
    co_known    resb MAP_SIZE           ;script
    co_start    resq 1
    co_cursor   resq 1
    co_rules    resq 1                  ;how many levels
    co_sections resq 1
    co_section  resq 1                  ;the current one
    co_undef    resb EL_SIZE
    co_range    resb EL_SIZE            ;the line with the dots
    co_unnamed  resb SC_SIZE
    co_symbols  resb SC_SIZE            ;for symbols before any order_start
    co_dots     resq 1                  ;the token, when such a line was the last
    co_first    resq 1
    co_else     resq 1                  ;1 to leave out else, 2 inside else
    co_codes    resq 1                  ;codepoint_collation
    co_maxseen  resq 1
    co_depth    resq 1
    co_heads    resq 256
    co_whead    resq 1                  ;the same for each wide character
    co_mbseq    resb 256
    co_need     resq 1                  ;something has no place in the order
    co_acts     resd CO_LEVELS          ;the next numbers
    co_wact     resq 1
    co_units    resq 1                  ;what co_chains looks at
    co_length   resq 1
    co_link_at  resq 1
    co_list     resq 3
    co_weight   resq 3                  ;vectors for the file
    co_extra    resq 3
    co_indirect resq 3
    co_hash     resq 1
    co_hsize    resq 1
    co_table    resb T3_SIZE
    co_wseq     resb T3_SIZE
    co_tablemb  resd 256

section .text

; ---- elements ---------------------------------------------------------------

; co_new: rsi, rdx = name -> rax = a new element
co_new:
    push    rdi
    mov     edi, EL_SIZE
    call    alloc
    mov     [rax + EL_NAME], rsi
    mov     [rax + EL_NLEN], edx
    push    qword [co_section]
    pop     qword [rax + EL_SECTION]
    pop     rdi
    ret

; co_lookup: rsi, rdx = name -> r8 = the character with this name or 0, r9 = its
; number or NO_UCS
co_lookup:
    call    char_by_name
    mov     r8, rax
    mov     r9d, NO_UCS
    test    rax, rax
    jz      .out
    mov     r9d, [rax + CH_UCS]
.out:
    ret

; co_encode: the element rax stands for the character r8, r9, when it has none
co_encode:
    cmp     qword [rax + EL_MBS], 0
    jne     .wide
    test    r8, r8
    jz      .wide
    lea     rcx, [r8 + CH_BYTES]
    mov     [rax + EL_MBS], rcx
    mov     ecx, [r8 + CH_COUNT]
    mov     [rax + EL_NMB], ecx
.wide:
    cmp     qword [rax + EL_WCS], 0
    jne     .out
    cmp     r9d, NO_UCS
    je      .out
    cmp     r9d, UCS_LIMIT
    jae     .out
    push    rax
    mov     edi, 8
    call    alloc
    mov     [rax], r9d
    mov     rcx, rax
    pop     rax
    mov     [rax + EL_WCS], rcx
    mov     dword [rax + EL_NWC], 1
.out:
    ret

; co_find: rsi, rdx = name of a weight -> rax = its element, which can be a new one
co_find:
    mov     rdi, co_seq
    call    map_find
    jnz     .value
    mov     rdi, co_syms
    call    map_find
    jz      .element
    mov     r10, [rax + ME_VALUE]       ;where its element is
    mov     rax, [r10]
    test    rax, rax
    jnz     .out
    call    co_new
    mov     [r10], rax
    ret
.element:
    mov     rdi, co_elems
    call    map_find
    jnz     .value
    call    co_new
    mov     dword [rax + EL_CHAR], 1
    push    rax
    mov     rcx, rax
    mov     rdi, co_seq
    call    map_add
    pop     rax
    ret
.value:
    mov     rax, [rax + ME_VALUE]
.out:
    ret

; co_name: eax = tk_symbol or tk_ucs -> rsi, rdx = the name. CF for other tokens.
co_name:
    cmp     eax, tk_symbol
    je      .symbol
    cmp     eax, tk_ucs
    jne     .no
    mov     eax, [tk_num]
co_code_name:                           ;the name of the character eax
    push    rcx
    mov     edx, eax
    mov     edi, 10
    call    alloc
    mov     byte [rax], 'U'
    push    rax
    mov     ecx, 8
    call    put_hex
    pop     rsi
    pop     rcx
    mov     edx, 9
    clc
    ret
co_name.symbol:
    mov     rsi, [tk_str]
    mov     rdx, [tk_len]
    clc
    ret
co_name.no:
    stc
    ret

; co_link: put the element rbx behind the cursor, which moves to it
co_link:
    mov     rax, [co_cursor]
    xor     ecx, ecx
    mov     [rbx + EL_LAST], rax
    test    rax, rax
    jz      .next
    mov     rcx, [rax + EL_NEXT]
    mov     [rax + EL_NEXT], rbx
    test    rcx, rcx
    jz      .next
    mov     [rcx + EL_LAST], rbx
.next:
    mov     [rbx + EL_NEXT], rcx
    cmp     qword [co_start], 0
    jne     .out
    mov     [co_start], rbx
.out:
    mov     [co_cursor], rbx
    ret

; co_unlink: take the element at the cursor away, which moves back
co_unlink:
    mov     rax, [co_cursor]
    test    rax, rax
    jz      .out
    mov     rcx, [rax + EL_NEXT]
    mov     rdx, [rax + EL_LAST]
    test    rcx, rcx
    jz      .last
    mov     [rcx + EL_LAST], rdx
.last:
    test    rdx, rdx
    jz      .start
    mov     [rdx + EL_NEXT], rcx
    jmp     .moved
.start:
    mov     [co_start], rcx
.moved:
    mov     [co_cursor], rdx
    xor     ecx, ecx
    mov     [rax + EL_NEXT], rcx
    mov     [rax + EL_LAST], rcx
.out:
    ret

; co_insert: put the element rdi behind the cursor, with the weights from the rest
; of the line. esi = 0, or the token when this line stands for a range.
co_insert:
    push    rbx
    push    rbp
    push    r12
    push    r13
    push    r14
    push    r15
    mov     rbx, rdi
    mov     r12d, esi
    push    qword [lx_name]
    pop     qword [rbx + EL_FILE]
    push    qword [lx_line]
    pop     qword [rbx + EL_LINE]
    mov     rcx, [co_section]
    test    rcx, rcx
    jnz     .section
    mov     rcx, co_symbols             ;after an error
    mov     [co_section], rcx
.section:
    mov     [rbx + EL_SECTION], rcx
    cmp     qword [rcx + SC_FIRST], 0
    jne     .has_first
    mov     [rcx + SC_FIRST], rbx
.has_first:
    mov     rax, [co_cursor]
    cmp     [rcx + SC_LAST], rax
    jne     .has_last
    mov     [rcx + SC_LAST], rbx
.has_last:
    call    co_link
    mov     edi, CO_LEVELS * 16
    cmp     qword [co_rules], 0
    je      .weights
    mov     rdi, [co_rules]
    shl     rdi, 4
.weights:
    call    alloc
    mov     [rbx + EL_WEIGHTS], rax
    mov     r13, rax
    xor     ebp, ebp                    ;the level
    mov     qword [lx_raw], 1           ;strings can have the names of elements
    call    lx_token
.level:
    cmp     eax, tk_eol
    je      .rest
    cmp     eax, tk_eof
    je      .rest
    cmp     eax, kw_IGNORE
    je      .ignore
    cmp     eax, tk_string
    je      .string
    call    co_name
    jnc     .name
    test    r12d, r12d
    jz      .syntax
    cmp     eax, tk_dots2
    jb      .syntax
    cmp     eax, tk_dots4
    ja      .syntax
    cmp     eax, r12d
    je      .dots
    lexerr  "the weights need the same dots as the name"
.dots:
    mov     r14d, CO_ITSELF
    jmp     .one
.ignore:
    xor     r14d, r14d
    jmp     .one
.name:
    call    co_find
    mov     r14, rax
.one:
    mov     rdi, r13
    mov     rax, r14
    call    .put
    jmp     .after

.string:                                ;characters, and names in < >
    mov     r14, [tk_str]
    mov     r15, [tk_len]
    add     r15, r14
    cmp     r14, r15
    jae     .empty
    lea     rdi, [r15 + 1]              ;as many as there are bytes are enough
    sub     rdi, r14
    shl     rdi, 3
    call    alloc
    mov     [r13], rax
.character:
    mov     rsi, r14
    mov     edx, 1
    inc     r14
    cmp     byte [rsi], '<'
    jne     .found
    inc     rsi
.name_end:
    cmp     r14, r15
    jae     .syntax
    mov     al, [r14]
    cmp     al, '>'
    je      .named
    cmp     al, [lx_esc]
    jne     .plain
    inc     r14
.plain:
    inc     r14
    jmp     .name_end
.named:
    mov     rdx, r14
    sub     rdx, rsi
    inc     r14
    cmp     rdx, 5
    jne     .found
    call    ucs_name
    jc      .found
    call    co_code_name
.found:
    call    co_find
    mov     rcx, [r13]
    mov     rdx, [r13 + 8]
    mov     [rcx + rdx*8], rax
    inc     qword [r13 + 8]
    cmp     r14, r15
    jb      .character
    jmp     .after
.empty:
    lexerr  "a weight must not be empty"
    jmp     .leave

.after:
    call    lx_token
    cmp     eax, tk_semi
    je      .semi
    cmp     eax, tk_eol
    je      .next
    cmp     eax, tk_eof
    je      .next
    jmp     .syntax
.semi:
    call    lx_token
.next:
    inc     rbp
    add     r13, 16
    cmp     rbp, [co_rules]
    jb      .level
    cmp     eax, tk_eol
    je      .rest
    cmp     eax, tk_eof
    je      .rest
    lexerr  "there are more weights than levels"
    jmp     .leave
.syntax:
    lexerr  "syntax error"
.leave:
    call    lx_skip
.rest:                                  ;without a weight it is the element itself
    cmp     rbp, [co_rules]
    jae     .out
    mov     rdi, r13
    mov     rax, rbx
    test    r12d, r12d
    jz      .itself
    mov     eax, CO_ITSELF
.itself:
    call    .put
    inc     rbp
    add     r13, 16
    jmp     .rest
.out:
    mov     qword [lx_raw], 0
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbp
    pop     rbx
    ret
.put:                                   ;rax alone is the weight at rdi
    push    rax
    push    rdi
    mov     edi, 8
    call    alloc
    pop     rdi
    pop     qword [rax]
    mov     [rdi], rax
    mov     qword [rdi + 8], 1
    ret

; co_placed: ZF clear when the element rax is in the order
co_placed:
    mov     rcx, [rax + EL_NEXT]
    or      rcx, [rax + EL_LAST]
    jnz     .out
    cmp     rax, [co_start]
    je      .placed
    cmp     rax, [co_cursor]
    je      .placed
    cmp     eax, eax
.out:
    ret
.placed:
    test    rax, rax
    ret

; co_there: say that the element rax has a place already
co_there:
    push    qword [rax + EL_NAME]
    pop     qword [tk_str]
    lexerr  "this has a place in the order already:", token
    ret

; co_value: a line that begins with the name rsi, rdx: put it behind the cursor. CF
; when it cannot be there.
co_value:
    push    rbx
    push    r12
    push    r13
    push    r14
    mov     r12, rsi
    mov     r13, rdx
    call    co_lookup
    test    r8, r8
    jnz     .character
    cmp     r9d, NO_UCS
    jne     .character
    mov     rdi, co_elems
    call    map_find
    jz      .symbol
    mov     rax, [rax + ME_VALUE]
    jmp     .have
.symbol:
    mov     rdi, co_syms
    call    map_find
    jz      .other
    mov     r14, [rax + ME_VALUE]
    mov     rax, [r14]
    test    rax, rax
    jnz     .have
    call    co_new
    mov     [r14], rax
    jmp     .have
.other:
    call    co_new
    push    rax
    mov     rcx, rax
    mov     rdi, co_seq
    call    map_add
    pop     rax
    jmp     .have
.character:
    push    r8
    push    r9
    mov     rdi, co_seq
    call    map_find
    jnz     .known
    call    co_new
    mov     dword [rax + EL_CHAR], 1
    push    rax
    mov     rcx, rax
    call    map_add
    pop     rax
    jmp     .encode
.known:
    mov     rax, [rax + ME_VALUE]
.encode:
    pop     r9
    pop     r8
    call    co_encode
.have:
    call    co_placed
    jnz     .there
    mov     rdi, rax
    xor     esi, esi
    call    co_insert
    clc
    jmp     .out
.there:
    call    co_there
    call    lx_skip
    stc
.out:
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; co_fill: the range that began at the cursor ends with the line whose name is rsi,
; rdx, or without one if rsi is 0
co_fill:
    push    rbx
    push    rbp
    push    r12
    push    r13
    push    r14
    mov     r14, [co_dots]
    mov     qword [co_dots], 0
    push    rsi
    push    rdx
    call    co_unlink
    pop     rdx
    pop     rsi
    mov     r12, [co_cursor]
    xor     r13d, r13d
    test    rsi, rsi
    jz      .ends
    call    co_value
    jc      .out
    mov     r13, [co_cursor]
    mov     [co_cursor], r12
.ends:
    cmp     r14d, tk_dots3
    je      .bytes
    test    r12, r12
    jz      .no_end
    test    r13, r13
    jz      .no_end
    mov     rax, [r12 + EL_NAME]
    mov     [cm_from], rax
    mov     eax, [r12 + EL_NLEN]
    mov     [cm_from + 8], rax
    mov     rax, [r13 + EL_NAME]
    mov     [cm_to], rax
    mov     eax, [r13 + EL_NLEN]
    mov     [cm_to + 8], rax
    mov     qword [cm_step], 1
    xor     eax, eax
    cmp     r14d, tk_dots4
    sete    al
    mov     [cm_dec], rax
    mov     qword [co_first], 1
    mov     rcx, .between
    call    each_name
    jmp     .end
.no_end:
    lexerr  "a range must be between two names"
.end:
    mov     [co_cursor], r13
    test    r13, r13
    jnz     .out
    mov     [co_cursor], r12
.out:
    pop     r14
    pop     r13
    pop     r12
    pop     rbp
    pop     rbx
    ret

.between:                               ;the name rsi, rdx, but not the two ends
    dec     qword [co_first]
    jz      .skip
    mov     rdi, [cm_to]
    mov     rcx, rdx
    push    rsi
    cmp     ecx, ecx
    repe    cmpsb
    pop     rsi
    je      .skip
    push    rbx
    mov     rdi, co_seq
    call    map_find
    jz      .new
    mov     rbx, [rax + ME_VALUE]
    mov     rax, rbx
    call    co_placed
    jnz     .is_there
    call    co_lookup
    mov     rax, rbx
    call    co_encode
    jmp     .place
.is_there:
    call    co_there
    jmp     .done
.new:
    call    co_lookup
    test    r8, r8
    jnz     .make
    cmp     r9d, NO_UCS
    je      .done
.make:
    call    co_new
    mov     dword [rax + EL_CHAR], 1
    mov     rbx, rax
    call    co_encode
.place:
    call    .weigh
.done:
    pop     rbx
.skip:
    clc
    ret

.weigh:                                 ;rbx gets the weights of the range, and its place
    push    qword [lx_name]
    pop     qword [rbx + EL_FILE]
    push    qword [lx_line]
    pop     qword [rbx + EL_LINE]
    push    qword [co_section]
    pop     qword [rbx + EL_SECTION]
    call    co_link
    mov     rdi, [co_rules]
    shl     rdi, 4
    call    alloc
    mov     [rbx + EL_WEIGHTS], rax
    mov     rdi, rax
    mov     rsi, [co_range + EL_WEIGHTS]
    xor     ecx, ecx
.weight:
    cmp     rcx, [co_rules]
    jae     .weighed
    mov     rax, [rsi]
    cmp     qword [rax], CO_ITSELF
    je      .itself
    mov     [rdi], rax
    mov     rax, [rsi + 8]
    mov     [rdi + 8], rax
    jmp     .next_weight
.itself:
    mov     rax, rbx
    call    co_insert.put
.next_weight:
    add     rsi, 16
    add     rdi, 16
    inc     ecx
    jmp     .weight
.weighed:
    ret

.bytes:                                 ;all characters between two sequences of bytes
    xor     eax, eax
    mov     [ct_scratch], rax
    mov     [ct_scratch + 8], rax
    mov     [ct_scratch + 16], rax
    mov     [ct_scratch + 24], rax
    xor     ebp, ebp
    test    r13, r13
    jz      .no_last
    cmp     qword [r13 + EL_MBS], 0
    je      .end
    mov     ebp, [r13 + EL_NMB]
    mov     rsi, [r13 + EL_MBS]
    mov     ecx, ebp
    mov     rdi, ct_scratch + 16
    rep     movsb
.no_last:
    test    r12, r12
    jz      .from_zero
    mov     rsi, [r12 + EL_MBS]
    test    rsi, rsi
    jz      .end
    mov     ecx, [r12 + EL_NMB]
    test    ebp, ebp
    jz      .length
    cmp     ecx, ebp
    jne     .lengths
.length:
    mov     ebp, ecx
    mov     rdi, ct_scratch
    rep     movsb
.up:
    mov     ecx, ebp
.carry:
    dec     ecx
    js      .end
    inc     byte [ct_scratch + rcx]
    jz      .carry
.from_zero:
    mov     rsi, ct_scratch
    mov     rdi, ct_scratch + 16
    mov     ecx, ebp
    cmp     ecx, ecx
    repe    cmpsb
    je      .end
    ja      .order
    mov     rdi, cm_codes
    mov     rsi, ct_scratch
    mov     edx, ebp
    call    map_find
    jz      .up
    mov     r8, [rax + ME_VALUE]
    mov     r9d, [r8 + CH_UCS]
    push    r8
    push    r9
    cmp     r9d, NO_UCS
    je      .own_name
    mov     eax, r9d
    call    co_code_name
    jmp     .named
.own_name:
    mov     rsi, [r8 + CH_NAME]
    mov     rdi, rsi
    call    text_end
    mov     rdx, rdi
    sub     rdx, rsi
.named:
    mov     rdi, co_seq
    call    map_find
    jz      .add
    mov     rax, [rax + ME_VALUE]
    call    co_placed
    jz      .set
.taken:
    pop     r9
    pop     r8
    call    co_there
    jmp     .up
.add:
    call    co_new
    mov     dword [rax + EL_CHAR], 1
    push    rax
    mov     rcx, rax
    call    map_add
    pop     rax
.set:
    pop     r9
    pop     r8
    mov     rbx, rax
    call    co_encode
    call    .weigh
    jmp     .up
.lengths:
    lexerr  "the ends of this range do not have as many bytes"
    jmp     .end
.order:
    lexerr  "the end of this range is before its beginning"
    jmp     .end

; ---- the source -------------------------------------------------------------

; co_read: rdi = file: read its LC_COLLATE. CF when it has none.
; r12d = where in it this is: 0 at the start, 1 after order_start, 2 after order_end,
; 3 after reorder-after, 4 after reorder-end, 5 after reorder-sections-after, 6 after
; reorder-sections-end; r13d = 1 when it began with a copy
co_read:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    xor     r12d, r12d
    xor     r13d, r13d
    inc     qword [co_depth]
    cmp     qword [co_depth], 50
    ja      .none
    mov     esi, kw_LC_COLLATE
    call    find_section
    jc      .none
.next:
    call    lx_token
.word:
    mov     ebx, eax
    cmp     eax, tk_eol
    je      .next
    cmp     eax, tk_eof
    je      .early
    cmp     eax, tk_symbol
    je      .symbol
    cmp     eax, tk_ucs
    je      .symbol
    cmp     eax, tk_dots2
    jb      .bad
    cmp     eax, tk_dots4
    jbe     .dots
    mov     rcx, .words
.search:
    mov     edx, [rcx]
    test    edx, edx
    jz      .bad
    cmp     edx, eax
    je      .jump
    add     rcx, 12
    jmp     .search
.jump:
    jmp     [rcx + 4]

    %macro coword 2
    dd      %1
    dq      %2
    %endmacro
    [section .rodata]
.words:
    coword  kw_copy, .copy
    coword  kw_END, .end
    coword  kw_codepoint_collation, .codepoints
    coword  kw_coll_weight_max, .max
    coword  kw_section_symbol, .section
    coword  kw_collating_element, .element
    coword  kw_collating_symbol, .new_symbol
    coword  kw_symbol_equivalence, .equivalent
    coword  kw_script, .script
    coword  kw_order_start, .order_start
    coword  kw_order_end, .order_end
    coword  kw_reorder_after, .reorder
    coword  kw_reorder_end, .reorder_end
    coword  kw_reorder_sections_after, .move_sections
    coword  kw_reorder_sections_end, .sections_end
    coword  kw_UNDEFINED, .undefined
    coword  kw_define, .define
    coword  kw_undef, .undef
    coword  kw_ifdef, .ifdef
    coword  kw_ifndef, .ifdef
    coword  kw_else, .else
    coword  kw_elifdef, .else
    coword  kw_elifndef, .else
    coword  kw_endif, .endif
    dd      0
section .text

.bad:
    lexerr  "syntax error"
.leave:
    call    lx_skip
    jmp     .next
.end_line:                              ;nothing more can follow
    call    lx_skip_all
    jmp     .next
.early:
    lexerr  "the file ends before the category does"
    jmp     .done
.none:
    stc
    jmp     .out

.end:
    cmp     r12d, 1
    je      .in_order
    cmp     r12d, 3
    je      .in_reorder
    cmp     r12d, 5
    je      .in_sections
    test    r12d, r12d
    jnz     .closed
    test    r13d, r13d
    jnz     .closed
    cmp     qword [co_codes], 0
    jne     .closed
    lexerr  "the category is empty"
    jmp     .closed
.in_order:
    lexerr  "order_end is missing"
    call    .range_end
    jmp     .closed
.in_reorder:
    lexerr  "reorder-end is missing"
    jmp     .closed
.in_sections:
    lexerr  "reorder-sections-end is missing"
.closed:
    mov     esi, kw_LC_COLLATE
    call    end_of
.done:
    clc
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

.range_end:                             ;a range is still open
    cmp     qword [co_dots], 0
    je      .no_range
    xor     esi, esi
    jmp     co_fill
.no_range:
    ret

.copy:
    call    copy_file
    jc      .leave
    mov     r13d, 1
    bts     qword [rax + SF_ORDER], 0
    jc      .next                       ;it is in the order already
    mov     r14, rax
    call    lx_push
    mov     rdi, r14
    call    co_read
    call    lx_pop
    jmp     .next

.codepoints:
    mov     qword [co_codes], 1
    jmp     .end_line
.max:
    test    r12d, r12d
    jnz     .bad
    call    lx_token
    cmp     eax, tk_number
    jne     .bad
    bts     qword [co_maxseen], 0
    jnc     .end_line
    lexerr  "coll_weight_max was there before"
    jmp     .end_line

; --- names

.section:                               ;section-symbol <name>
    test    r12d, r12d
    jnz     .bad
    call    lx_token
    cmp     eax, tk_symbol
    jne     .bad
    call    .find_section
    test    rax, rax
    jnz     .twice
    call    .make_section
    mov     rcx, [co_sections]
    mov     [rax + SC_NEXT], rcx
    mov     [co_sections], rax
    jmp     .end_line
.twice:
    lexerr  "this name was there before:", token
    jmp     .leave
.make_section:                          ;rax = a section with the name of the token
    mov     edi, SC_SIZE
    call    alloc
    mov     rcx, [tk_str]
    mov     [rax + SC_NAME], rcx
    mov     rcx, [tk_len]
    mov     [rax + SC_NLEN], rcx
    ret
.find_section:                          ;rax = the one with that name in the list, rcx =
    mov     rax, [co_sections]          ;the one before
    xor     ecx, ecx
.section_name:
    test    rax, rax
    jz      .section_out
    mov     rdi, [rax + SC_NAME]
    test    rdi, rdi
    jz      .next_section
    mov     rsi, [tk_str]
    push    rcx
    push    rax
    call    streq
    pop     rax
    pop     rcx
    je      .section_out
.next_section:
    mov     rcx, rax
    mov     rax, [rax + SC_NEXT]
    jmp     .section_name
.section_out:
    ret

.script:
    call    lx_token
    cmp     eax, tk_symbol
    jne     .bad
    call    .make_section
    mov     rcx, rax
    mov     rsi, [tk_str]
    mov     rdx, [tk_len]
    mov     rdi, co_known
    call    map_add
    jc      .twice
    jmp     .end_line

.element:                               ;collating-element <name> from "characters"
    test    r12d, ~2
    jnz     .bad
    call    lx_token
    cmp     eax, tk_symbol
    jne     .bad
    mov     r14, [tk_str]
    mov     r15, [tk_len]
    call    lx_token
    cmp     eax, kw_from
    jne     .bad
    call    lx_token
    cmp     eax, tk_string
    jne     .bad
    mov     rsi, r14
    mov     rdx, r15
    call    .is_new
    jc      .leave
    cmp     qword [tk_str], 0           ;the character set does not have it
    je      .end_line
    call    co_new
    mov     rcx, [tk_str]
    mov     [rax + EL_MBS], rcx
    mov     rcx, [tk_len]
    mov     [rax + EL_NMB], ecx
    mov     rcx, [tk_wide]
    mov     [rax + EL_WCS], rcx
    xor     edx, edx
.wide_length:
    inc     edx
    cmp     dword [rcx + rdx*4], 0
    jne     .wide_length
    mov     [rax + EL_NWC], edx
    mov     rcx, rax
    mov     rdx, r15
    mov     rdi, co_elems
    call    map_add
    jmp     .end_line
.is_new:                                ;CF when there is something with the name rsi, rdx
    mov     rdi, cm_names
    call    map_find
    jnz     .not_new
    mov     rdi, co_syms
    call    map_find
    jnz     .not_new
    mov     rdi, co_elems
    call    map_find
    jnz     .not_new
    clc
    ret
.not_new:
    mov     [tk_str], rsi
    lexerr  "this name was there before:", token
    stc
    ret

.new_symbol:                            ;collating-symbol <name>, or a range
    test    r12d, ~2
    jnz     .bad
    call    lx_token
    cmp     eax, tk_symbol
    jne     .bad
    push    qword [tk_str]
    pop     qword [cm_from]
    push    qword [tk_len]
    pop     qword [cm_from + 8]
    mov     qword [cm_to], 0
    mov     qword [cm_step], 1
    call    lx_token
    mov     rcx, .add_symbol
    cmp     eax, tk_eol
    je      .one_symbol
    xor     ecx, ecx
    cmp     eax, tk_dots4
    sete    cl
    mov     [cm_dec], rcx
    je      .to_symbol
    cmp     eax, tk_dots2
    jne     .bad
.to_symbol:
    call    lx_token
    cmp     eax, tk_symbol
    jne     .bad
    push    qword [tk_str]
    pop     qword [cm_to]
    push    qword [tk_len]
    pop     qword [cm_to + 8]
    mov     rcx, .add_symbol
    call    each_name
    jmp     .end_line
.one_symbol:
    call    each_name
    jmp     .next
.add_symbol:
    call    .is_new
    jc      .symbol_added
    mov     edi, 8
    call    alloc
    mov     rcx, rax
    mov     rdi, co_syms
    call    map_add
.symbol_added:
    clc
    ret

.equivalent:                            ;symbol-equivalence <new> <old>
    test    r12d, r12d
    jnz     .bad
    call    lx_token
    cmp     eax, tk_symbol
    jne     .bad
    mov     r14, [tk_str]
    mov     r15, [tk_len]
    call    lx_token
    cmp     eax, tk_symbol
    jne     .bad
    mov     rsi, [tk_str]
    mov     rdx, [tk_len]
    mov     rdi, co_syms
    call    map_find
    jz      .unknown
    mov     rcx, [rax + ME_VALUE]
    mov     rsi, r14
    mov     rdx, r15
    call    map_add
    jmp     .end_line
.unknown:
    lexerr  "this is not known:", token
    jmp     .leave

; --- conditions

.define:
    mov     r14d, 1
    jmp     .set_name
.undef:
    xor     r14d, r14d
.set_name:
    call    lx_token
    cmp     eax, tk_ident
    jne     .bad
    mov     rsi, [tk_str]
    mov     rdx, [tk_len]
    mov     rcx, r14
    mov     rdi, co_defined
    call    map_add
    mov     [rax + ME_VALUE], r14
    jmp     .end_line
.ifdef:
    call    lx_token
    cmp     eax, tk_ident
    jne     .bad
    call    lx_skip_all
    cmp     qword [co_else], 0
    jne     .nested
    mov     rsi, [tk_str]
    mov     rdx, [tk_len]
    mov     rdi, co_defined
    call    map_find
    jz      .is_defined
    mov     rax, [rax + ME_VALUE]
.is_defined:
    xor     ecx, ecx
    cmp     ebx, kw_ifdef
    sete    cl
    cmp     eax, ecx
    jne     .not_this
    mov     qword [co_else], 1
    jmp     .next
.not_this:
    xor     r14d, r14d
    call    .skip_to
    cmp     eax, kw_endif
    je      .next
    cmp     eax, kw_else
    jne     .other_part
    mov     qword [co_else], 2
    jmp     .next
.other_part:
    mov     ebx, kw_ifdef
    cmp     eax, kw_elifdef
    je      .ifdef
    mov     ebx, kw_ifndef
    cmp     eax, kw_elifndef
    je      .ifdef
    jmp     .word
.nested:
    lexerr  "conditions cannot be inside others"
    mov     r14d, 1
    call    .skip_to
    cmp     eax, kw_endif
    je      .next
    jmp     .word
.else:
    call    lx_skip
    cmp     qword [co_else], 1
    jne     .no_if
    mov     r14d, 1
    call    .skip_to
    cmp     eax, kw_endif
    jne     .word
    mov     qword [co_else], 0
    jmp     .next
.endif:
    call    lx_skip_all
    cmp     qword [co_else], 0
    mov     qword [co_else], 0
    jne     .next
.no_if:
    lexerr  "there is no ifdef or ifndef for this"
    jmp     .next

; .skip_to: leave lines out up to endif, or also to else if r14d is 0 -> eax = the
; word that ends this
.skip_to:
    call    lx_token
    cmp     eax, tk_eol
    je      .skip_to
    cmp     eax, tk_eof
    je      .skipped
    cmp     eax, kw_END
    je      .skipped
    cmp     eax, kw_endif
    je      .skipped_line
    cmp     eax, kw_ifdef
    je      .skip_nested
    cmp     eax, kw_ifndef
    je      .skip_nested
    test    r14d, r14d
    jnz     .skip_line
    cmp     eax, kw_else
    je      .skipped_line
    cmp     eax, kw_elifdef
    je      .skipped
    cmp     eax, kw_elifndef
    je      .skipped
.skip_line:
    call    lx_skip
    jmp     .skip_to
.skip_nested:
    lexerr  "conditions cannot be inside others"
    push    r14
    mov     r14d, 1
    call    lx_skip
    call    .skip_to
    pop     r14
    cmp     eax, kw_endif
    je      .skip_to
.skipped:
    ret
.skipped_line:
    push    rax
    call    lx_skip
    pop     rax
    ret

; --- the order

.order_start:
    cmp     r12d, 2
    ja      .bad
    call    .range_end
    mov     r12d, 1
    call    lx_token
    cmp     eax, tk_symbol
    je      .named_section
    mov     rcx, co_unnamed
    mov     [co_section], rcx
    cmp     rcx, [co_sections]
    je      .unnamed_twice
    cmp     qword [rcx + SC_RULES], 0
    jne     .unnamed_twice
    mov     rdx, [co_sections]
    mov     [rcx + SC_NEXT], rdx
    mov     [co_sections], rcx
    jmp     .directions
.unnamed_twice:
    push    rax
    lexerr  "there was an order without a name before"
    pop     rax
.directions:
    call    co_directions
    jmp     .next
.named_section:
    mov     rsi, [tk_str]
    mov     rdx, [tk_len]
    mov     rdi, co_known
    call    map_find
    jz      .unknown
    mov     rax, [rax + ME_VALUE]
    cmp     qword [rax + SC_FIRST], 0
    jne     .twice
    mov     rcx, [co_section]
    mov     [co_section], rax
    test    rcx, rcx
    jz      .first_section
    cmp     rcx, rax
    je      .section_rules
    mov     rdx, [rcx + SC_NEXT]
    mov     [rax + SC_NEXT], rdx
    mov     [rcx + SC_NEXT], rax
    jmp     .section_rules
.first_section:
    cmp     qword [co_sections], 0
    jne     .section_rules
    mov     [co_sections], rax
.section_rules:
    call    lx_token
    cmp     eax, tk_semi
    jne     .directions
    call    lx_token
    jmp     .directions
.order_end:
    cmp     r12d, 1
    jne     .bad
    call    .range_end
    mov     r12d, 2
    jmp     .end_line

.reorder:                               ;reorder-after <name>
    cmp     r12d, 1
    jne     .may_reorder
    lexerr  "order_end is missing"
    call    .range_end
    mov     r12d, 2
.may_reorder:
    cmp     r12d, 3
    ja      .bad
    test    r12d, r12d
    jnz     .reorder_name
    test    r13d, r13d
    jz      .bad
.reorder_name:
    mov     r12d, 3
    call    lx_token
    call    co_name
    jc      .bad
    mov     [tk_str], rsi
    mov     qword [co_cursor], 0
    mov     rdi, co_seq
    call    map_find
    jz      .reorder_symbol
    mov     rax, [rax + ME_VALUE]
    jmp     .reorder_here
.reorder_symbol:
    mov     rdi, co_syms
    call    map_find
    jz      .reorder_element
    mov     rax, [rax + ME_VALUE]
    mov     rax, [rax]
    jmp     .has_place
.reorder_element:
    mov     rdi, co_elems
    call    map_find
    jz      .unknown
    mov     rax, [rax + ME_VALUE]
.has_place:
    test    rax, rax
    jz      .no_place
    mov     rcx, [rax + EL_LAST]
    or      rcx, [rax + EL_NEXT]
    jnz     .reorder_here
.no_place:
    lexerr  "this does not have a place in the order:", token
    jmp     .leave
.reorder_here:
    mov     [co_cursor], rax
    jmp     .end_line
.reorder_end:
    cmp     r12d, 3
    jne     .bad
    call    .range_end
    mov     r12d, 4
    jmp     .end_line

.move_sections:                         ;reorder-sections-after <name>
    cmp     r12d, 1
    je      .no_order_end
    cmp     r12d, 3
    je      .no_reorder_end
    cmp     r12d, 2
    je      .may_move
    cmp     r12d, 4
    je      .may_move
    jmp     .bad
.no_order_end:
    lexerr  "order_end is missing"
    call    .range_end
    jmp     .may_move
.no_reorder_end:
    lexerr  "reorder-end is missing"
.may_move:
    mov     r12d, 5
    call    lx_token
    cmp     eax, tk_symbol
    jne     .bad
    call    .find_section
    test    rax, rax
    jz      .unknown
    mov     [co_section], rax
    jmp     .end_line
.sections_end:
    cmp     r12d, 5
    jne     .bad
    mov     r12d, 6
    jmp     .end_line
.move_section:                          ;<name>, maybe with rules
    cmp     ebx, tk_symbol
    jne     .bad
    call    .find_section
    test    rax, rax
    jz      .unknown
    mov     rdx, [co_section]
    cmp     rax, rdx
    je      .moved
    mov     rdi, [rax + SC_NEXT]
    test    rcx, rcx
    jz      .was_first
    mov     [rcx + SC_NEXT], rdi
    jmp     .taken_out
.was_first:
    mov     [co_sections], rdi
.taken_out:
    mov     rdi, [rdx + SC_NEXT]
    mov     [rax + SC_NEXT], rdi
    mov     [rdx + SC_NEXT], rax
    mov     [co_section], rax
.moved:
    call    lx_token
    cmp     eax, tk_eol
    je      .next
    cmp     eax, tk_eof
    je      .next
    cmp     eax, tk_semi
    jne     .directions
    call    lx_token
    jmp     .directions

.undefined:
    cmp     r12d, 1
    jne     .bad
    cmp     qword [co_dots], 0
    je      .undefined_here
    lexerr  "a range cannot end with UNDEFINED"
    call    co_unlink
    mov     qword [co_dots], 0
.undefined_here:
    mov     rax, co_undef
    call    co_placed
    jnz     .undefined_twice
    mov     rdi, rax
    xor     esi, esi
    call    co_insert
    jmp     .next
.undefined_twice:
    call    co_there
    jmp     .leave

.dots:
    cmp     qword [co_dots], 0
    jne     .bad
    cmp     r12d, 3
    je      .dots_here
    cmp     r12d, 1
    ja      .bad
.dots_here:
    cmp     qword [co_section], 0
    je      .bad
    mov     [co_dots], rbx
    mov     rdi, co_range
    mov     esi, ebx
    call    co_insert
    jmp     .next

.symbol:
    cmp     r12d, 5
    je      .move_section
    cmp     r12d, 3
    ja      .bad
    cmp     r12d, 2
    je      .bad
    mov     eax, ebx
    call    co_name
    mov     r14, rsi
    mov     r15, rdx
    test    r12d, r12d
    jz      .at_start
    cmp     r12d, 3
    je      .moving
.insert:
    mov     rsi, r14
    mov     rdx, r15
    cmp     qword [co_dots], 0
    jne     .range
    call    co_value
    jmp     .next
.range:
    call    co_fill
    jmp     .next

.at_start:                              ;only a symbol can be before order_start
    cmp     ebx, tk_symbol
    jne     .bad
    mov     rdi, co_seq
    call    map_find
    jz      .start_symbol
    mov     rax, [rax + ME_VALUE]
    cmp     dword [rax + EL_CHAR], 0
    jne     .bad
    jmp     .move
.start_symbol:
    mov     rdi, co_syms
    call    map_find
    jz      .bad
    cmp     qword [co_sections], 0
    jne     .insert
    mov     rax, co_symbols
    mov     [co_sections], rax
    mov     [co_section], rax
    jmp     .insert

.moving:
    cmp     qword [co_cursor], 0
    je      .leave
    cmp     qword [co_dots], 0
    jne     .insert
    mov     rdi, co_seq
    call    map_find
    jz      .moving_symbol
    mov     rax, [rax + ME_VALUE]
    jmp     .move
.moving_symbol:
    mov     rdi, co_syms
    call    map_find
    jz      .moving_element
    mov     rax, [rax + ME_VALUE]
    mov     rax, [rax]
    test    rax, rax
    jnz     .move
.moving_element:
    mov     rdi, co_elems
    call    map_find
    jz      .insert
    mov     rax, [rax + ME_VALUE]
    mov     rcx, [rax + EL_LAST]
    or      rcx, [rax + EL_NEXT]
    jnz     .move
    cmp     rax, [co_start]
    jne     .insert
.move:                                  ;take the element rax from its place
    mov     rdi, rax
    mov     rcx, [rdi + EL_NEXT]
    mov     rdx, [rdi + EL_LAST]
    test    rdx, rdx
    jz      .from_start
    mov     [rdx + EL_NEXT], rcx
    jmp     .from_next
.from_start:
    test    rcx, rcx                    ;or it is not in the list at all
    jnz     .new_start
    cmp     rdi, [co_start]
    jne     .from_next
.new_start:
    mov     [co_start], rcx
.from_next:
    test    rcx, rcx
    jz      .from_section
    mov     [rcx + EL_LAST], rdx
.from_section:
    cmp     rdi, [co_cursor]
    jne     .cursor_stays
    mov     [co_cursor], rdx
.cursor_stays:
    mov     rax, [rdi + EL_SECTION]
    test    rax, rax
    jz      .place
    cmp     rdi, [rax + SC_FIRST]
    jne     .not_first
    cmp     rdi, [rax + SC_LAST]
    jne     .first_moves
    xor     ecx, ecx
    mov     [rax + SC_LAST], rcx
.first_moves:
    mov     [rax + SC_FIRST], rcx
    jmp     .place
.not_first:
    cmp     rdi, [rax + SC_LAST]
    jne     .place
    mov     [rax + SC_LAST], rdx
.place:
    xor     esi, esi
    call    co_insert
    jmp     .next

; co_directions: eax = the first token of the rules for the current section: read
; them
co_directions:
    push    rbx
    push    rbp
    push    r12
    mov     ebp, eax
    mov     edi, CO_LEVELS
    call    alloc
    mov     r12, rax
    mov     rcx, [co_section]
    mov     [rcx + SC_RULES], rax
    xor     ebx, ebx
.rule:
    mov     ecx, R_FORWARD
    cmp     ebp, kw_forward
    je      .set
    mov     ecx, R_BACKWARD
    cmp     ebp, kw_backward
    je      .set
    mov     ecx, R_POSITION
    cmp     ebp, kw_position
    jne     .bad
.set:
    movzx   eax, byte [r12 + rbx]
    or      ecx, eax
    cmp     ecx, eax
    je      .bad                        ;twice
    mov     [r12 + rbx], cl
    and     ecx, R_FORWARD | R_BACKWARD
    cmp     ecx, R_FORWARD | R_BACKWARD
    je      .bad
    call    lx_token
    cmp     eax, tk_comma
    je      .more
    cmp     byte [r12 + rbx], R_POSITION
    jne     .level
    mov     byte [r12 + rbx], R_POSITION | R_FORWARD
.level:
    inc     ebx
    cmp     eax, tk_eol
    je      .done
    cmp     eax, tk_eof
    je      .done
    cmp     eax, tk_semi
    jne     .bad
    cmp     ebx, CO_LEVELS
    jae     .many
    cmp     qword [co_rules], 0
    je      .more
    cmp     rbx, [co_rules]
    jae     .many
.more:
    call    lx_token
    mov     ebp, eax
    cmp     eax, tk_eol
    je      .bad_line
    cmp     eax, tk_eof
    jne     .rule
.bad_line:
    lexerr  "syntax error"
    jmp     .done
.bad:
    lexerr  "syntax error"
    cmp     ebp, tk_eol
    je      .done
    call    lx_skip
    jmp     .done
.many:
    lexerr  "there are more rules than levels"
    call    lx_skip
.done:
    test    ebx, ebx
    jnz     .some
    inc     ebx
    mov     byte [r12], R_FORWARD
.some:
    cmp     qword [co_rules], 0
    jne     .compare
    mov     [co_rules], rbx
.compare:
    cmp     rbx, [co_rules]
    jae     .out
    lexerr  "there are fewer rules than levels"
.fill:
    mov     byte [r12 + rbx], R_FORWARD
    inc     ebx
    cmp     rbx, [co_rules]
    jb      .fill
.out:
    pop     r12
    pop     rbp
    pop     rbx
    ret

; ---- numbers for the elements -----------------------------------------------

; co_same: say that the elements rax and rbx have the same encoding
co_same:
    push    rax
    call    co_at
    lexerr  "this has the same encoding as another one:", token
    mov     rax, rbx
    call    co_at
    lexerr  "this is the other one:", token
    pop     rax
    ret

; co_at: the next message is for the element rax
co_at:
    push    qword [rax + EL_FILE]
    pop     qword [lx_name]
    push    qword [rax + EL_LINE]
    pop     qword [lx_line]
    push    qword [rax + EL_NAME]
    pop     qword [tk_str]
    ret

; co_used: which elements the weights of those with bytes need
co_used:
    push    rbx
    push    rbp
    push    r12
    push    r13
    mov     rbx, [co_start]
.element:
    test    rbx, rbx
    jz      .out
    cmp     qword [rbx + EL_MBS], 0
    je      .next
    mov     r12, [rbx + EL_WEIGHTS]
    xor     ebp, ebp
.level:
    cmp     rbp, [co_rules]
    jae     .next
    mov     r13, [r12]
    mov     rcx, [r12 + 8]
.weight:
    test    rcx, rcx
    jz      .next_level
    mov     rax, [r13]
    test    rax, rax
    jz      .next_weight
    cmp     qword [rax + EL_WEIGHTS], 0
    je      .none
    bts     dword [rax + EL_USED], ebp
    jmp     .next_weight
.none:
    push    rcx
    push    rax
    mov     rax, rbx
    call    co_at
    pop     rax
    push    qword [rax + EL_NAME]
    pop     qword [tk_str]
    lexerr  "this does not have a place in the order:", token
    pop     rcx
    mov     qword [r13], co_undef
    mov     qword [co_need], 1
.next_weight:
    add     r13, 8
    dec     rcx
    jmp     .weight
.next_level:
    add     r12, 16
    inc     ebp
    jmp     .level
.next:
    mov     rbx, [rbx + EL_NEXT]
    jmp     .element
.out:
    pop     r13
    pop     r12
    pop     rbp
    pop     rbx
    ret

; co_number: number the levels of the element rbx that edx has bits for
co_number:
    push    rdx
    mov     rdi, [co_rules]
    shl     rdi, 2
    call    alloc
    pop     rdx
    mov     [rbx + EL_ORDER], rax
    xor     ecx, ecx
.level:
    cmp     rcx, [co_rules]
    jae     .out
    bt      edx, ecx
    jnc     .next
    mov     esi, [co_acts + rcx*4]
    mov     [rax + rcx*4], esi
    inc     dword [co_acts + rcx*4]
.next:
    inc     ecx
    jmp     .level
.out:
    ret

; co_chains: link all elements with the same first unit: long ones first, and of the
; same length those with greater values first. rdi = place of the first for each unit,
; and esi = EL_MBS, edx = EL_NMB, ecx = EL_MNEXT, or esi = EL_WCS and so on
co_chains:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    mov     r15, rdi
    mov     [co_units], rsi
    mov     [co_length], rdx
    mov     [co_link_at], rcx
    mov     qword [co_list + 8], 0
    mov     rbx, [co_start]
.element:
    test    rbx, rbx
    jz      .sort
    mov     rax, [co_units]
    mov     rax, [rbx + rax]
    test    rax, rax
    jz      .next
    cmp     dword [co_units], EL_WCS
    jne     .add
    cmp     dword [rax], UCS_LIMIT
    jae     .next
.add:
    mov     rdi, co_list
    mov     esi, 8
    call    vec_room
    mov     [rax], rbx
.next:
    mov     rbx, [rbx + EL_NEXT]
    jmp     .element
.sort:
    mov     rdi, [co_list]
    mov     rsi, [co_list + 8]
    shr     rsi, 3
    jz      .out
    lea     r13, [rsi*8]
    mov     rdx, co_compare
    call    msort
    mov     r12, rax
    add     r13, rax
    xor     r14d, r14d                  ;the one before
.link:
    cmp     r12, r13
    jae     .out
    mov     rbx, [r12]
    add     r12, 8
    mov     rdi, rbx
    call    co_unit
    mov     ecx, eax
    test    r14, r14
    jz      .first
    mov     rdi, r14
    call    co_unit
    cmp     eax, ecx
    jne     .first
    push    rcx
    mov     rdi, r14
    mov     rsi, rbx
    call    co_compare
    pop     rcx
    je      .same
    mov     rax, [co_link_at]
    mov     [r14 + rax], rbx
    mov     [rbx + rax + 8], r14
    jmp     .linked
.same:
    mov     rax, r14
    call    co_same
    jmp     .link
.first:
    mov     [r15 + rcx*8], rbx
.linked:
    mov     r14, rbx
    jmp     .link
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; co_unit: eax = the first unit of the element rdi
co_unit:
    mov     rax, [co_units]
    mov     rax, [rdi + rax]
    cmp     dword [co_units], EL_WCS
    je      .wide
    movzx   eax, byte [rax]
    ret
.wide:
    mov     eax, [rax]
    ret

; co_compare: "above" when the element rdi comes after rsi in the lists
co_compare:
    call    co_unit
    mov     ecx, eax
    xchg    rdi, rsi
    call    co_unit
    cmp     ecx, eax
    jne     .out
    mov     rdx, [co_length]            ;rsi and rdi are the other way round now
    mov     ecx, [rdi + rdx]
    cmp     ecx, [rsi + rdx]
    jne     .out
    mov     rdx, [co_units]
    mov     rdi, [rdi + rdx]
    mov     rsi, [rsi + rdx]
    cmp     edx, EL_WCS
    je      .wide
.byte:
    mov     al, [rdi]
    cmp     al, [rsi]
    jne     .out
    inc     rdi
    inc     rsi
    dec     ecx
    jnz     .byte
    ret
.wide:
    mov     eax, [rdi]
    cmp     eax, [rsi]
    jne     .out
    add     rdi, 4
    add     rsi, 4
    dec     ecx
    jnz     .wide
.out:
    ret

co_finish:
    push    rbx
    push    rbp
    push    r12
    push    r13
    push    r14
    mov     r12, [co_section]           ;position must be the same everywhere
    mov     r12, [r12 + SC_RULES]
    mov     rbx, [co_sections]
.section:
    test    rbx, rbx
    jz      .positions
    mov     rsi, [rbx + SC_RULES]
    test    rsi, rsi
    jz      .next_section
    test    r12, r12
    jz      .next_section
    xor     ecx, ecx
.position:
    mov     al, [rsi + rcx]
    xor     al, [r12 + rcx]
    test    al, R_POSITION
    jnz     .differ
    inc     ecx
    cmp     rcx, [co_rules]
    jb      .position
.next_section:
    mov     rbx, [rbx + SC_NEXT]
    jmp     .section
.differ:
    mov     qword [lx_name], 0
    lexerr  "LC_COLLATE: all sections must have position in the same levels"
.positions:
    call    co_used
    mov     rdi, co_acts
    mov     eax, 2
    mov     ecx, CO_LEVELS
    rep     stosd
    mov     qword [co_wact], 2
    xor     r12d, r12d                  ;the places among bytes and wide characters
    xor     r13d, r13d
    mov     rbx, [co_start]
.element:
    test    rbx, rbx
    jz      .heads
    mov     edx, [rbx + EL_USED]
    test    edx, edx
    jz      .numbered
    call    co_number
.numbered:
    cmp     dword [rbx + EL_USED], 0
    je      .places
    mov     rax, [co_wact]
    mov     [rbx + EL_WCORDER], eax
    inc     qword [co_wact]
.places:
    cmp     dword [rbx + EL_CHAR], 0
    je      .no_character
    cmp     dword [rbx + EL_NMB], 1
    jne     .wide_place
    mov     rsi, [rbx + EL_MBS]
    movzx   eax, byte [rsi]
    mov     [co_mbseq + rax], r12b
    inc     r12d
    jmp     .wide_place
.no_character:
    cmp     qword [rbx + EL_MBS], 0
    je      .next
    cmp     qword [rbx + EL_WEIGHTS], 0
    je      .next
.wide_place:
    mov     [rbx + EL_SEQ], r13d
    inc     r13d
.next:
    mov     rbx, [rbx + EL_NEXT]
    jmp     .element

.heads:
    mov     rdi, co_heads
    mov     esi, EL_MBS
    mov     edx, EL_NMB
    mov     ecx, EL_MNEXT
    call    co_chains
    mov     ecx, 1
.head:
    cmp     qword [co_heads + rcx*8], 0
    jne     .next_head
    mov     qword [co_heads + rcx*8], co_undef
    mov     qword [co_need], 1
.next_head:
    inc     ecx
    cmp     ecx, 256
    jb      .head

    mov     edi, UCS_LIMIT * 8
    call    xalloc
    mov     [co_whead], rax
    mov     rdi, rax
    mov     esi, EL_WCS
    mov     edx, EL_NWC
    mov     ecx, EL_WNEXT
    call    co_chains
    mov     rdi, co_wseq
    mov     eax, 6
    mov     ecx, 10
    mov     edx, 4
    mov     esi, -1
    call    t3_init
    mov     rbx, [co_start]
.wide:
    test    rbx, rbx
    jz      .undefined
    mov     rsi, [rbx + EL_WCS]
    test    rsi, rsi
    jz      .next_wide
    mov     r14d, [rsi]
    cmp     r14d, UCS_LIMIT
    jae     .next_wide
    cmp     dword [rbx + EL_CHAR], 0
    je      .next_wide
    mov     rdi, co_wseq
    mov     eax, r14d
    mov     edx, [rbx + EL_SEQ]
    call    t3_set
.next_wide:
    mov     rbx, [rbx + EL_NEXT]
    jmp     .wide

.undefined:                             ;without a place it comes last
    mov     rbx, co_undef
    cmp     qword [rbx + EL_FILE], 0
    jne     .rules
    cmp     qword [co_need], 0
    je      .undefined_wide
    mov     edx, -1
    call    co_number
.undefined_wide:
    mov     rax, [co_wact]
    mov     [rbx + EL_WCORDER], eax
    inc     qword [co_wact]

.rules:                                 ;sections with the same rules share them
    xor     ebp, ebp
    mov     rbx, [co_sections]
.rule:
    test    rbx, rbx
    jz      .out
    mov     rsi, [rbx + SC_RULES]
    test    rsi, rsi
    jz      .next_rule
    mov     r12, [co_sections]
.other:
    cmp     r12, rbx
    je      .new_rule
    mov     rdi, [r12 + SC_RULES]
    test    rdi, rdi
    jz      .next_other
    push    rsi
    mov     rcx, [co_rules]
    repe    cmpsb
    pop     rsi
    je      .same_rule
.next_other:
    mov     r12, [r12 + SC_NEXT]
    jmp     .other
.new_rule:
    mov     [rbx + SC_INDEX], rbp
    inc     ebp
    jmp     .next_rule
.same_rule:
    mov     rax, [r12 + SC_INDEX]
    mov     [rbx + SC_INDEX], rax
.next_rule:
    mov     rbx, [rbx + SC_NEXT]
    jmp     .rule
.out:
    pop     r14
    pop     r13
    pop     r12
    pop     rbp
    pop     rbx
    ret

; ---- the file ---------------------------------------------------------------

; co_byte, co_long: al or eax to the vector rdi
co_byte:
    push    rsi
    mov     dl, al
    mov     esi, 1
    call    vec_room
    mov     [rax], dl
    pop     rsi
    ret
co_long:
    push    rsi
    mov     edx, eax
    mov     esi, 4
    call    vec_room
    mov     [rax], edx
    pop     rsi
    ret

; co_pad: the vector rdi gets a length that 4 divides
co_pad:
    mov     rsi, [rdi + 8]
    neg     rsi
    and     esi, 3
    jz      .out
    xor     eax, eax
    call    co_byte
    jmp     co_pad
.out:
    ret

; co_result: the place eax of weights, with the rules for the element rbx
co_result:
    mov     rcx, [rbx + EL_SECTION]
    test    rcx, rcx
    jz      .out
    mov     ecx, [rcx + SC_INDEX]
    and     ecx, 0x7F
    shl     ecx, 24
    or      eax, ecx
.out:
    ret

; co_put: the weights of the element rbx for bytes -> eax = where they are
co_put:
    xor     eax, eax
    cmp     rbx, co_undef
    je      .undefined
    push    rbp
    push    r12
    push    r13
    push    r14
    push    r15
    mov     r15, [co_weight + 8]
    mov     r12, [rbx + EL_WEIGHTS]
    xor     ebp, ebp
.level:
    cmp     rbp, [co_rules]
    jae     .done
    mov     r13, [r12]
    mov     r14, [r12 + 8]
    mov     rdi, co_weight
    push    qword [rdi + 8]             ;the length comes here
    xor     eax, eax
    call    co_byte
.weight:
    test    r14, r14
    jz      .length
    mov     rcx, [r13]
    add     r13, 8
    dec     r14
    test    rcx, rcx
    jz      .weight
    mov     rcx, [rcx + EL_ORDER]
    xor     eax, eax
    test    rcx, rcx
    jz      .encode
    mov     eax, [rcx + rbp*4]
.encode:
    call    .number
    jmp     .weight
.length:
    pop     rcx
    mov     rax, [co_weight + 8]
    sub     rax, rcx
    dec     eax
    add     rcx, [co_weight]
    mov     [rcx], al
    add     r12, 16
    inc     ebp
    jmp     .level
.done:
    mov     eax, r15d
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbp
    jmp     co_result
.undefined:
    ret
.number:                                ;eax like a character in UTF-8, up to 6 bytes
    cmp     eax, 0x80
    jb      co_byte
    mov     r8d, eax
    mov     r9d, 2
.size:
    cmp     r9d, 6
    jae     .sized
    lea     ecx, [r9 + r9*4 + 1]
    mov     eax, r8d
    shr     eax, cl
    jz      .sized
    inc     r9d
    jmp     .size
.sized:
    mov     esi, r9d
    call    vec_room
    mov     r10, rax
    mov     ecx, r9d
    mov     r11d, 0xFF00
    shr     r11d, cl
.six:
    dec     ecx
    jz      .lead
    mov     eax, r8d
    and     eax, 0x3F
    or      eax, 0x80
    mov     [r10 + rcx], al
    shr     r8d, 6
    jmp     .six
.lead:
    mov     eax, r11d
    or      eax, r8d
    mov     [r10], al
    ret

; co_wput: the same for wide characters
co_wput:
    xor     eax, eax
    cmp     rbx, co_undef
    je      co_put.undefined
    push    rbp
    push    r12
    push    qword [co_weight + 8]
    mov     r12, [rbx + EL_WEIGHTS]
    xor     ebp, ebp
.level:
    cmp     rbp, [co_rules]
    jae     .done
    mov     rdi, co_weight
    push    qword [rdi + 8]
    xor     eax, eax
    call    co_long
    mov     rsi, [r12]
    mov     r8, [r12 + 8]
    xor     r9d, r9d
.weight:
    test    r8, r8
    jz      .length
    lodsq
    dec     r8
    test    rax, rax
    jz      .weight
    inc     r9d
    mov     eax, [rax + EL_WCORDER]
    call    co_long
    jmp     .weight
.length:
    pop     rcx
    add     rcx, [co_weight]
    mov     [rcx], r9d
    add     r12, 16
    inc     ebp
    jmp     .level
.done:
    pop     rax
    shr     rax, 2
    pop     r12
    pop     rbp
    jmp     co_result

; co_follows: ZF when the element after rbx in its list has the character just before
; that of rbx, and all before that are the same
co_follows:
    mov     rax, [rbx + EL_MNEXT]
    test    rax, rax
    jz      .no
    mov     ecx, [rbx + EL_NMB]
    cmp     ecx, [rax + EL_NMB]
    jne     .no
    mov     rsi, [rbx + EL_MBS]
    mov     rdi, [rax + EL_MBS]
    dec     ecx
    cmp     ecx, ecx
    repe    cmpsb
    jne     .no
    movsx   eax, byte [rsi]             ;as in GNU, with signs
    movsx   edi, byte [rdi]
    inc     edi
    cmp     eax, edi
    ret
.no:
    or      eax, 1
    ret
co_wfollows:
    mov     rax, [rbx + EL_WNEXT]
    test    rax, rax
    jz      co_follows.no
    mov     ecx, [rbx + EL_NWC]
    cmp     ecx, [rax + EL_NWC]
    jne     co_follows.no
    mov     rsi, [rbx + EL_WCS]
    mov     rdi, [rax + EL_WCS]
    dec     ecx
    cmp     ecx, ecx
    repe    cmpsd
    jne     co_follows.no
    mov     eax, [rsi]
    mov     edi, [rdi]
    inc     edi
    cmp     eax, edi
    ret

; co_tail: the bytes of the element rbx after the first
co_tail:
    mov     rsi, [rbx + EL_MBS]
    mov     ecx, [rbx + EL_NMB]
    mov     rdi, co_extra
.next:
    dec     ecx
    jle     .out
    inc     rsi
    mov     al, [rsi]
    call    co_byte
    jmp     .next
.out:
    ret
co_wtail:
    mov     rsi, [rbx + EL_WCS]
    mov     ecx, [rbx + EL_NWC]
    mov     rdi, co_extra
.next:
    dec     ecx
    jle     co_tail.out
    add     rsi, 4
    mov     eax, [rsi]
    call    co_long
    jmp     .next

; co_minus: the negative place in the vector rsi, in words, to co_extra
co_minus:
    mov     rax, [rsi + 8]
    shr     rax, 2
    neg     eax
    mov     rdi, co_extra
    jmp     co_long

; co_head: the list of the elements with one first byte, rbx -> eax = for the table
co_head:
    cmp     qword [rbx + EL_MNEXT], 0
    jne     .list
    cmp     dword [rbx + EL_NMB], 1
    jbe     co_put
.list:
    push    r12
    mov     r12, [co_extra + 8]
    neg     r12
.element:
    call    co_follows
    je      .series
    call    co_put
    mov     rdi, co_extra
    call    co_long
    mov     eax, [rbx + EL_NMB]
    dec     eax
    call    co_byte
    call    co_tail
    jmp     .next
.series:                                ;from the last one back to this
    push    rbx
    mov     rsi, co_indirect
    call    co_minus
.forward:
    mov     rbx, [rbx + EL_MNEXT]
    call    co_follows
    je      .forward
    mov     eax, [rbx + EL_NMB]
    dec     eax
    mov     rdi, co_extra
    call    co_byte
    call    co_tail
    push    rbx
.back:
    call    co_put
    mov     rdi, co_indirect
    call    co_long
    cmp     rbx, [rsp + 8]
    je      .first
    mov     rbx, [rbx + EL_MLAST]
    jmp     .back
.first:
    call    co_tail
    pop     rbx
    pop     rax
.next:
    mov     rdi, co_extra
    call    co_pad
    mov     rax, [rbx + EL_MNEXT]
    test    rax, rax
    jz      .end
    mov     rbx, rax
    jmp     .element
.end:
    cmp     dword [rbx + EL_NMB], 1
    je      .out
    mov     rdi, co_extra               ;any other bytes are UNDEFINED
    xor     eax, eax
    call    co_long
    xor     eax, eax
    call    co_long
.out:
    mov     eax, r12d
    pop     r12
    ret

; co_whole: the same for the wide character
co_whole:
    cmp     qword [rbx + EL_WNEXT], 0
    jne     .list
    cmp     dword [rbx + EL_NWC], 1
    je      co_wput
.list:
    push    r12
    mov     r12, [co_extra + 8]
    shr     r12, 2
    neg     r12
.element:
    call    co_wfollows
    je      .series
    call    co_wput
    mov     rdi, co_extra
    call    co_long
    mov     eax, [rbx + EL_NWC]
    dec     eax
    call    co_long
    call    co_wtail
    jmp     .next
.series:
    push    rbx
    mov     rsi, co_indirect
    call    co_minus
.forward:
    mov     rbx, [rbx + EL_WNEXT]
    call    co_wfollows
    je      .forward
    mov     eax, [rbx + EL_NWC]
    dec     eax
    mov     rdi, co_extra
    call    co_long
    call    co_wtail
    push    rbx
.back:
    call    co_wput
    mov     rdi, co_indirect
    call    co_long
    cmp     rbx, [rsp + 8]
    je      .first
    mov     rbx, [rbx + EL_WLAST]
    jmp     .back
.first:
    call    co_wtail
    pop     rbx
    pop     rax
.next:
    mov     rbx, [rbx + EL_WNEXT]
    test    rbx, rbx
    jnz     .element
    mov     eax, r12d
    pop     r12
    ret

; co_flush: the three vectors to the file; they begin again with a 0
co_flush:
    push    rbx
    mov     rdi, co_weight
    call    co_pad
    mov     rbx, co_weight
.vector:
    mov     rsi, [rbx]
    mov     rdx, [rbx + 8]
    call    lf_raw
    mov     qword [rbx + 8], 0
    add     rbx, 24
    cmp     rbx, co_indirect + 24
    jb      .vector
    pop     rbx
co_begin:                               ;the 0 for co_extra and co_indirect
    mov     rdi, co_extra
    xor     eax, eax
    call    co_long
    mov     rdi, co_indirect
    xor     eax, eax
    jmp     co_long

; co_named: the names of all elements of more than one character, as a hash table
; and what it points to
co_named:
    push    rbx
    push    rbp
    push    r12
    push    r13
    xor     ebp, ebp
    mov     rbx, [co_start]
.count:
    test    rbx, rbx
    jz      .prime
    call    .is_one
    jne     .count_next
    inc     ebp
.count_next:
    mov     rbx, [rbx + EL_NEXT]
    jmp     .count
.prime:
    mov     eax, ebp
    shr     eax, 1
    add     ebp, eax
    or      ebp, 1
.try:                                   ;is this a prime number?
    mov     ecx, 3
.divide:
    mov     eax, ebp
    xor     edx, edx
    div     ecx
    test    edx, edx
    jz      .not_prime
    mov     eax, ecx
    imul    eax, ecx
    cmp     eax, ebp
    jae     .is_prime
    add     ecx, 2
    jmp     .divide
.not_prime:
    add     ebp, 2
    jmp     .try
.is_prime:
    lea     rdi, [rbp*8]
    call    alloc
    mov     r12, rax
    mov     qword [co_extra + 8], 0
    mov     rbx, [co_start]
.element:
    test    rbx, rbx
    jz      .write
    call    .is_one
    jne     .next
    mov     rsi, [rbx + EL_NAME]
    mov     ecx, [rbx + EL_NLEN]
    mov     r13d, ecx
.hash:
    jecxz   .hashed
    movsx   eax, byte [rsi]
    shl     r13d, 3
    add     r13d, eax
    inc     rsi
    dec     ecx
    jmp     .hash
.hashed:
    mov     eax, r13d
    xor     edx, edx
    div     ebp
    mov     r8d, edx                    ;the slot
    lea     ecx, [rbp - 2]
    mov     eax, r13d
    xor     edx, edx
    div     ecx
    lea     r9d, [rdx + 1]              ;and the step to others
.slot:
    cmp     dword [r12 + r8*8], 0
    je      .free
    add     r8d, r9d
    cmp     r8d, ebp
    jb      .slot
    sub     r8d, ebp
    jmp     .slot
.free:
    mov     [r12 + r8*8], r13d
    mov     rax, [co_extra + 8]
    mov     [r12 + r8*8 + 4], eax
    mov     rdi, co_extra
    mov     ecx, [rbx + EL_NLEN]
    mov     rsi, [rbx + EL_NAME]
    call    .text
    mov     ecx, [rbx + EL_NMB]
    mov     rsi, [rbx + EL_MBS]
    call    .text
    call    co_pad
    xor     eax, eax
    call    co_long
    mov     eax, [rbx + EL_NWC]
    call    co_long
    mov     ecx, [rbx + EL_NWC]
    mov     rsi, [rbx + EL_WCS]
.wide:
    jecxz   .place
    lodsd
    call    co_long
    dec     ecx
    jmp     .wide
.place:
    mov     eax, [rbx + EL_SEQ]
    call    co_long
.next:
    mov     rbx, [rbx + EL_NEXT]
    jmp     .element
.write:
    mov     eax, ebp
    call    lf_num
    mov     rsi, r12
    lea     edx, [rbp*8]
    call    lf_nums
    mov     rsi, [co_extra]
    mov     rdx, [co_extra + 8]
    call    lf_raw
    pop     r13
    pop     r12
    pop     rbp
    pop     rbx
    ret
.text:                                  ;the length ecx, and that many bytes at rsi
    mov     al, cl
    call    co_byte
.text_byte:
    jecxz   .text_out
    lodsb
    call    co_byte
    dec     ecx
    jmp     .text_byte
.text_out:
    ret
.is_one:                                ;ZF when rbx is such an element
    cmp     dword [rbx + EL_CHAR], 0
    jne     .is_out
    cmp     qword [rbx + EL_MBS], 0
    je      .is_not
    cmp     qword [rbx + EL_WEIGHTS], 0
    je      .is_not
    cmp     eax, eax
.is_out:
    ret
.is_not:
    or      eax, 1
    ret

collate_category:
    push    rbx
    push    r12
    push    r13
    mov     rdi, co_elems
    call    map_init
    mov     rdi, co_syms
    call    map_init
    mov     rdi, co_seq
    call    map_init
    mov     rdi, co_defined
    call    map_init
    mov     rdi, co_known
    call    map_init
    mov     qword [co_undef + EL_NAME], .undefined
    mov     qword [co_range + EL_NAME], .undefined
    mov     edi, 19
    call    lf_begin
    mov     rdi, [in_name]
    call    get_source
    mov     rdi, rax
    call    co_read
    jnc     .read
    mov     qword [lx_name], 0
    lexwarn "there is no definition of LC_COLLATE"
    jmp     .without
.read:
    cmp     qword [co_codes], 0
    jne     .without
    cmp     qword [co_rules], 0
    jne     .ordered
    mov     qword [co_codes], 1         ;after errors
.without:
    xor     eax, eax                    ;the order is that of the numbers
    call    lf_num
    mov     ebx, 12
    call    .empty
    xor     eax, eax
    call    lf_num
    cmp     qword [co_codes], 0
    jne     .codes
    mov     ebx, 5
    call    .empty
    jmp     .end
.codes:
    mov     ebx, 2
    call    .empty
    mov     rdi, ct_scratch
    xor     eax, eax
.byte:
    stosb
    inc     al
    jnz     .byte
    mov     rsi, ct_scratch
    mov     edx, 256
    call    lf_raw
    call    lf_open                     ;a table for the first 256, the others are
    mov     ebx, .header                ;themselves
.number:
    mov     eax, [rbx]
    call    lf_num
    add     ebx, 4
    cmp     ebx, .header_end
    jb      .number
    xor     ebx, ebx
.itself:
    mov     eax, ebx
    call    lf_num
    inc     ebx
    cmp     ebx, 256
    jb      .itself
    call    lf_close
    jmp     .codeset

.ordered:
    call    co_finish
    mov     rax, [co_rules]
    call    lf_num
    xor     r12d, r12d                  ;the rules
    mov     rbx, [co_sections]
.section:
    test    rbx, rbx
    jz      .rules
    mov     rsi, [rbx + SC_RULES]
    test    rsi, rsi
    jz      .next_section
    cmp     [rbx + SC_INDEX], r12
    jne     .next_section
    inc     r12d
    mov     rdi, co_weight
    mov     rcx, [co_rules]
.rule:
    lodsb
    call    co_byte
    dec     ecx
    jnz     .rule
.next_section:
    mov     rbx, [rbx + SC_NEXT]
    jmp     .section
.rules:
    mov     rdi, co_weight
    call    co_pad
    mov     rsi, [co_weight]
    mov     rdx, [co_weight + 8]
    call    lf_raw
    mov     qword [co_weight + 8], 0

    call    co_begin                    ;bytes
    mov     r12d, 1
.head:
    mov     rbx, [co_heads + r12*8]
    call    co_head
    mov     [co_tablemb + r12*4], eax
    inc     r12d
    cmp     r12d, 256
    jb      .head
    mov     rsi, co_tablemb
    mov     edx, 1024
    call    lf_nums
    call    co_flush
    mov     ebx, 3
    call    .empty

    mov     rdi, co_table               ;wide characters
    mov     eax, 6
    mov     ecx, 10
    mov     edx, 4
    xor     esi, esi
    call    t3_init
    xor     r12d, r12d
.wide:
    mov     rax, [co_whead]
    mov     rbx, [rax + r12*8]
    test    rbx, rbx
    jz      .next_wide
    call    co_whole
    mov     edx, eax
    mov     eax, r12d
    mov     rdi, co_table
    call    t3_set
.next_wide:
    inc     r12d
    cmp     r12d, UCS_LIMIT
    jb      .wide
    mov     rdi, co_table
    call    t3_write
    call    co_flush
    call    co_named
    mov     rsi, co_mbseq
    mov     edx, 256
    call    lf_raw
    mov     rdi, co_wseq
    call    t3_write
.codeset:
    mov     rsi, [cm_set]
    call    lf_text
.end:
    mov     edi, 3
    mov     esi, 0x20051017
    call    lf_end
    pop     r13
    pop     r12
    pop     rbx
    ret
.empty:                                 ;ebx elements without anything
    call    lf_offset
    dec     ebx
    jnz     .empty
    ret

    [section .rodata]
.undefined:
    db "UNDEFINED", 0
    align 4
.header:
    dd 8, 1, 8, 0, 255, 24, 28
.header_end:
section .text

    %endif
