; include/localectype.inc -- LC_CTYPE for localedef: classes of characters, and
; which characters replace others.
;
;   ctype_category   read the category and make its file
;   replacement      eax = a character that the character set does not have ->
;                    rax = numbers of what stands for it, up to a 0, or 0
; Tables in three levels, for a value of each character:
;   t3_init     rdi = table, eax = bits for level 3, ecx = for level 2, edx =
;               size of a value, 1 or 4, esi = what is there at first, 0 or -1
;   t3_place    rdi = table, eax = character -> rax = place of its value, made
;               when it is not there
;   t3_value    the same -> rax = its place or 0
;   t3_write    rdi = table: put it into the file as one element
;
; A character is any number below UCS_LIMIT. Part of src/localedef.asm.

    %ifndef BALOO_LOCALECTYPE_INC
    %define BALOO_LOCALECTYPE_INC

    %define T3_P 0
    %define T3_Q 4
    %define T3_UNIT 8
    %define T3_FILL 12
    %define T3_BITS 16                  ;5 when a value is a bit of 32
    %define T3_L1 24
    %define T3_L2 48
    %define T3_L3 72
    %define T3_SIZE 96

    %define CT_CLASSES 32
    %define CT_MAPS 16
    %define CT_FIXED 72                 ;elements before the tables of classes

; bits for classes, in the order of the words
    %define C_UPPER 0x001
    %define C_LOWER 0x002
    %define C_ALPHA 0x004
    %define C_DIGIT 0x008
    %define C_XDIGIT 0x010
    %define C_SPACE 0x020
    %define C_PRINT 0x040
    %define C_GRAPH 0x080
    %define C_BLANK 0x100
    %define C_CNTRL 0x200
    %define C_PUNCT 0x400
    %define C_ALNUM 0x800
    %define C_LETTER (C_UPPER | C_LOWER | C_ALPHA)
    %define C_WORD (C_LETTER | C_DIGIT | C_XDIGIT)
    %define C_SEEN (C_PRINT | C_GRAPH)

; what replaces characters, in one source
    %define TL_ENTRIES 0                ;vector: from, and the list of others
    %define TL_INCLUDES 24              ;vector: names of sources
    %define TL_IGNORE 48                ;vector: first, last, step
    %define TL_MISSING 72
    %define TL_TAKEN 80
    %define TL_SIZE 88

section .rodata
; for each class: what a character in it must be too, what it must not be, and what it
; is without being told
    align 2
class_rules:
    dw      C_ALPHA, C_DIGIT | C_SPACE | C_BLANK | C_CNTRL | C_PUNCT, C_SEEN ;upper
    dw      C_ALPHA, C_DIGIT | C_SPACE | C_BLANK | C_CNTRL | C_PUNCT, C_SEEN ;lower
    dw      0, C_DIGIT | C_SPACE | C_BLANK | C_CNTRL | C_PUNCT, C_SEEN ;alpha
    dw      0, C_LETTER | C_SPACE | C_BLANK | C_CNTRL | C_PUNCT, C_SEEN ;digit
    dw      0, C_SPACE | C_BLANK | C_CNTRL | C_PUNCT, C_SEEN ;xdigit
    dw      0, C_WORD | C_ALNUM, 0      ;space
    dw      0, C_CNTRL, 0               ;print
    dw      0, C_CNTRL, 0               ;graph
    dw      C_SPACE, C_WORD | C_ALNUM, 0 ;blank
    dw      0, C_WORD | C_SEEN | C_PUNCT | C_ALNUM, 0 ;cntrl
    dw      0, C_WORD | C_CNTRL | C_ALNUM, C_SEEN ;punct
    dw      0, C_SPACE | C_BLANK | C_CNTRL | C_PUNCT, C_SEEN ;alnum

    ct_nochar   db ": this character is needed, but not in the character map as one byte", 10, 0
    ct_isin     db " is in class ", 0
    ct_butnot   db " but not in ", 0
    ct_andin    db " and in ", 0
    ct_head     db "localedef: LC_CTYPE: ", 0
    ct_char     db "character ", 0
    ct_byte     db "byte ", 0
    ct_digits   db "0123456789"
    ct_words    db "zero", 0, "one", 0, "two", 0, "three", 0, "four", 0, "five", 0, "six", 0
    db "seven", 0, "eight", 0, "nine", 0

; other names that these characters can have in a character map
    %macro altnames 1-*
    %rep %0
    %strlen %%len %1
    db      %%len, %1
    %rotate 1
    %endrep
    db      0
    %endmacro
nm_space:
    altnames "space", "SP"
nm_feed:
    altnames "form-feed"
nm_newline:
    altnames "newline"
nm_return:
    altnames "carriage-return"
nm_tab:
    altnames "tab"
nm_vtab:
    altnames "vertical-tab"
nm_none:
    db 0

section .bss
    ct_seen     resq 1                  ;a byte for each character that is used
    ct_names    resq 3                  ;vector: those, in the order of first use
    ct_class    resq 1                  ;bits of the classes of each
    ct_class8   resd 256                ;the same for each byte
    ct_map      resq CT_MAPS            ;for each map: what a character becomes
    ct_map8     resb 512                ;upper and lower case of each byte
    cl_names    resq CT_CLASSES
    cl_count    resq 1
    cl_done     resq 1                  ;classes that are in the source
    mp_names    resq CT_MAPS
    mp_count    resq 1
    mp_done     resq 1
    ct_bit      resd 1                  ;what the current class adds
    ct_bit8     resd 1
    ct_isdigit  resd 1                  ;1 for digit, 2 for outdigit
    ct_only     resd 1                  ;1 to read only what replaces characters
    ct_seq      resq 1                  ;a character from the source
    ct_ucs      resq 1
    ct_digit    resq 3                  ;vector: character, number
    ct_out      resq 20
    ct_nout     resq 1
    ct_nonascii resq 1                  ;toupper or tolower leave ASCII
    ct_oddcase  resq 1
    ct_tl       resq 1                  ;the current TL_*
    ct_depth    resq 1
    ct_flat     resq 3                  ;vector: all entries, in order
    ct_ign      resq 3
    ct_text     resq 3
    ct_width    resb T3_SIZE
    ct_table    resb T3_SIZE
    ct_scratch  resd 384
    ct_marks    resb MAP_SIZE

section .text

; ---- tables in three levels -------------------------------------------------

t3_init:
    push    rdi
    push    rax
    push    rcx
    mov     r8, rdi
    xor     eax, eax
    mov     ecx, T3_SIZE / 8
    rep     stosq
    pop     rcx
    pop     rax
    mov     [r8 + T3_P], eax
    mov     [r8 + T3_Q], ecx
    mov     [r8 + T3_UNIT], edx
    mov     [r8 + T3_FILL], esi
    pop     rdi
    ret

t3_place:
    push    rbx
    push    r12
    push    r13
    push    r14
    mov     rbx, rdi
    mov     r12d, eax
    mov     ecx, [rbx + T3_P]
    add     ecx, [rbx + T3_Q]
    mov     r13d, r12d
    shr     r13d, cl
.first:                                 ;level 1 grows up to there
    mov     rax, [rbx + T3_L1 + 8]
    shr     rax, 2
    cmp     rax, r13
    ja      .has_first
    lea     rdi, [rbx + T3_L1]
    mov     esi, 4
    call    vec_room
    mov     dword [rax], -1
    jmp     .first
.has_first:
    mov     rax, [rbx + T3_L1]
    lea     r14, [rax + r13*4]
    mov     eax, [r14]
    cmp     eax, -1
    jne     .has_second
    lea     rdi, [rbx + T3_L2]          ;a new block of level 2
    mov     ecx, [rbx + T3_Q]
    mov     rax, [rdi + 8]
    shr     rax, 2
    shr     rax, cl
    mov     [r14], eax
    mov     r14d, eax
    mov     esi, 4
    shl     esi, cl
    call    vec_room
    mov     rdi, rax
    mov     ecx, esi
    mov     al, -1
    rep     stosb
    mov     eax, r14d
.has_second:
    mov     ecx, [rbx + T3_Q]
    shl     eax, cl
    mov     r13d, eax
    mov     eax, r12d
    mov     ecx, [rbx + T3_P]
    shr     eax, cl
    mov     edx, 1
    mov     ecx, [rbx + T3_Q]
    shl     edx, cl
    dec     edx
    and     eax, edx
    add     eax, r13d
    mov     rcx, [rbx + T3_L2]
    lea     r14, [rcx + rax*4]
    mov     eax, [r14]
    cmp     eax, -1
    jne     .has_third
    lea     rdi, [rbx + T3_L3]          ;and one of level 3
    mov     ecx, [rbx + T3_P]
    mov     rax, [rdi + 8]
    cmp     dword [rbx + T3_UNIT], 1
    je      .bytes
    shr     rax, 2
.bytes:
    shr     rax, cl
    mov     [r14], eax
    mov     r14d, eax
    mov     esi, [rbx + T3_UNIT]
    shl     esi, cl
    call    vec_room
    mov     rdi, rax
    mov     ecx, esi
    mov     al, [rbx + T3_FILL]
    rep     stosb
    mov     eax, r14d
.has_third:
    mov     ecx, [rbx + T3_P]
    shl     eax, cl
    mov     edx, 1
    shl     edx, cl
    dec     edx
    and     edx, r12d
    add     eax, edx
    imul    eax, [rbx + T3_UNIT]
    add     rax, [rbx + T3_L3]
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

t3_value:
    mov     r8d, eax
    mov     ecx, [rdi + T3_P]
    add     ecx, [rdi + T3_Q]
    shr     eax, cl
    mov     rdx, [rdi + T3_L1 + 8]
    shr     rdx, 2
    cmp     rax, rdx
    jae     .none
    mov     rdx, [rdi + T3_L1]
    mov     r9d, [rdx + rax*4]
    cmp     r9d, -1
    je      .none
    mov     ecx, [rdi + T3_Q]
    shl     r9d, cl
    mov     edx, 1
    shl     edx, cl
    dec     edx
    mov     eax, r8d
    mov     ecx, [rdi + T3_P]
    shr     eax, cl
    and     eax, edx
    add     eax, r9d
    mov     rdx, [rdi + T3_L2]
    mov     r9d, [rdx + rax*4]
    cmp     r9d, -1
    je      .none
    shl     r9d, cl
    mov     edx, 1
    shl     edx, cl
    dec     edx
    and     edx, r8d
    lea     eax, [r9 + rdx]
    imul    eax, [rdi + T3_UNIT]
    add     rax, [rdi + T3_L3]
    ret
.none:
    xor     eax, eax
    ret

; t3_set: rdi = table, eax = character, edx = value: set it unless it is that
t3_set:
    push    rbx
    push    r12
    push    r13
    mov     rbx, rdi
    mov     r12d, eax
    mov     r13d, edx
    call    t3_value
    mov     ecx, [rbx + T3_FILL]
    test    rax, rax
    jz      .compare
    mov     ecx, [rax]
.compare:
    cmp     dword [rbx + T3_UNIT], 1
    je      .byte
    cmp     ecx, r13d
    je      .out
    jmp     .set
.byte:
    cmp     cl, r13b
    je      .out
.set:
    mov     rdi, rbx
    mov     eax, r12d
    call    t3_place
    cmp     dword [rbx + T3_UNIT], 1
    je      .set_byte
    mov     [rax], r13d
    jmp     .out
.set_byte:
    mov     [rax], r13b
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret

; t3_merge: rdi = vector of blocks, esi = bytes of a block, rdx = vector of numbers
; that name them: keep only blocks that are different
t3_merge:
    push    rbx
    push    rbp
    push    r12
    push    r13
    push    r14
    push    r15
    push    rdx
    mov     rbx, rdi
    mov     ebp, esi
    mov     rdi, [rbx + 8]              ;the new number of each
    mov     rax, rdi
    xor     edx, edx
    div     rbp
    mov     r13, rax
    lea     rdi, [rax*4]
    call    alloc
    mov     r14, rax
    mov     rdi, ct_marks
    call    map_init
    xor     r12d, r12d                  ;the old one
    xor     r15d, r15d                  ;how many are left
.block:
    cmp     r12, r13
    jae     .numbers
    mov     rdi, r15                    ;it moves down before it is a key
    imul    rdi, rbp
    add     rdi, [rbx]
    mov     rsi, r12
    imul    rsi, rbp
    add     rsi, [rbx]
    mov     rdx, rdi
    mov     ecx, ebp
    rep     movsb
    mov     rsi, rdx
    mov     edx, ebp
    mov     rcx, r15
    mov     rdi, ct_marks
    call    map_add
    jc      .same
    inc     r15
.same:
    mov     rax, [rax + ME_VALUE]
    mov     [r14 + r12*4], eax
    inc     r12
    jmp     .block
.numbers:
    imul    r15, rbp
    mov     [rbx + 8], r15
    pop     rdx
    mov     rsi, [rdx]
    mov     rcx, [rdx + 8]
    shr     rcx, 2
.number:
    jrcxz   .out
    mov     eax, [rsi]
    cmp     eax, -1
    je      .next
    mov     eax, [r14 + rax*4]
    mov     [rsi], eax
.next:
    add     rsi, 4
    dec     rcx
    jmp     .number
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbp
    pop     rbx
    ret

t3_write:
    push    rbx
    push    r12
    push    r13
    mov     rbx, rdi
    lea     rdi, [rbx + T3_L3]
    mov     ecx, [rbx + T3_P]
    mov     esi, [rbx + T3_UNIT]
    shl     esi, cl
    lea     rdx, [rbx + T3_L2]
    call    t3_merge
    lea     rdi, [rbx + T3_L2]
    mov     ecx, [rbx + T3_Q]
    mov     esi, 4
    shl     esi, cl
    lea     rdx, [rbx + T3_L1]
    call    t3_merge

    call    lf_open
    mov     eax, [rbx + T3_P]
    add     eax, [rbx + T3_BITS]
    mov     r12d, eax
    add     eax, [rbx + T3_Q]
    call    lf_num
    mov     rax, [rbx + T3_L1 + 8]
    shr     rax, 2
    call    lf_num
    mov     eax, r12d
    call    lf_num
    mov     ecx, [rbx + T3_Q]
    mov     eax, 1
    shl     eax, cl
    dec     eax
    call    lf_num
    mov     ecx, [rbx + T3_P]
    mov     eax, 1
    shl     eax, cl
    dec     eax
    call    lf_num
    mov     r12, [rbx + T3_L1 + 8]      ;where level 2 begins
    add     r12, 20
    lea     rdi, [rbx + T3_L1]
    mov     ecx, [rbx + T3_Q]
    add     ecx, 2
    call    .offsets
    add     r12, [rbx + T3_L2 + 8]
    lea     rdi, [rbx + T3_L2]
    mov     ecx, [rbx + T3_P]
    cmp     dword [rbx + T3_UNIT], 1
    je      .units
    add     ecx, 2
.units:
    call    .offsets
    mov     rsi, [rbx + T3_L3]
    mov     rdx, [rbx + T3_L3 + 8]
    call    lf_more
    call    lf_align
    call    lf_close
    pop     r13
    pop     r12
    pop     rbx
    ret
.offsets:                               ;the numbers of the vector rdi, times 2^ecx, and r12
    mov     r8, rdi
    mov     r9d, ecx
    mov     rdi, lf_data
    mov     rsi, [r8 + 8]
    call    vec_room
    mov     rdi, rax
    mov     rdx, [r8 + 8]
    mov     rsi, [r8]
    add     rdx, rsi
    mov     ecx, r9d
.offset:
    cmp     rsi, rdx
    jae     .done
    lodsd
    cmp     eax, -1
    je      .empty
    shl     eax, cl
    add     eax, r12d
    stosd
    jmp     .offset
.empty:
    xor     eax, eax
    stosd
    jmp     .offset
.done:
    ret

; ---- characters and classes -------------------------------------------------

; ct_use: the character eax is used. CF when it is too big a number. Clobbers rcx,
; rdx, rsi, rdi.
ct_use:
    cmp     eax, UCS_LIMIT
    jae     .big
    mov     rcx, [ct_seen]
    cmp     byte [rcx + rax], 0
    jne     .out
    mov     byte [rcx + rax], 1
    push    rax
    mov     edx, eax
    mov     rdi, ct_names
    mov     esi, 4
    call    vec_room
    mov     [rax], edx
    pop     rax
.out:
    clc
    ret
.big:
    stc
    ret

; ct_add: the character eax gets the bits edx
ct_add:
    push    rdx
    call    ct_use
    pop     rdx
    jc      .out
    mov     rcx, [ct_class]
    or      [rcx + rax*4], edx
.out:
    ret

; ct_character: eax = a token -> [ct_seq] = the character or 0, [ct_ucs] = its
; number or NO_UCS. CF when it does not stand for one.
ct_character:
    mov     qword [ct_seq], 0
    mov     qword [ct_ucs], NO_UCS
    cmp     eax, tk_ucs
    je      .number
    cmp     eax, tk_symbol
    je      .name
    cmp     eax, tk_bytes
    jne     .no
    mov     rdi, cm_codes
    mov     rsi, tk_raw
    mov     rdx, [tk_len]
    call    map_find
    jz      .none
    mov     rax, [rax + ME_VALUE]
    jmp     .found
.name:
    mov     rsi, [tk_str]
    mov     rdx, [tk_len]
ct_named:                               ;the same for the name rsi, rdx
    call    char_by_name
ct_character.found:
    mov     [ct_seq], rax
    test    rax, rax
    jz      ct_character.none
    mov     eax, [rax + CH_UCS]
    cmp     eax, NO_UCS
    je      ct_character.none
    mov     [ct_ucs], rax
ct_character.none:
    clc
    ret
ct_character.number:
    mov     eax, [tk_num]
ct_numbered:                            ;the same for the number eax
    mov     [ct_ucs], rax
    call    char_by_ucs
    mov     [ct_seq], rax
    clc
    ret
ct_character.no:
    stc
    ret

; ct_mark: put ct_seq and ct_ucs into the current class
ct_mark:
    mov     rsi, [ct_seq]
    test    rsi, rsi
    jz      .wide
    cmp     dword [rsi + CH_COUNT], 1
    jne     .wide
    movzx   eax, byte [rsi + CH_BYTES]
    mov     ecx, [ct_bit8]
    or      [ct_class8 + rax*4], ecx
.wide:
    mov     rax, [ct_ucs]
    cmp     rax, NO_UCS
    je      .digit
    mov     edx, [ct_bit]
    test    edx, edx
    jz      .digit
    call    ct_add
.digit:
    mov     eax, [ct_isdigit]
    test    eax, eax
    jz      .out
    cmp     eax, 2
    je      .outdigit
    mov     rdi, ct_digit
    mov     esi, 16
    call    vec_room
    jmp     .put
.outdigit:
    mov     rax, [ct_nout]
    cmp     rax, 10
    jae     .many
    inc     qword [ct_nout]
    shl     rax, 4
    add     rax, ct_out
.put:
    mov     rcx, [ct_seq]
    mov     [rax], rcx
    mov     rcx, [ct_ucs]
    mov     [rax + 8], rcx
.out:
    clc
    ret
.many:
    lexerr  "outdigit must have ten characters"
    stc
    ret

; add_class: rax = the name of a new class -> rax = its number, or CF
add_class:
    mov     rcx, [cl_count]
    cmp     rcx, CT_CLASSES
    jae     .many
    mov     [cl_names + rcx*8], rax
    inc     qword [cl_count]
    mov     rax, rcx
    clc
    ret
.many:
    lexerr  "there are too many classes"
    stc
    ret

; add_map: the same for a map
add_map:
    mov     rcx, [mp_count]
    cmp     rcx, CT_MAPS
    jae     .many
    mov     [mp_names + rcx*8], rax
    inc     qword [mp_count]
    push    rcx
    mov     edi, UCS_LIMIT * 4
    call    xalloc
    pop     rcx
    mov     [ct_map + rcx*8], rax
    mov     rax, rcx
    clc
    ret
.many:
    lexerr  "there are too many maps"
    stc
    ret

; find_text: rsi = a table of names, rcx = how many, rdi = a name -> rax = its
; number, CF when it is not there
find_text:
    push    rbx
    push    r12
    push    r13
    push    r14
    mov     rbx, rsi
    mov     r12, rcx
    mov     r13, rdi
    xor     r14d, r14d
.name:
    cmp     r14, r12
    jae     .none
    mov     rdi, [rbx + r14*8]
    mov     rsi, r13
    call    streq
    je      .found
    inc     r14
    jmp     .name
.found:
    mov     rax, r14
    clc
    jmp     .out
.none:
    stc
.out:
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

find_class:
    mov     rsi, cl_names
    mov     rcx, [cl_count]
    jmp     find_text
find_map:
    mov     rsi, mp_names
    mov     rcx, [mp_count]
    jmp     find_text

; ---- the source -------------------------------------------------------------

; ct_read: rdi = file: read its LC_CTYPE into the tables and [ct_tl]. CF when it has
; none.
ct_read:
    push    rbx
    push    r12
    inc     qword [ct_depth]
    cmp     qword [ct_depth], 50
    ja      .none
    mov     esi, kw_LC_CTYPE
    call    find_section
    jc      .none
    mov     qword [lx_file], 0          ;nothing replaces characters here
    call    first_token
    cmp     eax, kw_copy
    jne     .word
    call    copy_file
    jc      .next
    mov     rbx, rax
    call    lx_push
    mov     rdi, rbx
    call    ct_read
    call    lx_pop
.next:
    call    lx_token
.word:
    cmp     eax, tk_eol
    je      .next
    cmp     eax, tk_eof
    je      .early
    cmp     eax, kw_END
    je      .end
    cmp     eax, kw_translit_start
    je      .translit
    cmp     dword [ct_only], 0
    jne     .leave
    cmp     eax, kw_charclass
    je      .charclass
    cmp     eax, kw_charconv
    je      .charconv
    cmp     eax, kw_class
    je      .class
    cmp     eax, kw_map
    je      .map
    cmp     eax, kw_toupper
    je      .toupper
    cmp     eax, kw_tolower
    je      .tolower
    cmp     eax, kw_outdigit
    je      .outdigit
    cmp     eax, tk_ident
    je      .name
    sub     eax, kw_upper
    cmp     eax, 12
    jae     .bad
    jmp     .standard
.bad:
    lexerr  "syntax error"
.leave:
    call    lx_skip
    jmp     .next
.early:
    lexerr  "the file ends before the category does"
    jmp     .done
.end:
    mov     esi, kw_LC_CTYPE
    call    end_of
.done:
    clc
.out:
    pop     r12
    pop     rbx
    ret
.none:
    stc
    jmp     .out

.charclass:
    mov     r12, add_class
    mov     rbx, find_class
    jmp     .new_names
.charconv:
    mov     r12, add_map
    mov     rbx, find_map
.new_names:
    call    .take_name
    jc      .bad
    mov     rdi, [tk_str]
    call    rbx
    jc      .new_name
    lexerr  "this was there before:", token
    jmp     .after_name
.new_name:
    mov     rax, [tk_str]
    call    r12
.after_name:
    call    lx_token
    cmp     eax, tk_semi
    je      .new_names
    cmp     eax, tk_eol
    jne     .bad
    jmp     .next
.take_name:
    call    lx_token
    cmp     eax, tk_ident
    je      .is_name
    cmp     eax, tk_string
    jne     .no_name
    cmp     qword [tk_str], 0
    je      .no_name
.is_name:
    clc
    ret
.no_name:
    stc
    ret

.name:
    mov     rdi, [tk_str]
    call    find_class
    jnc     .standard
    mov     rdi, [tk_str]
    call    find_map
    jnc     .mapping
    lexerr  "this is not a class or a map:", token
    jmp     .leave
.class:
    call    .take_name
    jnc     .class_name
    sub     eax, kw_upper
    cmp     eax, 12
    jae     .bad
    call    .set_bits
    jmp     .class_semi
.class_name:
    mov     rdi, [tk_str]
    call    find_class
    jnc     .known_class
    mov     rax, [tk_str]
    call    add_class
    jc      .leave
.known_class:
    call    .set_bits
    mov     dword [ct_bit8], 0          ;as GNU does it
.class_semi:
    call    lx_token
    cmp     eax, tk_semi
    jne     .bad
    jmp     .members
.outdigit:
    mov     dword [ct_bit], 0
    mov     dword [ct_bit8], 0
    mov     dword [ct_isdigit], 2
    cmp     qword [ct_nout], 0
    je      .members
    lexerr  "outdigit was there before"
    jmp     .members
.standard:
    call    .set_bits
    jmp     .members
.set_bits:                              ;eax = number of a class
    mov     ecx, eax
    mov     edx, 1
    shl     edx, cl
    mov     [ct_bit], edx
    mov     [ct_bit8], edx
    xor     eax, eax
    cmp     ecx, 3
    sete    al
    mov     [ct_isdigit], eax
    cmp     ecx, 11
    jbe     .bits_set
    mov     dword [ct_bit8], 0
.bits_set:
    ret
.members:
    mov     eax, [ct_bit]
    or      [cl_done], eax
    call    ct_members
    jc      .bad
    jmp     .next

.toupper:
    xor     eax, eax
    jmp     .mapping
.tolower:
    mov     eax, 1
    jmp     .mapping
.map:
    call    .take_name
    jnc     .map_name
    sub     eax, kw_toupper
    cmp     eax, 1
    ja      .bad
    mov     ebx, eax
    jmp     .map_semi
.map_name:
    mov     rdi, [tk_str]
    call    find_map
    jnc     .known_map
    mov     rax, [tk_str]
    call    add_map
    jc      .leave
.known_map:
    mov     ebx, eax
.map_semi:
    call    lx_token
    cmp     eax, tk_semi
    jne     .bad
    mov     eax, ebx
.mapping:
    mov     ebx, eax
    bts     [mp_done], rax
    jnc     .new_map
    lexerr  "this map was there before"
    jmp     .leave
.new_map:
    call    ct_pairs
    jc      .bad
    jmp     .next

.translit:
    call    lx_skip_all
.entry:
    call    lx_token
    cmp     eax, tk_eol
    je      .entry
    cmp     eax, tk_eof
    je      .early
    cmp     eax, kw_translit_end
    je      .next
    call    ct_translit
    jnc     .entry
    lexerr  "syntax error"
    call    lx_skip
    jmp     .entry

; ct_members: the characters of a class, with ; between them, up to the end of the
; line. CF for a syntax error.
ct_members:
    push    rbx
    push    r12
    push    r13
    push    r14
    call    lx_token
.member:
    cmp     eax, tk_eol
    je      .done
    cmp     eax, tk_eof
    je      .done
    mov     r12d, eax
    call    ct_character
    jc      .out
    call    ct_mark
    jc      .rest
    mov     r13, [tk_str]               ;it can be the start of a range
    mov     r14, [tk_len]
    mov     rbx, [tk_num]
    cmp     r12d, tk_bytes
    jne     .kept
    mov     rdi, ct_scratch
    mov     rsi, tk_raw
    movsq
    movsq
.kept:
    call    lx_token
    cmp     eax, tk_eol
    je      .done
    cmp     eax, tk_eof
    je      .done
    cmp     eax, tk_semi
    je      .again
    cmp     eax, tk_dots2
    jb      .bad
    cmp     eax, tk_dots4_2
    ja      .bad
    xor     ecx, ecx
    cmp     eax, tk_dots4
    sete    cl
    cmp     eax, tk_dots4_2
    jne     .hex
    mov     ecx, 1
.hex:
    mov     [cm_dec], rcx
    mov     qword [cm_step], 1
    cmp     eax, tk_dots2_2
    jb      .end
    mov     qword [cm_step], 2
.end:
    call    lx_token
    cmp     eax, r12d
    jne     .kinds
    cmp     eax, tk_ucs
    je      .numbers
    cmp     eax, tk_bytes
    je      .bytes
    mov     [cm_from], r13
    mov     [cm_from + 8], r14
    push    qword [tk_str]
    pop     qword [cm_to]
    push    qword [tk_len]
    pop     qword [cm_to + 8]
    mov     rcx, .by_name
    mov     r12d, 1                     ;the first is there already
    call    each_name
    jmp     .ranged
.by_name:
    dec     r12d
    jz      .first
    call    ct_named
    jmp     ct_mark
.first:
    ret
.numbers:
    cmp     ebx, [tk_num]
    ja      .order
.number:
    add     rbx, [cm_step]
    cmp     rbx, [tk_num]
    ja      .ranged
    mov     eax, ebx
    call    ct_numbered
    call    ct_mark
    jnc     .number
    jmp     .rest
.order:
    lexerr  "the end of this range is before its beginning"
    jmp     .ranged
.bytes:
    cmp     r14, [tk_len]
    jne     .order
    mov     rdi, tk_raw
    mov     rsi, ct_scratch
    mov     rcx, r14
    cmp     ecx, ecx
    repe    cmpsb
    je      .ranged
    ja      .order
.next_bytes:
    mov     rcx, r14
.carry:
    dec     rcx
    js      .ranged
    inc     byte [ct_scratch + rcx]
    jz      .carry
    mov     rdi, cm_codes
    mov     rsi, ct_scratch
    mov     rdx, r14
    call    map_find
    jz      .no_character
    mov     rax, [rax + ME_VALUE]
.no_character:
    mov     qword [ct_ucs], NO_UCS
    call    ct_character.found
    call    ct_mark
    jc      .rest
    mov     rdi, tk_raw
    mov     rsi, ct_scratch
    mov     rcx, r14
    cmp     ecx, ecx
    repe    cmpsb
    jne     .next_bytes
.ranged:
    call    lx_token
    cmp     eax, tk_eol
    je      .done
    cmp     eax, tk_eof
    je      .done
    cmp     eax, tk_semi
    jne     .bad
.again:
    call    lx_token
    jmp     .member
.kinds:
    lexerr  "the ends of a range must be of the same kind"
.rest:
    call    lx_skip
.done:
    clc
    jmp     .out
.bad:
    stc
.out:
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; ct_pairs: ebx = number of a map: read its pairs "(from,to)". CF for a syntax
; error.
ct_pairs:
    push    r12
    push    r13
    call    lx_token
.pair:
    cmp     eax, tk_eol
    je      .done
    cmp     eax, tk_eof
    je      .done
    cmp     eax, tk_open
    jne     .bad
    call    lx_token
    call    ct_character
    jc      .out
    mov     r12, [ct_seq]
    mov     r13, [ct_ucs]
    call    lx_token
    cmp     eax, tk_comma
    jne     .bad
    call    lx_token
    call    ct_character
    jc      .out
    call    lx_token
    cmp     eax, tk_close
    jne     .bad
    mov     rsi, [ct_seq]
    test    r12, r12
    jz      .wide
    test    rsi, rsi
    jz      .wide
    cmp     dword [r12 + CH_COUNT], 1
    jne     .wide
    movzx   eax, byte [r12 + CH_BYTES]
    mov     dl, [rsi + CH_BYTES]
    cmp     dword [rsi + CH_COUNT], 1
    jne     .leaves
    cmp     ebx, 2
    jae     .ascii
    mov     ecx, ebx
    shl     ecx, 8
    mov     [ct_map8 + rcx + rax], dl
.ascii:
    test    dl, dl
    jns     .wide
.leaves:
    test    al, al
    js      .wide
    mov     qword [ct_nonascii], 1
.wide:
    mov     rax, r13
    cmp     rax, NO_UCS
    je      .set
    cmp     qword [ct_ucs], NO_UCS
    je      .set
    call    ct_use
    jc      .set
    mov     rcx, [ct_map + rbx*8]
    mov     rdx, [ct_ucs]
    mov     [rcx + rax*4], edx
.set:
    call    lx_token
    cmp     eax, tk_semi
    jne     .pair
    call    lx_token
    jmp     .pair
.done:
    clc
    jmp     .out
.bad:
    stc
.out:
    pop     r13
    pop     r12
    ret

; ---- what replaces characters -----------------------------------------------

; tl_text: eax = a token -> rax = the numbers it stands for, up to a 0, or 0 when
; the character set does not have it. CF when it is something else.
tl_text:
    cmp     eax, tk_string
    je      .string
    cmp     eax, kw_default_missing
    je      .nothing
    call    ct_character
    jc      .out
    mov     rdx, [ct_ucs]
    xor     eax, eax
    cmp     rdx, NO_UCS
    je      .out_clear
    mov     edi, 8
    call    alloc
    mov     [rax], edx
.out_clear:
    clc
.out:
    ret
.string:
    mov     rax, [tk_wide]
    test    rax, rax
    jz      .out_clear
    cmp     dword [rax], 0
    jne     .out_clear
    xor     eax, eax
    ret
.nothing:
    mov     rax, empty_text
    clc
    ret

; ct_translit: eax = the first token of a line between translit_start and
; translit_end: read it. CF for a syntax error.
ct_translit:
    push    rbx
    push    r12
    push    r13
    mov     rbx, [ct_tl]
    cmp     eax, kw_include
    je      .include
    cmp     eax, kw_default_missing
    je      .missing
    cmp     eax, kw_translit_ignore
    je      .ignore
    call    tl_text
    jc      .out
    mov     r12, rax
    test    rax, rax
    jz      .leave
    mov     edi, 8 * 32                 ;so many can replace one
    call    alloc
    mov     r13, rax
    push    rax
.others:
    mov     qword [ct_text + 8], 0
    xor     r8d, r8d                    ;1 when there is an unknown one
.part:
    push    r8
    call    lx_token
.this_part:
    call    tl_text
    pop     r8
    jc      .bad_entry
    test    rax, rax
    jnz     .add
    mov     r8d, 1
    jmp     .after
.add:
    mov     rdx, rax
.number:
    mov     ecx, [rdx]
    add     rdx, 4
    test    ecx, ecx
    jz      .after
    mov     rdi, ct_text
    mov     esi, 4
    call    vec_room
    mov     [rax], ecx
    jmp     .number
.after:
    push    r8
    call    lx_token
    cmp     eax, tk_semi
    je      .one
    cmp     eax, tk_eol
    jne     .this_part
.one:
    pop     r8
    push    rax
    test    r8d, r8d
    jnz     .not_this
    mov     rsi, [ct_text]
    mov     rdx, [ct_text + 8]
    call    keep_wide
    mov     rcx, [rsp + 8]
    add     rcx, 8 * 31
    cmp     r13, rcx
    jae     .not_this
    mov     [r13], rax
    add     r13, 8
.not_this:
    pop     rax
    cmp     eax, tk_semi
    je      .others
    lea     rdi, [rbx + TL_ENTRIES]
    mov     esi, 16
    call    vec_room
    mov     [rax], r12
    pop     qword [rax + 8]
    clc
    jmp     .out
.bad_entry:
    pop     rax
.bad:
    stc
    jmp     .out
.leave:
    call    lx_skip
    clc
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret

.include:
    call    ct_read.take_name
    jc      .out
    mov     r12, [tk_str]
    call    lx_token
    cmp     eax, tk_semi
    jne     .bad
    call    ct_read.take_name
    jc      .out
    lea     rdi, [rbx + TL_INCLUDES]
    mov     esi, 8
    call    vec_room
    mov     [rax], r12
    call    lx_skip_all
    clc
    jmp     .out

.missing:
    call    lx_token
    call    tl_text
    jc      .out
    test    rax, rax
    jnz     .this
    call    lx_token
    cmp     eax, tk_semi
    je      .missing
    lexerr  "the character set has nothing for default_missing"
    jmp     .leave
.this:
    cmp     qword [rbx + TL_MISSING], 0
    je      .set_missing
    lexerr  "default_missing was there before"
    jmp     .leave
.set_missing:
    mov     [rbx + TL_MISSING], rax
    jmp     .leave

.ignore:
    call    lx_token
    call    .ignored
    jc      .out
    mov     r12, rax
    lea     rdi, [rbx + TL_IGNORE]
    mov     esi, 12
    call    vec_room
    mov     r13, rax
    mov     [r13], r12d
    mov     [r13 + 4], r12d
    mov     dword [r13 + 8], 1
    call    lx_token
    cmp     eax, tk_dots2
    je      .to
    cmp     eax, tk_dots2_2
    jne     .separator
    mov     dword [r13 + 8], 2
.to:
    call    lx_token
    call    .ignored
    jc      .out
    cmp     eax, r12d
    jb      .order
    mov     [r13 + 4], eax
    jmp     .to_done
.order:
    lexerr  "the end of this range is before its beginning"
.to_done:
    call    lx_token
.separator:
    cmp     eax, tk_semi
    je      .ignore
    cmp     eax, tk_eol
    jne     .bad
    clc
    jmp     .out
.ignored:
    cmp     eax, tk_bytes
    je      .not_ignored
    call    ct_character
    jc      .not_ignored
    mov     rax, [ct_ucs]
    cmp     rax, NO_UCS
    je      .not_ignored
    clc
    ret
.not_ignored:
    stc
    ret

; tl_of: rdi = file -> rax = what replaces characters there
tl_of:
    mov     rax, [rdi + SF_TRANSLIT]
    cmp     rax, -1
    je      .read
    ret
.read:
    push    rbx
    push    rbp
    mov     rbx, rdi
    mov     edi, TL_SIZE
    call    alloc
    mov     [rbx + SF_TRANSLIT], rax
    mov     rbp, rax
    push    qword [ct_tl]
    push    qword [ct_only]
    push    qword [ct_depth]
    mov     [ct_tl], rax
    mov     dword [ct_only], 1
    mov     qword [ct_depth], 0
    call    lx_push
    mov     rdi, rbx
    call    ct_read
    call    lx_pop
    pop     qword [ct_depth]
    pop     qword [ct_only]
    pop     qword [ct_tl]
    mov     rax, rbp
    pop     rbp
    pop     rbx
    ret

replacement:
    mov     rdi, [lx_file]
    test    rdi, rdi
    jz      .none
    xor     edx, edx
    jmp     tl_find
.none:
    xor     eax, eax
    ret

; tl_find: what replaces eax in the file rdi, at the depth edx of includes
tl_find:
    cmp     edx, 20
    ja      replacement.none
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    mov     r12d, eax
    mov     r15d, edx
    call    tl_of
    mov     rbx, rax
    mov     r13, [rbx + TL_ENTRIES + 8]
.entry:                                 ;the last one counts
    sub     r13, 16
    js      .ignore
    mov     r14, [rbx + TL_ENTRIES]
    add     r14, r13
    mov     rax, [r14]
    cmp     [rax], r12d
    jne     .entry
    cmp     dword [rax + 4], 0
    jne     .entry
    mov     r14, [r14 + 8]
.other:
    mov     r13, [r14]
    add     r14, 8
    test    r13, r13
    jz      .ignore
    mov     rcx, r13
.number:
    mov     eax, [rcx]
    add     rcx, 4
    test    eax, eax
    jz      .this
    call    char_by_ucs
    jz      .other
    jmp     .number
.ignore:
    mov     rcx, [rbx + TL_IGNORE]
    mov     rdx, [rbx + TL_IGNORE + 8]
    add     rdx, rcx
.range:
    cmp     rcx, rdx
    jae     .includes
    mov     eax, r12d
    sub     eax, [rcx]
    jb      .next_range
    cmp     r12d, [rcx + 4]
    ja      .next_range
    cmp     dword [rcx + 8], 2
    jne     .nothing
    test    al, 1
    jz      .nothing
.next_range:
    add     rcx, 12
    jmp     .range
.nothing:
    mov     r13, empty_text
.this:
    mov     rax, r13
    jmp     .out
.includes:
    xor     r13d, r13d
.include:
    xor     eax, eax
    cmp     r13, [rbx + TL_INCLUDES + 8]
    jae     .out
    mov     rdi, [rbx + TL_INCLUDES]
    mov     rdi, [rdi + r13]
    add     r13, 8
    call    get_source
    mov     rdi, rax
    mov     eax, r12d
    lea     edx, [r15 + 1]
    call    tl_find
    test    rax, rax
    jz      .include
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; tl_collect: the entries of rdi and what it includes to ct_flat, the most important
; ones last
tl_collect:
    push    rbx
    push    r12
    mov     rbx, rdi
    cmp     qword [rbx + TL_TAKEN], 0
    jne     .out
    mov     qword [rbx + TL_TAKEN], 1
    xor     r12d, r12d
.include:
    cmp     r12, [rbx + TL_INCLUDES + 8]
    jae     .own
    mov     rdi, [rbx + TL_INCLUDES]
    mov     rdi, [rdi + r12]
    add     r12, 8
    call    get_source
    mov     rdi, rax
    call    tl_of
    push    rax
    mov     rdi, rax
    call    tl_collect
    pop     rax
    cmp     qword [rbx + TL_MISSING], 0
    jne     .include
    mov     rax, [rax + TL_MISSING]
    mov     [rbx + TL_MISSING], rax
    jmp     .include
.own:
    mov     r12, [rbx + TL_ENTRIES + 8]
.entry:
    sub     r12, 16
    js      .out
    mov     rdi, ct_flat
    mov     esi, 8
    call    vec_room
    mov     rcx, [rbx + TL_ENTRIES]
    add     rcx, r12
    mov     [rax], rcx
    jmp     .entry
.out:
    pop     r12
    pop     rbx
    ret

; tl_compare: is the text of entry rdi after that of rsi?
tl_compare:
    mov     rdi, [rdi]
    mov     rsi, [rsi]
.number:
    mov     eax, [rdi]
    cmp     eax, [rsi]
    jne     .out
    add     rdi, 4
    add     rsi, 4
    test    eax, eax
    jnz     .number
.out:
    ret

; ---- what is not in the source ----------------------------------------------

; ct_byte_of: eax = a character that is needed, rsi = other names for it -> eax = its
; byte. Without one there is a message and CF.
ct_byte_of:
    push    rbx
    push    r12
    mov     r12d, eax
    mov     rbx, rsi
.name:
    movzx   edx, byte [rbx]
    test    edx, edx
    jz      .number
    lea     rsi, [rbx + 1]
    lea     rbx, [rsi + rdx]
    call    char_by_name
    jnz     .found
    jmp     .name
.number:
    mov     eax, r12d
    call    char_by_ucs
    jz      .none
.found:
    cmp     dword [rax + CH_COUNT], 1
    jne     .none
    movzx   eax, byte [rax + CH_BYTES]
    clc
    jmp     .out
.none:
    mov     rsi, ct_head
    call    err_str
    mov     eax, r12d
    call    say_ucs
    mov     rsi, ct_nochar
    call    err_str
    inc     qword [errors]
    stc
.out:
    pop     r12
    pop     rbx
    ret

; say_ucs: eax as U+0041
say_ucs:
    mov     rdx, rax
    mov     rax, num_buf + 1
    mov     word [num_buf], "U+"
    mov     ecx, 4
    cmp     edx, 0xFFFF
    jbe     .size
    mov     ecx, 8
.size:
    mov     byte [rax + rcx + 1], 0
    call    put_hex
    mov     rsi, num_buf
    jmp     err_str

; ct_default: the character eax, also with the names rsi, gets the bits edx
ct_default:
    push    rbx
    push    r12
    mov     ebx, eax
    mov     r12d, edx
    call    ct_byte_of
    jc      .wide
    or      [ct_class8 + rax*4], r12d
.wide:
    mov     eax, ebx
    mov     edx, r12d
    call    ct_add
    pop     r12
    pop     rbx
    ret

; ct_range: the same for eax to ecx
ct_range:
    push    rbx
    push    r12
    push    r13
    mov     ebx, eax
    mov     r12d, ecx
    mov     r13d, edx
.next:
    mov     [ct_single + 1], bl         ;its name can be the character
    mov     eax, ebx
    mov     rsi, ct_single
    mov     edx, r13d
    call    ct_default
    inc     ebx
    cmp     ebx, r12d
    jbe     .next
    pop     r13
    pop     r12
    pop     rbx
    ret
section .data
ct_single:
    db 1, 0, 0
section .text

; ct_imply: characters with one of the bits edx also get the bits ecx
ct_imply:
    xor     esi, esi
.byte:
    test    [ct_class8 + rsi*4], edx
    jz      .next_byte
    or      [ct_class8 + rsi*4], ecx
.next_byte:
    inc     esi
    cmp     esi, 256
    jb      .byte
    mov     rsi, [ct_names]
    mov     rdi, [ct_names + 8]
    add     rdi, rsi
    mov     r8, [ct_class]
.character:
    cmp     rsi, rdi
    jae     .out
    mov     eax, [rsi]
    add     rsi, 4
    test    [r8 + rax*4], edx
    jz      .character
    or      [r8 + rax*4], ecx
    jmp     .character
.out:
    ret

    %macro unless 2
    test    dword [cl_done], %1
    jnz     %2
    %endmacro

ct_defaults:
    push    rbx
    push    r12
    push    r13
    unless  C_UPPER, .lower
    mov     eax, 'A'
    mov     ecx, 'Z'
    mov     edx, C_UPPER
    call    ct_range
.lower:
    unless  C_LOWER, .alpha
    mov     eax, 'a'
    mov     ecx, 'z'
    mov     edx, C_LOWER
    call    ct_range
.alpha:
    unless  C_ALPHA, .digit
    mov     edx, C_UPPER | C_LOWER
    mov     ecx, C_ALPHA
    call    ct_imply
.digit:
    unless  C_DIGIT, .alnum
    mov     eax, '0'
    mov     ecx, '9'
    mov     edx, C_DIGIT
    call    ct_range
.alnum:
    mov     edx, C_ALPHA | C_DIGIT
    mov     ecx, C_ALNUM
    call    ct_imply
    unless  C_SPACE, .xdigit
    mov     rbx, .spaces
.space:
    movzx   eax, byte [rbx]
    test    eax, eax
    jz      .xdigit
    mov     rsi, [rbx + 1]
    mov     edx, C_SPACE
    call    ct_default
    add     rbx, 9
    jmp     .space
.xdigit:
    unless  C_XDIGIT, .blank
    mov     eax, '0'
    mov     ecx, '9'
    mov     edx, C_XDIGIT
    call    ct_range
    mov     eax, 'A'
    mov     ecx, 'F'
    mov     edx, C_XDIGIT
    call    ct_range
    mov     eax, 'a'
    mov     ecx, 'f'
    mov     edx, C_XDIGIT
    call    ct_range
.blank:
    unless  C_BLANK, .graph
    mov     eax, ' '
    mov     rsi, nm_space
    mov     edx, C_BLANK
    call    ct_default
    mov     eax, 9
    mov     rsi, nm_tab
    mov     edx, C_BLANK
    call    ct_default
.graph:
    unless  C_GRAPH, .print
    mov     edx, C_UPPER | C_LOWER | C_ALPHA | C_DIGIT | C_XDIGIT | C_PUNCT
    mov     ecx, C_GRAPH
    call    ct_imply
.print:
    unless  C_PRINT, .toupper
    mov     edx, C_UPPER | C_LOWER | C_ALPHA | C_DIGIT | C_XDIGIT | C_PUNCT
    mov     ecx, C_PRINT
    call    ct_imply
    mov     eax, ' '
    mov     rsi, nm_space
    mov     edx, C_PRINT
    call    ct_default

.toupper:
    test    byte [mp_done], 1
    jnz     .tolower
    mov     ebx, 'a'
.letter:
    mov     [ct_single + 1], bl
    mov     rsi, ct_single
    mov     eax, ebx
    call    ct_byte_of
    jc      .wide
    mov     r12d, eax
    lea     eax, [rbx - 32]
    mov     [ct_single + 1], al
    mov     rsi, ct_single
    call    ct_byte_of
    jc      .wide
    mov     [ct_map8 + r12], al
.wide:
    lea     eax, [rbx - 32]
    mov     rcx, [ct_map]
    mov     [rcx + rbx*4], eax
    inc     ebx
    cmp     ebx, 'z'
    jbe     .letter
.tolower:
    test    byte [mp_done], 2
    jnz     .outdigit
    xor     ebx, ebx                    ;the reverse of toupper
.each:
    cmp     rbx, [ct_names + 8]
    jae     .each_byte
    mov     rax, [ct_names]
    mov     r12d, [rax + rbx]
    add     rbx, 4
    mov     rcx, [ct_map]
    mov     eax, [rcx + r12*4]
    test    eax, eax
    jz      .each
    call    ct_use
    jc      .each
    mov     rcx, [ct_map + 8]
    mov     [rcx + rax*4], r12d
    jmp     .each
.each_byte:
    xor     ebx, ebx
.reverse:
    movzx   eax, byte [ct_map8 + rbx]
    test    eax, eax
    jz      .next_byte
    mov     [ct_map8 + 256 + rax], bl
.next_byte:
    inc     ebx
    cmp     ebx, 256
    jb      .reverse

.outdigit:
    mov     rbx, [ct_nout]
    cmp     rbx, 10
    je      .out
    test    rbx, rbx
    jz      .digits
    mov     qword [lx_name], 0
    lexerr  "LC_CTYPE: outdigit must have ten characters"
.digits:
    mov     r13, rbx
    shl     r13, 4
    add     r13, ct_out
    mov     eax, ebx
    call    ct_ten
    mov     [r13], rax
    lea     eax, [rbx + '0']
    mov     [r13 + 8], rax
    inc     ebx
    cmp     ebx, 10
    jb      .digits
    mov     qword [ct_nout], 10
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret

section .rodata
.spaces:
    db ' '
    dq nm_space
    db 12
    dq nm_feed
    db 10
    dq nm_newline
    db 13
    dq nm_return
    db 9
    dq nm_tab
    db 11
    dq nm_vtab
    db 0
section .text

; ct_ten: eax = 0 to 9 -> rax = the character for this digit. When the character set
; has none, it is ASCII, with a message.
ct_ten:
    push    rbx
    mov     ebx, eax
    mov     rdi, cm_codes
    lea     rsi, [ct_digits + rax]
    mov     edx, 1
    call    map_find
    jz      .number
    mov     rax, [rax + ME_VALUE]
    jmp     .out
.number:
    lea     eax, [rbx + '0']
    call    char_by_ucs
    jnz     .out
    mov     qword [lx_name], 0
    lexerr  "LC_CTYPE: the character map does not have all digits"
    mov     edi, CH_SIZE
    call    alloc
    lea     ecx, [rbx + '0']
    mov     [rax + CH_BYTES], cl
    mov     dword [rax + CH_COUNT], 1
.out:
    pop     rbx
    ret

; ct_check: edi = bits of the character or byte esi -> eax = the bits with those that
; they imply. rbp = 1 for a byte.
ct_check:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    mov     r12d, edi
    mov     r13d, edi
    mov     r14d, esi
    xor     ebx, ebx
.first:
    bt      r12d, ebx
    jnc     .next_first
    lea     eax, [rbx + rbx*2]
    lea     r15, [class_rules + rax*2]
    movzx   eax, word [r15 + 4]
    or      r13d, eax
    xor     ecx, ecx
.second:
    mov     rdx, ct_butnot
    movzx   eax, word [r15]
    bt      eax, ecx
    jnc     .may
    bt      r12d, ecx
    jnc     .say
.may:
    mov     rdx, ct_andin
    movzx   eax, word [r15 + 2]
    bt      eax, ecx
    jnc     .next
    bt      r12d, ecx
    jnc     .next
.say:
    push    rcx
    push    rdx
    inc     qword [errors]
    mov     rsi, ct_head
    call    err_str
    test    ebp, ebp
    jz      .character
    mov     rsi, ct_byte
    call    err_str
    mov     eax, r14d
    call    fmt_uint
    call    err_bytes
    jmp     .said
.character:
    mov     rsi, ct_char
    call    err_str
    mov     eax, r14d
    call    say_ucs
.said:
    mov     rsi, ct_isin
    call    err_str
    mov     rsi, [cl_names + rbx*8]
    call    err_str
    pop     rsi
    call    err_str
    mov     rcx, [rsp]
    mov     rsi, [cl_names + rcx*8]
    call    err_str
    mov     rsi, lx_newline
    call    err_str
    pop     rcx
.next:
    inc     ecx
    cmp     ecx, 12
    jb      .second
.next_first:
    inc     ebx
    cmp     ebx, 12
    jb      .first
    mov     eax, r13d
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; ct_space: eax = the bits of the space -> eax = with print. CF and a message when it
; is not in the right classes.
ct_space:
    mov     ecx, eax
    and     ecx, C_SPACE | C_BLANK | C_PUNCT | C_GRAPH
    or      eax, C_PRINT
    cmp     ecx, C_SPACE | C_BLANK
    je      .good
    mov     qword [lx_name], 0
    lexerr  "LC_CTYPE: the space must be in space and blank, and not in punct or graph"
    stc
    ret
.good:
    clc
    ret

; ct_widths: call r12 with each character of the WIDTH section, eax, and edx = its
; width
ct_widths:
    push    rbx
    push    r13
    push    r14
    push    r15
    mov     r13, [cm_widths]
    mov     r14, [cm_widths + 8]
    add     r14, r13
.rule:
    cmp     r13, r14
    jae     .out
    mov     rsi, [r13]
    mov     rdi, ct_scratch             ;count these bytes up
    mov     r15d, [rsi + CH_COUNT]
    add     rsi, CH_BYTES
    movsq
    movsq
.bytes:
    mov     rdi, [r13 + 8]
    add     rdi, CH_BYTES
    mov     rsi, ct_scratch
    mov     ecx, r15d
    cmp     ecx, ecx
    repe    cmpsb
    ja      .next
    mov     rdi, cm_codes
    mov     rsi, ct_scratch
    mov     edx, r15d
    call    map_find
    jz      .up
    mov     rax, [rax + ME_VALUE]
    mov     eax, [rax + CH_UCS]
    cmp     eax, NO_UCS
    je      .up
    mov     edx, [r13 + 16]
    call    r12
.up:
    mov     ecx, r15d
.carry:
    dec     ecx
    js      .next
    inc     byte [ct_scratch + rcx]
    jz      .carry
    jmp     .bytes
.next:
    add     r13, 24
    jmp     .rule
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     rbx
    ret

; ct_each: call r12 with the number of each character of the character map, eax
ct_each:
    push    rbx
    push    r13
    mov     rbx, [cm_names]
    mov     r13, [cm_names + MAP_COUNT]
.next:
    test    r13, r13
    jz      .out
    mov     rax, [rbx + ME_VALUE]
    add     rbx, ME_SIZE
    dec     r13
    mov     eax, [rax + CH_UCS]
    cmp     eax, NO_UCS
    je      .next
    call    r12
    jmp     .next
.out:
    pop     r13
    pop     rbx
    ret

; ct_finish: add what is missing, and look for mistakes
ct_finish:
    push    rbx
    push    rbp
    push    r12
    push    r13
    call    ct_defaults
    xor     ebx, ebx
    xor     ebp, ebp
.character:
    cmp     rbx, [ct_names + 8]
    jae     .bytes
    mov     rax, [ct_names]
    mov     esi, [rax + rbx]
    mov     r12d, esi
    mov     rax, [ct_class]
    mov     edi, [rax + rsi*4]
    test    edi, edi
    jz      .next
    call    ct_check
    mov     rcx, [ct_class]
    mov     [rcx + r12*4], eax
.next:
    add     rbx, 4
    jmp     .character
.bytes:
    xor     ebx, ebx
    mov     ebp, 1
.byte:
    mov     esi, ebx
    mov     edi, [ct_class8 + rbx*4]
    call    ct_check
    mov     [ct_class8 + rbx*4], eax
    inc     ebx
    cmp     ebx, 256
    jb      .byte

    mov     rbx, [ct_class]
    mov     eax, [rbx + ' '*4]
    call    ct_space
    jc      .space8
    mov     [rbx + ' '*4], eax
.space8:
    mov     eax, ' '
    mov     rsi, nm_space
    call    ct_byte_of
    jc      .case
    lea     rbx, [ct_class8 + rax*4]
    mov     eax, [rbx]
    call    ct_space
    jc      .case
    mov     [rbx], eax

.case:                                  ;are only the 26 letters like in ASCII?
    xor     ebx, ebx
.each_byte:
    mov     ecx, ebx
    mov     edx, ebx
    lea     eax, [rbx - 'A']
    cmp     eax, 26
    jae     .not_upper
    lea     edx, [rbx + 32]
    movzx   eax, byte [ct_map8 + rdx]
    cmp     eax, ebx
    jne     .odd
    movzx   eax, byte [ct_map8 + 256 + rdx]
    cmp     eax, edx
    jne     .odd
    jmp     .compare
.not_upper:
    lea     eax, [rbx - 'a']
    cmp     eax, 26
    jb      .next_byte
.compare:
    cmp     cl, [ct_map8 + rbx]
    jne     .odd
    cmp     dl, [ct_map8 + 256 + rbx]
    je      .next_byte
.odd:
    mov     qword [ct_oddcase], 1
.next_byte:
    inc     ebx
    cmp     ebx, 256
    jb      .each_byte

    mov     r12, ct_use                 ;these count as used, in this order
    call    ct_widths
    mov     r12, ct_use
    call    ct_each

    mov     rax, [ct_digit + 8]         ;digits: only whole tens stay
    xor     edx, edx
    mov     ecx, 160
    div     rcx
    test    edx, edx
    jz      .tens
    sub     [ct_digit + 8], rdx
    mov     qword [lx_name], 0
    lexerr  "LC_CTYPE: digit does not have groups of ten characters"
.tens:
    xor     ebp, ebp
    pop     r13
    pop     r12
    pop     rbp
    pop     rbx
    ret

; ct_choose: rdi = vector, ecx = 0 to take the groups of ten digits that the character
; set has, 1 for those that have numbers. Without any there is 0 to 9.
ct_choose:
    push    rbx
    push    rbp
    push    r12
    push    r13
    push    r14
    mov     r12, rdi
    mov     r13d, ecx
    xor     ebx, ebx
.group:
    cmp     rbx, [ct_digit + 8]
    jae     .taken
    mov     rsi, [ct_digit]
    add     rsi, rbx
    mov     rdx, rsi
    mov     ecx, 10
.digit:
    test    r13d, r13d
    jnz     .number
    cmp     qword [rdx], 0
    je      .next
    jmp     .good
.number:
    cmp     qword [rdx + 8], NO_UCS
    je      .next
.good:
    add     rdx, 16
    dec     ecx
    jnz     .digit
    mov     rdx, rsi
    mov     rdi, r12
    mov     esi, 160
    call    vec_room
    mov     rdi, rax
    mov     rsi, rdx
    mov     ecx, 20
    rep     movsq
.next:
    add     rbx, 160
    jmp     .group
.taken:
    cmp     qword [r12 + 8], 0
    jne     .out
    xor     ebx, ebx
.default:
    lea     eax, [rbx + '0']
    test    r13d, r13d
    jnz     .put
    mov     eax, ebx
    call    ct_ten
.put:
    mov     r14, rax
    mov     rdi, r12
    mov     esi, 16
    call    vec_room
    mov     [rax], r14
    mov     [rax + 8], r14
    inc     ebx
    cmp     ebx, 10
    jb      .default
.out:
    pop     r14
    pop     r13
    pop     r12
    pop     rbp
    pop     rbx
    ret

; ---- the file ---------------------------------------------------------------

section .bss
    ct_mbdigit  resq 3
    ct_wcdigit  resq 3
    tl_from     resq 3                  ;vectors: the tables for the file
    tl_fromidx  resq 3
    tl_to       resq 3
    tl_toidx    resq 3
section .text

; ct_width_of: the character eax has the width edx, if it can be printed
ct_width_of:
    cmp     eax, UCS_LIMIT
    jae     .out
    mov     rcx, [ct_class]
    test    dword [rcx + rax*4], C_PRINT
    jz      .out
    mov     rdi, ct_width
    jmp     t3_set
.out:
    ret

; ct_tables: sort what replaces characters
ct_tables:
    push    rbx
    push    r12
    push    r13
    mov     rdi, [ct_tl]
    call    tl_collect
    mov     rdi, [ct_flat]
    mov     rsi, [ct_flat + 8]
    shr     rsi, 3
    jz      .out
    lea     r12, [rsi*8]
    mov     rdx, tl_compare
    call    msort
    mov     rbx, rax
    add     r12, rax
.entry:
    mov     r13, [rbx]
    add     rbx, 8
    cmp     rbx, r12
    jae     .last
    mov     rdi, r13                    ;the last of equal ones counts
    mov     rsi, [rbx]
    call    tl_compare
    je      .entry
.last:
    mov     rdi, tl_fromidx
    mov     rdx, [tl_from + 8]
    call    .index
    mov     rdi, tl_toidx
    mov     rdx, [tl_to + 8]
    call    .index
    mov     rdi, tl_from
    mov     rdx, [r13]
    call    .text
    mov     r13, [r13 + 8]
.other:
    mov     rdx, [r13]
    add     r13, 8
    test    rdx, rdx
    jz      .end
    mov     rdi, tl_to
    call    .text
    jmp     .other
.end:
    mov     rdi, tl_to
    mov     rdx, empty_text
    call    .text
    cmp     rbx, r12
    jb      .entry
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret
.index:
    mov     esi, 4
    call    vec_room
    shr     rdx, 2
    mov     [rax], edx
    ret
.text:
    mov     esi, 4
    call    vec_room
    mov     ecx, [rdx]
    mov     [rax], ecx
    add     rdx, 4
    test    ecx, ecx
    jnz     .text
    ret

; tl_ranges: rax = how many ranges are ignored
tl_ranges:
    mov     rbx, [ct_tl]
    mov     rax, [rbx + TL_IGNORE + 8]
    xor     edx, edx
    mov     ecx, 12
    div     rcx
    ret

ctype_category:
    push    rbx
    push    r12
    push    r13
    push    r14
    mov     edi, UCS_LIMIT
    call    xalloc
    mov     [ct_seen], rax
    mov     edi, UCS_LIMIT * 4
    call    xalloc
    mov     [ct_class], rax
    mov     rsi, .standard
    mov     r12d, 12
.class:
    mov     rax, rsi
    push    rsi
    call    add_class
    pop     rdi
    call    text_end
    lea     rsi, [rdi + 1]
    dec     r12d
    jnz     .class
    mov     rax, .upper
    call    add_map
    mov     rax, .lower
    call    add_map
    xor     ebx, ebx
.byte:
    mov     eax, ebx
    call    ct_use
    mov     [ct_map8 + rbx], bl
    mov     [ct_map8 + 256 + rbx], bl
    mov     rax, [ct_map]
    mov     [rax + rbx*4], ebx
    mov     rax, [ct_map + 8]
    mov     [rax + rbx*4], ebx
    inc     ebx
    cmp     ebx, 256
    jb      .byte
    movzx   eax, byte [cm_nonascii]
    mov     [ct_nonascii], rax

    mov     edi, TL_SIZE
    call    alloc
    mov     [ct_tl], rax
    mov     rbx, rax
    mov     rdi, [in_name]
    call    get_source
    mov     [rax + SF_TRANSLIT], rbx
    mov     rdi, rax
    call    ct_read
    jnc     .read
    mov     qword [lx_name], 0
    lexwarn "there is no definition of LC_CTYPE"
.read:
    call    ct_finish
    mov     rdi, ct_mbdigit
    xor     ecx, ecx
    call    ct_choose
    mov     rdi, ct_wcdigit
    mov     ecx, 1
    call    ct_choose
    xor     ebx, ebx
.outdigit:
    cmp     qword [ct_out + rbx], 0
    je      .no_digit
    cmp     qword [ct_out + rbx + 8], NO_UCS
    jne     .next_digit
.no_digit:
    mov     qword [lx_name], 0
    lexerr  "LC_CTYPE: the character set does not have all characters of outdigit"
    mov     qword [ct_out + rbx], .question
    cmp     qword [ct_out + rbx + 8], NO_UCS
    jne     .next_digit
    mov     qword [ct_out + rbx + 8], '?'
.next_digit:
    add     ebx, 16
    cmp     ebx, 160
    jb      .outdigit

    mov     rdi, ct_width
    mov     eax, 7
    mov     ecx, 9
    mov     edx, 1
    mov     esi, -1
    call    t3_init
    mov     r12, .default_width
    call    ct_each
    mov     r12, ct_width_of
    call    ct_widths
    mov     rdi, ct_width
    xor     eax, eax
    xor     edx, edx
    call    t3_set
    call    ct_tables

    mov     rdi, [cl_count]
    add     rdi, [mp_count]
    add     rdi, CT_FIXED
    call    lf_begin
    call    ct_write
    xor     edi, edi
    mov     esi, 0x20090720
    call    lf_end
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret
.default_width:
    mov     edx, [cm_width]
    jmp     ct_width_of

    [section .rodata]
.standard:
    db "upper", 0, "lower", 0, "alpha", 0, "digit", 0, "xdigit", 0, "space", 0, "print", 0
    db "graph", 0, "blank", 0, "cntrl", 0, "punct", 0, "alnum", 0
.upper:
    db "toupper", 0
.lower:
    db "tolower", 0
    align 8
.question:
    dq 0
    dd NO_UCS, 1
    db "?"
    times 15 db 0
section .text

; ct_write: all elements of the file, in the order of <langinfo.h>
ct_write:
    push    rbx
    push    r12
    push    r13
    mov     rdi, ct_scratch             ;CLASS, with the upper half in front again
    xor     ecx, ecx
.class8:
    lea     eax, [rcx + 128]
    movzx   eax, al
    cmp     ecx, 127
    jne     .class8_bits
    xor     edx, edx
    jmp     .class8_put
.class8_bits:
    mov     edx, [ct_class8 + rax*4]
    rol     dx, 8                       ;bit 0 is that of the first byte
.class8_put:
    mov     [rdi + rcx*2], dx
    inc     ecx
    cmp     ecx, 384
    jb      .class8
    mov     rsi, rdi
    mov     edx, 768
    call    lf_raw
    xor     ebx, ebx                    ;TOUPPER and TOLOWER, with a gap after each
    call    .map8
    call    lf_offset
    mov     ebx, 256
    call    .map8
    call    lf_offset
    mov     rsi, [ct_class]             ;CLASS32
    mov     rdi, ct_scratch
    mov     ecx, 256
.class32:
    lodsd
    bswap   eax
    stosd
    dec     ecx
    jnz     .class32
    mov     rsi, ct_scratch
    mov     edx, 1024
    call    lf_raw
    mov     ebx, 4
.gap:
    call    lf_offset
    dec     ebx
    jnz     .gap
    mov     rbx, cl_names
    mov     r12, [cl_count]
    call    .name_list
    mov     rbx, mp_names
    mov     r12, [mp_count]
    call    .name_list
    mov     rdi, ct_width
    call    t3_write
    mov     rax, [cm_max]
    call    lf_num
    mov     rsi, [cm_set]
    call    lf_text
    mov     rbx, [ct_map]
    call    .map32
    mov     rbx, [ct_map + 8]
    call    .map32
    mov     eax, CT_FIXED
    call    lf_num
    mov     eax, CT_FIXED
    add     eax, [cl_count]
    call    lf_num

    mov     rax, [ct_mbdigit + 8]
    mov     ecx, 160
    xor     edx, edx
    div     rcx
    call    lf_num
    xor     ebx, ebx
.indigit:                               ;each digit of all groups together
    call    lf_open
    mov     r12, rbx
.indigit_group:
    mov     rsi, [ct_mbdigit]
    mov     rsi, [rsi + r12]
    call    .character
    add     r12, 160
    cmp     r12, [ct_mbdigit + 8]
    jb      .indigit_group
    call    lf_close
    add     ebx, 16
    cmp     ebx, 160
    jb      .indigit
    mov     rax, [ct_wcdigit + 8]
    mov     ecx, 160
    xor     edx, edx
    div     rcx
    call    lf_num
    xor     ebx, ebx
.wide_digit:
    call    lf_open
    mov     r12, rbx
.wide_group:
    mov     rax, [ct_wcdigit]
    mov     eax, [rax + r12 + 8]
    call    lf_num
    add     r12, 160
    cmp     r12, [ct_wcdigit + 8]
    jb      .wide_group
    call    lf_close
    add     ebx, 16
    cmp     ebx, 160
    jb      .wide_digit
    xor     ebx, ebx
.outdigit:
    call    lf_open
    mov     rsi, [ct_out + rbx]
    call    .character
    call    lf_close
    add     ebx, 16
    cmp     ebx, 160
    jb      .outdigit
    xor     ebx, ebx
.wide_out:
    mov     eax, [ct_out + rbx + 8]
    call    lf_num
    add     ebx, 16
    cmp     ebx, 160
    jb      .wide_out

    mov     rax, [tl_fromidx + 8]
    shr     rax, 2
    call    lf_num
    mov     rbx, tl_fromidx
    call    .vector
    mov     rbx, tl_from
    call    .vector
    mov     rbx, tl_toidx
    call    .vector
    mov     rbx, tl_to
    call    .vector
    mov     rbx, [ct_tl]
    mov     r12, [rbx + TL_MISSING]
    xor     edx, edx
    test    r12, r12
    jz      .missing
.missing_length:
    cmp     dword [r12 + rdx*4], 0
    je      .missing
    inc     edx
    jmp     .missing_length
.missing:
    mov     r13d, edx
    mov     eax, edx
    call    lf_num
    lea     edx, [r13*4]
    mov     rsi, r12
    call    lf_nums
    call    ct_ignored
    mov     rax, [ct_nonascii]
    call    lf_num
    mov     rax, [ct_oddcase]
    call    lf_num

    xor     ebx, ebx
.class_table:
    cmp     rbx, [cl_count]
    jae     .maps
    call    lf_align                    ;first the bits of all bytes, which the
    mov     rdi, lf_data                ;offset does not count
    mov     esi, 32
    call    vec_room
    mov     rdi, rax
    cmp     ebx, 11
    ja      .wide_table
    xor     ecx, ecx
.byte_bit:
    bt      [ct_class8 + rcx*4], ebx
    jnc     .next_bit
    bts     [rdi], ecx
.next_bit:
    inc     ecx
    cmp     ecx, 256
    jb      .byte_bit
.wide_table:
    mov     rdi, ct_table
    mov     eax, 4
    mov     ecx, 7
    mov     edx, 4
    xor     esi, esi
    call    t3_init
    mov     dword [ct_table + T3_BITS], 5
    xor     r12d, r12d
.member:
    cmp     r12, [ct_names + 8]
    jae     .class_done
    mov     rax, [ct_names]
    mov     r13d, [rax + r12]
    add     r12, 4
    mov     rax, [ct_class]
    mov     eax, [rax + r13*4]
    bt      eax, ebx
    jnc     .member
    mov     rdi, ct_table
    mov     eax, r13d
    shr     eax, 5
    call    t3_place
    mov     edx, r13d
    and     edx, 31
    bts     dword [rax], edx
    jmp     .member
.class_done:
    mov     rdi, ct_table
    call    t3_write
    inc     ebx
    jmp     .class_table

.maps:
    xor     ebx, ebx
.map_table:
    cmp     rbx, [mp_count]
    jae     .out
    mov     rdi, ct_table
    mov     eax, 7
    mov     ecx, 9
    mov     edx, 4
    xor     esi, esi
    call    t3_init
    xor     r12d, r12d
.pair:
    cmp     r12, [ct_names + 8]
    jae     .map_done
    mov     rax, [ct_names]
    mov     eax, [rax + r12]
    add     r12, 4
    mov     rdx, [ct_map + rbx*8]
    mov     edx, [rdx + rax*4]
    test    edx, edx
    jz      .pair
    sub     edx, eax                    ;the difference is stored
    mov     rdi, ct_table
    call    t3_set
    jmp     .pair
.map_done:
    mov     rdi, ct_table
    call    t3_write
    inc     ebx
    jmp     .map_table
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret

.vector:
    mov     rsi, [rbx]
    mov     rdx, [rbx + 8]
    jmp     lf_nums

.character:                             ;the bytes of rsi, and a 0
    mov     edx, [rsi + CH_COUNT]
    push    rdx
    add     rsi, CH_BYTES
    call    lf_raw
    pop     rdx
    xor     eax, eax
    jmp     lf_byte

.name_list:
    call    lf_open
.name:
    test    r12, r12
    jz      .names_end
    mov     rsi, [rbx]
    call    lf_text
    add     rbx, 8
    dec     r12
    jmp     .name
.names_end:
    xor     eax, eax
    call    lf_byte
    call    lf_align
    jmp     lf_close

.map8:                                  ;the map at ct_map8 + rbx
    mov     rdi, ct_scratch
    xor     ecx, ecx
.map8_byte:
    lea     eax, [rcx + 128]
    movzx   eax, al
    movzx   eax, byte [ct_map8 + rbx + rax]
    cmp     ecx, 127
    jne     .map8_put
    mov     eax, -1                     ;EOF
.map8_put:
    stosd
    inc     ecx
    cmp     ecx, 384
    jb      .map8_byte
    mov     rsi, ct_scratch
    mov     edx, 1536
    jmp     lf_nums

.map32:                                 ;the first 256 of the map rbx
    xor     ecx, ecx
.map32_byte:
    mov     eax, [rbx + rcx*4]
    test    eax, eax
    jnz     .map32_put
    mov     eax, ecx
.map32_put:
    mov     [ct_scratch + rcx*4], eax
    inc     ecx
    cmp     ecx, 256
    jb      .map32_byte
    mov     rsi, ct_scratch
    mov     edx, 1024
    jmp     lf_nums

; ct_ignored: how many ranges are ignored, and those
ct_ignored:
    push    rbx
    push    r12
    push    r13
    call    tl_ranges
    mov     r12, rax
    call    lf_num
    call    lf_open
    test    r12, r12
    jz      .out
    mov     r13, [rbx + TL_IGNORE]
.range:
    mov     eax, [r13]
    call    lf_num
    mov     eax, [r13 + 4]
    call    lf_num
    mov     eax, [r13 + 8]
    call    lf_num
    add     r13, 12
    dec     r12
    jnz     .range
.out:
    call    lf_close
    pop     r13
    pop     r12
    pop     rbx
    ret

    %endif
