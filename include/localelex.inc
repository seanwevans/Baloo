; include/localelex.inc -- read locale and character map sources (localedef).
;
; Memory that is never given back:
;   alloc       rdi = bytes -> rax, zeroed. Only rax changes.
;   vec_room    rdi = vector, rsi = bytes -> rax = place for them at its end,
;               which moves on. Only rax changes. A vector is three quadwords:
;               address, bytes used, bytes there are. What was added stays put
;               only until the next call.
;   keep_text   rsi, rdx = text -> rax = a copy with a NUL. Only rax changes.
; Tables of names, which keep the order in which these were added:
;   map_init    rdi = map (MAP_SIZE bytes)
;   map_find    rdi = map, rsi, rdx = key -> rax = its entry, 0 and ZF when
;               there is none
;   map_add     the same with rcx = value -> rax = entry. CF when it was there
;               already; its value stays then.
; Tokens:
;   lx_token    -> eax = the next one of the source, see tk_*
;   lx_skip     leave the rest of the line, lx_skip_all does so after an error
;               message when something is there
;   lx_push, lx_pop   put a source aside and go on with it
;   source_error      rsi = text: what is wrong in this line. The macro
;               lexerr "text" does this, with the text of the token when a
;               second operand is there.
; Character maps:
;   charmap_read      rdi = file name or 0
;   char_by_name      rsi, rdx = name -> rax = the character or 0 and ZF
;   char_by_ucs       eax = number -> the same
;
; Needs include/util.inc, slurp.inc and gunzip.inc. Everything preserves rbx, rbp
; and r12-r15.

    %ifndef BALOO_LOCALELEX_INC
    %define BALOO_LOCALELEX_INC

    %define NO_UCS -2                   ;a character with no known number
    %define UCS_LIMIT 0x110000
    %define AR_PIECE (1 << 21)          ;how much memory to take at once

; a character: name, number, count of bytes, and these
    %define CH_NAME 0
    %define CH_UCS 8
    %define CH_COUNT 12
    %define CH_BYTES 16
    %define CH_SIZE 32

; an entry of a map
    %define ME_KEY 0
    %define ME_LEN 8
    %define ME_HASH 12
    %define ME_VALUE 16
    %define ME_SIZE 24

; a map
    %define MAP_VEC 0
    %define MAP_SLOTS 24
    %define MAP_MASK 32
    %define MAP_COUNT 40
    %define MAP_SIZE 48

; tokens, then the words that mean something
    %define tk_eof 0
    %define tk_eol 1
    %define tk_ucs 2                    ;a character by its number: [tk_num]
    %define tk_symbol 3                 ;<name>: [tk_str], [tk_len]
    %define tk_ident 4                  ;any other word
    %define tk_string 5                 ;[tk_str] is 0 when it has unknown characters
    %define tk_number 6
    %define tk_minus1 7
    %define tk_bytes 8                  ;/x20: [tk_len] of them at tk_raw
    %define tk_semi 9
    %define tk_comma 10
    %define tk_open 11
    %define tk_close 12
    %define tk_error 13
    %define tk_dots2 14                 ;..
    %define tk_dots3 15                 ;...
    %define tk_dots4 16                 ;....
    %define tk_dots2_2 17               ;..(2)..
    %define tk_dots4_2 18               ;....(2)....
    %define tk_words 32

; words "name", ...: kw_name for each, in a table with numbers from tk_words
    %assign kw_next tk_words
    %macro kword 1-*
    %rep %0
    %deftok %%id %1
    namedword %%id, %1
    %rotate 1
    %endrep
    %endmacro

; namedword NAME, "word": the same for a word that is no name for NASM
    %macro namedword 2
    %strlen %%length %2
    db %%length + 1, %2, 0
    %assign kw_%1 kw_next
    %assign kw_next kw_next + 1
    %endmacro

    %macro lexerr 1-2
    [section .rodata]
%%text:
    db %1, 0
    __SECT__
    mov     rsi, %%text
    %if %0 == 2
    call    source_error_token
    %else
    call    source_error
    %endif
    %endmacro

    %macro lexwarn 1
    [section .rodata]
%%text:
    db %1, 0
    __SECT__
    mov     rsi, %%text
    call    source_warning
    %endmacro

section .rodata
locale_words:
    kword "escape_char", "comment_char", "repertoiremap", "include", "END", "copy"
    kword "LC_CTYPE", "LC_NUMERIC", "LC_TIME", "LC_COLLATE", "LC_MONETARY", "LC_MESSAGES"
    kword "LC_ALL", "LC_PAPER", "LC_NAME", "LC_ADDRESS", "LC_TELEPHONE", "LC_MEASUREMENT"
    kword "LC_IDENTIFICATION"
    kword "upper", "lower", "alpha", "digit", "xdigit", "space", "print", "graph", "blank"
    kword "cntrl", "punct", "alnum", "outdigit", "charclass", "class", "charconv"
    kword "toupper", "tolower", "map", "translit_start", "translit_end", "translit_ignore"
    kword "default_missing"
    kword "codepoint_collation", "coll_weight_max"
    namedword collating_element, "collating-element"
    kword "script"
    namedword section_symbol, "section-symbol"
    namedword collating_symbol, "collating-symbol"
    namedword symbol_equivalence, "symbol-equivalence"
    kword "order_start", "order_end", "from", "forward", "backward", "position"
    kword "UNDEFINED", "IGNORE"
    namedword reorder_after, "reorder-after"
    namedword reorder_end, "reorder-end"
    namedword reorder_sections_after, "reorder-sections-after"
    kword "define", "undef", "ifdef", "else", "elifdef", "elifndef"
    namedword reorder_sections_end, "reorder-sections-end"
    kword "endif", "ifndef"
    db 0
charmap_words:
    kword "CHARMAP", "WIDTH", "WIDTH_VARIABLE", "WIDTH_DEFAULT", "code_set_name", "mb_cur_max"
    kword "mb_cur_min", "g0esc", "g1esc", "g2esc", "g3esc", "escseq", "addset"
    db 0

    cm_default  db "ANSI_X3.4-1968", 0
    cm_dir      db "/usr/share/i18n/charmaps/", 0
    cm_sub      db "/charmaps/", 0
    lx_i18npath db "I18NPATH=", 0
    lx_gz       db ".gz", 0
    lx_quote    db " '", 0
    lx_endquote db "'", 10, 0
    lx_newline  db 10, 0
    lx_warning  db "warning: ", 0
    cm_ascii    db "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789!"
    db '"', "#%&'()*+,-./:;<=>?[\]^_{|}~ ", 9, 11, 12, 0
    cm_ascii_len equ $ - cm_ascii

section .bss
    ar_ptr      resq 1                  ;free memory, and its end
    ar_end      resq 1
    ar_own      resq 1
    errors      resq 1                  ;how many there were
    warnings    resq 1
    be_quiet    resb 1
    alignb  8

lx_state:                               ;the source, as lx_push keeps it
    lx_pos      resq 1
    lx_start    resq 1
    lx_end      resq 1
    lx_line     resq 1
    lx_name     resq 1                  ;of the file, or 0
    lx_words    resq 1                  ;the map of words, or 0
    lx_file     resq 1                  ;for the user
    lx_esc      resd 1
    lx_com      resd 1
    lx_raw      resq 1                  ;take strings as they are
    lx_bad      resq 1
lx_vectors:
    lx_buf      resq 3                  ;vectors: the token, a name in it, the
    lx_sym      resq 3                  ;same with 32 bits for each character
    lx_wbuf     resq 3
    LX_SIZE equ $ - lx_state

    lx_prev     resq 1                  ;what lx_unget goes back to
    lx_pline    resq 1
    tk_num      resq 1
    tk_str      resq 1
    tk_len      resq 1
    tk_wide     resq 1                  ;the string as numbers, up to a 0
    tk_wlen     resq 1                  ;how many, with the 0
    tk_raw      resb 24
    path_buf    resb 4352

    cm_names    resb MAP_SIZE
    cm_codes    resb MAP_SIZE           ;by bytes
    cm_ucs      resq 1                  ;character of each number
    cm_set      resq 1                  ;name of the character set
    cm_min      resq 1
    cm_max      resq 1
    cm_width    resq 1                  ;the default
    cm_widths   resq 3                  ;vector: first, last, width
    cm_nonascii resb 1
    alignb  8
    cm_from     resq 2                  ;names in a range, and their length
    cm_to       resq 2
    cm_step     resq 1
    cm_dec      resq 1                  ;1 if names are counted in decimal

section .text

alloc:
    add     rdi, 7
    and     rdi, -8
    mov     rax, [ar_ptr]
    add     rax, rdi
    cmp     rax, [ar_end]
    ja      .more
    mov     [ar_ptr], rax
    sub     rax, rdi
    ret
.more:
    push    rcx
    push    rdx
    push    rsi
    push    rdi
    push    r8
    push    r9
    push    r10
    push    r11
    cmp     rdi, AR_PIECE / 8
    jae     .map                        ;big ones do not end the current piece
    mov     edi, AR_PIECE
.map:
    push    rdi
    call    xalloc
    mov     [ar_own], rax
    pop     rcx
    cmp     rcx, AR_PIECE               ;a piece, or a big one of that size
    jne     .mapped
    mov     [ar_ptr], rax
    add     rax, rcx
    mov     [ar_end], rax
.mapped:
    pop     r11
    pop     r10
    pop     r9
    pop     r8
    pop     rdi
    pop     rsi
    pop     rdx
    pop     rcx
    cmp     rdi, AR_PIECE / 8
    jb      alloc
    mov     rax, [ar_own]
    ret

vec_room:
    mov     rax, [rdi + 8]
    add     rax, rsi
    cmp     rax, [rdi + 16]
    ja      .grow
    mov     [rdi + 8], rax
    sub     rax, rsi
    add     rax, [rdi]
    ret
.grow:
    push    rcx
    push    rsi
    push    rdi
    push    r8
    mov     r8, rdi
    lea     rdi, [rax*2 + 64]
    call    alloc
    mov     [r8 + 16], rdi
    mov     rsi, [r8]
    mov     rdi, rax
    mov     rcx, [r8 + 8]
    rep     movsb
    mov     [r8], rax
    pop     r8
    pop     rdi
    pop     rsi
    pop     rcx
    jmp     vec_room

keep_text:
    push    rcx
    push    rsi
    push    rdi
    lea     rdi, [rdx + 1]
    call    alloc
    mov     rdi, rax
    mov     rcx, rdx
    rep     movsb
    pop     rdi
    pop     rsi
    pop     rcx
    ret

map_init:
    push    rdi
    mov     r8, rdi
    xor     eax, eax
    mov     ecx, MAP_SIZE / 8
    rep     stosq
    mov     edi, 256*4
    call    alloc
    mov     [r8 + MAP_SLOTS], rax
    mov     qword [r8 + MAP_MASK], 255
    pop     rdi
    ret

; map_hash: r8d = a number for the key rsi, rdx. Clobbers rax, r9.
map_hash:
    mov     r8d, 0x811C9DC5
    xor     r9d, r9d
.byte:
    cmp     r9, rdx
    jae     .mix
    movzx   eax, byte [rsi + r9]
    xor     r8d, eax
    imul    r8d, r8d, 0x01000193
    inc     r9
    jmp     .byte
.mix:
    mov     eax, r8d
    shr     eax, 15
    xor     r8d, eax
    ret

; map_seek: the slot of a key -> r10 = its address, rax = the entry or 0
map_seek:
    call    map_hash
    mov     r9d, r8d
.slot:
    and     r9, [rdi + MAP_MASK]
    mov     r10, [rdi + MAP_SLOTS]
    lea     r10, [r10 + r9*4]
    mov     eax, [r10]
    test    eax, eax
    jz      .out
    dec     eax
    lea     rax, [rax + rax*2]
    shl     rax, 3
    add     rax, [rdi + MAP_VEC]
    cmp     [rax + ME_HASH], r8d
    jne     .next
    cmp     [rax + ME_LEN], edx
    jne     .next
    push    rsi
    push    rdi
    push    rcx
    mov     rdi, [rax + ME_KEY]
    mov     ecx, edx
    cmp     ecx, ecx
    repe    cmpsb
    pop     rcx
    pop     rdi
    pop     rsi
    je      .out
.next:
    inc     r9
    jmp     .slot
.out:
    ret

map_find:
    call    map_seek
    test    rax, rax
    ret

map_add:
    call    map_seek
    test    rax, rax
    jnz     .there
    push    rsi
    mov     esi, ME_SIZE
    call    vec_room
    pop     rsi
    mov     [rax + ME_KEY], rsi
    mov     [rax + ME_LEN], edx
    mov     [rax + ME_HASH], r8d
    mov     [rax + ME_VALUE], rcx
    mov     r9, [rdi + MAP_COUNT]
    inc     r9
    mov     [rdi + MAP_COUNT], r9
    mov     [r10], r9d
    lea     r9, [r9 + r9*2]
    shr     r9, 1
    cmp     r9, [rdi + MAP_MASK]
    ja      .grow                       ;two thirds are in use
    clc
    ret
.there:
    stc
    ret
.grow:
    push    rax
    push    rcx
    push    rdx
    push    rdi
    mov     rdx, rdi
    mov     rdi, [rdx + MAP_MASK]
    lea     rdi, [rdi*4 + 4]            ;four times as many
    lea     rcx, [rdi - 1]
    mov     [rdx + MAP_MASK], rcx
    shl     rdi, 2
    call    alloc
    mov     [rdx + MAP_SLOTS], rax
    xor     ecx, ecx
    mov     r8, [rdx + MAP_VEC]
.entry:
    cmp     rcx, [rdx + MAP_COUNT]
    jae     .grown
    mov     r9d, [r8 + ME_HASH]
.probe:
    and     r9, [rdx + MAP_MASK]
    cmp     dword [rax + r9*4], 0
    je      .free
    inc     r9
    jmp     .probe
.free:
    inc     rcx
    mov     [rax + r9*4], ecx
    add     r8, ME_SIZE
    jmp     .entry
.grown:
    pop     rdi
    pop     rdx
    pop     rcx
    pop     rax
    clc
    ret

; words_map: rsi = a table of words, r8 = number of the first -> rax = a map
words_map:
    push    rbx
    push    r12
    push    r13
    mov     rbx, rsi
    mov     r13, r8
    mov     edi, MAP_SIZE
    call    alloc
    mov     r12, rax
    mov     rdi, rax
    call    map_init
    mov     rdi, r12
    call    words_add
    mov     rax, r12
    pop     r13
    pop     r12
    pop     rbx
    ret

; words_add: put the words at rbx into the map rdi, with numbers from r13
words_add:
    movzx   edx, byte [rbx]
    test    edx, edx
    jz      .out
    sub     edx, 1                      ;the NUL counts there
    lea     rsi, [rbx + 1]
    lea     rbx, [rsi + rdx + 1]
    mov     rcx, r13
    inc     r13
    push    rdi
    call    map_add
    pop     rdi
    jmp     words_add
.out:
    ret

; ---- messages ---------------------------------------------------------------

source_warning:
    cmp     byte [be_quiet], 0
    jne     source_error.quiet
    push    rsi
    call    say_place
    mov     rsi, lx_warning
    call    err_str
    pop     rsi
    call    err_str
    mov     rsi, lx_newline
    call    err_str
    inc     qword [warnings]
    ret

source_error:
    push    rsi
    call    say_place
    pop     rsi
    call    err_str
    mov     rsi, lx_newline
    call    err_str
    inc     qword [errors]
.quiet:
    ret

source_error_token:
    push    rsi
    call    say_place
    pop     rsi
    call    err_str
    mov     rsi, lx_quote
    call    err_str
    mov     rsi, [tk_str]
    call    err_str
    mov     rsi, lx_endquote
    call    err_str
    inc     qword [errors]
    ret

; say_place: "localedef: file:line: "
say_place:
    mov     rsi, util_prog
    call    err_str
    mov     rsi, util_colon
    call    err_str
    mov     rsi, [lx_name]
    test    rsi, rsi
    jz      .out
    call    err_str
    mov     rsi, .colon
    call    err_str
    mov     rax, [lx_line]
    call    fmt_uint
    call    err_bytes
    mov     rsi, util_colon
    call    err_str
.out:
    ret
section .rodata
.colon:
    db ":", 0
section .text

err_bytes:
    mov     edi, STDERR_FILENO
    mov     eax, SYS_WRITE
    syscall
    ret

; ---- files ------------------------------------------------------------------

; read_source: rdi = path -> rax, rdx = what is in it, unpacked. CF and -errno in
; rax when it cannot be read.
read_source:
    push    rbx
    push    r12
    mov     r12, rdi
    mov     eax, SYS_OPEN
    xor     esi, esi
    xor     edx, edx
    syscall
    test    rax, rax
    js      .bad
    mov     rbx, rax
    mov     qword [slurp_ptr], 0        ;what was read before stays
    mov     qword [slurp_cap], 0
    mov     rdi, rax
    call    slurp
    push    rax
    push    rdx
    mov     eax, SYS_CLOSE
    mov     edi, ebx
    syscall
    pop     rdx
    pop     rsi
    mov     rax, [slurp_err]
    test    rax, rax
    js      .bad
    mov     rax, rsi
    cmp     rdx, 2
    jb      .done
    cmp     word [rsi], 0x8B1F
    jne     .done
    call    gunzip
    jnc     .done
    mov     rax, -5                     ;EIO
.bad:
    stc
    jmp     .out
.done:
    clc
.out:
    pop     r12
    pop     rbx
    ret

; lx_open: read from rax, rdx, a file with the name rsi and the words rdi
lx_open:
    mov     [lx_pos], rax
    mov     [lx_start], rax
    add     rdx, rax
    mov     [lx_end], rdx
    mov     [lx_name], rsi
    mov     [lx_words], rdi
    mov     qword [lx_line], 1
    mov     dword [lx_esc], '\'
    mov     dword [lx_com], '#'
    mov     qword [lx_raw], 0
    ret

lx_push:
    pop     rax
    sub     rsp, LX_SIZE
    mov     rsi, lx_state
    mov     rdi, rsp
    mov     ecx, LX_SIZE
    rep     movsb
    push    rax
    mov     rdi, lx_vectors
    xor     eax, eax
    mov     ecx, 9
    rep     stosq
    ret

lx_pop:                                 ;rax stays
    pop     rdx
    mov     rsi, rsp
    mov     rdi, lx_state
    mov     ecx, LX_SIZE
    rep     movsb
    add     rsp, LX_SIZE
    jmp     rdx

; ---- characters -------------------------------------------------------------

; lx_getc: eax = the next byte, or -1. Only rsi is clobbered.
lx_getc:
    mov     rsi, [lx_line]
    mov     [lx_pline], rsi
    mov     rsi, [lx_pos]
    mov     [lx_prev], rsi
.byte:
    cmp     rsi, [lx_end]
    jae     .eof
    movzx   eax, byte [rsi]
    inc     rsi
    cmp     eax, [lx_esc]
    je      .escape
    cmp     al, 10
    jne     .out
    inc     qword [lx_line]
.out:
    mov     [lx_pos], rsi
    ret
.escape:
    cmp     rsi, [lx_end]
    jae     .out
    cmp     byte [rsi], 10
    jne     .out
    inc     rsi                         ;the line goes on
    inc     qword [lx_line]
    jmp     .byte
.eof:
    mov     [lx_pos], rsi
    mov     eax, -1
    ret

lx_unget:
    push    qword [lx_prev]
    pop     qword [lx_pos]
    push    qword [lx_pline]
    pop     qword [lx_line]
    ret

; is_space: ZF when eax is white space
is_space:
    cmp     eax, ' '
    je      .out
    cmp     eax, 9
    jb      .out
    cmp     eax, 13
    ja      .out
    cmp     eax, eax
.out:
    ret

; hex_digit: eax = the value of the digit al, CF when it is none
hex_digit:
    sub     eax, '0'
    cmp     eax, 10
    jb      .good
    or      eax, 0x20
    sub     eax, 'a' - '0'
    cmp     eax, 6
    jae     .bad
    add     eax, 10
.good:
    clc
    ret
.bad:
    stc
    ret

; lx_after_end: ZF when the last line has been read up to its end
lx_after_end:
    mov     rsi, [lx_pos]
    cmp     rsi, [lx_start]
    je      .no
    cmp     byte [rsi - 1], 10
    jne     .out
    lea     rax, [rsi - 2]
    cmp     rax, [lx_start]
    jb      .yes
    movzx   eax, byte [rax]
    cmp     eax, [lx_esc]
    je      .no
.yes:
    cmp     eax, eax
    ret
.no:
    or      eax, 1
.out:
    ret

lx_skip_all:
    call    lx_after_end
    je      lx_skip.out
.blank:
    call    lx_getc
    cmp     eax, 10
    je      lx_skip.out
    call    is_space
    je      .blank
    cmp     eax, -1
    je      lx_skip.out
    cmp     eax, [lx_com]
    je      lx_skip
    lexerr  "there is something after the end of the line"
lx_skip:
    call    lx_after_end
    je      .out
.line:
    call    lx_end_line
    je      .line
.out:
    ret

; lx_end_line: go to the next line -> ZF when it belongs to this one
lx_end_line:
    mov     rdi, [lx_pos]
    mov     rcx, [lx_end]
    sub     rcx, rdi
    jbe     .last
    mov     al, 10
    repne   scasb
    mov     [lx_pos], rdi
    jne     .last
    inc     qword [lx_line]
    lea     rsi, [rdi - 2]
    cmp     rsi, [lx_start]
    jb      .last
    movzx   eax, byte [rsi]
    cmp     eax, [lx_esc]
    ret
.last:
    or      eax, 1
    ret

; add_byte: al to the vector rdi. Only rsi is clobbered.
add_byte:
    push    rdx
    mov     edx, eax
    mov     esi, 1
    call    vec_room
    mov     [rax], dl
    mov     eax, edx
    pop     rdx
    ret

; ---- tokens -----------------------------------------------------------------

lx_token:
.blank:
    call    lx_getc
    cmp     eax, 10
    je      .eol
    cmp     eax, -1
    je      .eof
    call    is_space
    je      .blank
    cmp     eax, [lx_com]
    jne     .token
    call    lx_end_line
    je      .blank
.eol:
    mov     eax, tk_eol
    ret
.eof:
    xor     eax, eax
    ret
.token:
    cmp     eax, [lx_esc]
    je      lx_code
    cmp     al, '<'
    je      lx_symbol
    cmp     al, '"'
    je      lx_string
    cmp     al, '.'
    je      .dots
    cmp     al, ';'
    je      .semi
    cmp     al, ','
    je      .comma
    cmp     al, '('
    je      .open
    cmp     al, ')'
    je      .close
    cmp     al, '-'
    je      .minus
    cmp     al, 0x80
    jae     .utf
    cmp     al, '0'
    jb      lx_ident
    cmp     al, '9'
    ja      lx_ident
    xor     edx, edx
.digit:
    lea     rdx, [rdx + rdx*4]
    sub     eax, '0'
    lea     rdx, [rax + rdx*2]
    call    lx_getc
    cmp     eax, '0'
    jl      .number
    cmp     eax, '9'
    jbe     .digit
.number:
    push    rax
    call    lx_unget
    pop     rax
    mov     [tk_num], rdx
    or      eax, 0x20
    sub     eax, 'a'
    cmp     eax, 26
    jae     .is_number
    lexerr  "a number ends with letters"
.is_number:
    mov     eax, tk_number
    ret
.semi:
    mov     eax, tk_semi
    ret
.comma:
    mov     eax, tk_comma
    ret
.open:
    mov     eax, tk_open
    ret
.close:
    mov     eax, tk_close
    ret
.minus:
    call    lx_getc
    cmp     eax, '1'
    je      .minus1
    call    lx_unget
    mov     eax, '-'
    jmp     lx_ident
.minus1:
    mov     eax, tk_minus1
    ret
.utf:
    call    lx_utf8
    jc      .bad
    mov     [tk_num], rax
    mov     eax, tk_ucs
    ret
.bad:
    mov     eax, tk_error
    ret
.dots:
    mov     r8, .dots_table
.kind:
    movzx   ecx, byte [r8]
    jrcxz   .no_dots
    mov     rsi, [lx_end]
    sub     rsi, [lx_pos]
    cmp     rsi, rcx
    jb      .next_kind
    mov     rdi, [lx_pos]
    lea     rsi, [r8 + 2]
    repe    cmpsb
    je      .is_dots
.next_kind:
    add     r8, 12
    jmp     .kind
.is_dots:
    mov     [lx_pos], rdi
    movzx   eax, byte [r8 + 1]
    ret
.no_dots:
    mov     eax, '.'
    jmp     lx_ident

section .rodata
.dots_table:
    db 10, tk_dots4_2, "...(2)...."
    db 3, tk_dots4, "...", 0, 0, 0, 0, 0, 0, 0
    db 2, tk_dots3, "..", 0, 0, 0, 0, 0, 0, 0, 0
    db 6, tk_dots2_2, ".(2)..", 0, 0, 0, 0
    db 1, tk_dots2, ".", 0, 0, 0, 0, 0, 0, 0, 0, 0
    db 0
section .text

; lx_utf8: eax = the first byte of a character -> rax = its number, CF when it is
; not well formed
lx_utf8:
    push    rbx
    push    rcx
    push    rdx
    mov     edx, eax
    cmp     eax, 0xC2
    jb      .bad
    mov     ecx, 1                      ;bytes that follow
    mov     ebx, 0x80                   ;less than this must not be written so
    and     edx, 0x1F
    cmp     eax, 0xE0
    jb      .more
    inc     ecx
    mov     ebx, 0x800
    and     edx, 0x0F
    cmp     eax, 0xF0
    jb      .more
    inc     ecx
    mov     ebx, 0x10000
    and     edx, 0x07
    cmp     eax, 0xF5
    jae     .bad
.more:
    call    lx_getc
    cmp     eax, -1
    je      .bad
    xor     eax, 0x80
    cmp     eax, 0x40
    jae     .bad
    shl     edx, 6
    or      edx, eax
    dec     ecx
    jnz     .more
    cmp     edx, ebx
    jb      .bad
    mov     eax, edx
    clc
.out:
    pop     rdx
    pop     rcx
    pop     rbx
    ret
.bad:
    lexerr  "this is not valid UTF-8"
    stc
    jmp     .out

; lx_code: bytes such as /x20/d032/040
lx_code:
    push    rbx
    push    rbp
    push    r12
    xor     r12d, r12d
.byte:
    mov     ebx, 8
    call    lx_getc
    cmp     eax, 'd'
    je      .decimal
    cmp     eax, 'x'
    jne     .first
    mov     ebx, 16
    jmp     .marked
.decimal:
    mov     ebx, 10
.marked:
    call    lx_getc
.first:
    call    .digit
    jc      .bad
    mov     ebp, eax
    call    lx_getc
    call    .digit
    jc      .bad
    imul    ebp, ebx
    add     ebp, eax
    call    lx_getc
    cmp     ebx, 16
    je      .have
    mov     edx, eax
    sub     eax, '0'
    cmp     eax, 10
    mov     ecx, eax
    mov     eax, edx
    jae     .have
    imul    ebp, ebx
    add     ebp, ecx
    call    lx_getc
.have:
    mov     [tk_raw + r12], bpl
    inc     r12d
    cmp     r12d, 16
    jae     .done
    cmp     eax, [lx_esc]
    je      .byte
.done:
    push    rax
    call    lx_unget
    pop     rax
    call    is_space
    je      .good
    cmp     eax, -1
    je      .good
    lexerr  "the bytes of a character end with something else"
.good:
    mov     [tk_len], r12
    mov     eax, tk_bytes
    jmp     .out
.bad:
    cmp     eax, -1
    je      .error
    call    lx_getc
    call    is_space
    jne     .bad
    call    lx_unget
.error:
    mov     eax, tk_error
.out:
    pop     r12
    pop     rbp
    pop     rbx
    ret
.digit:                                 ;eax -> its value, CF when it is not one of base ebx
    call    hex_digit
    jc      .no
    cmp     eax, ebx
    cmc
.no:
    ret

; lx_word_of: rdx = the length of a name in lx_buf -> eax = its number among the
; words, or 0
lx_word_of:
    mov     rdi, [lx_words]
    test    rdi, rdi
    jz      .none
    mov     rsi, [lx_buf]
    call    map_find
    jz      .none
    mov     eax, [rax + ME_VALUE]
    ret
.none:
    xor     eax, eax
    ret

; lx_symbol: <name>
lx_symbol:
    mov     rdi, lx_buf
    mov     qword [rdi + 8], 0
.byte:
    call    lx_getc
    cmp     eax, '>'
    je      .end
    cmp     eax, 10
    je      .open
    cmp     eax, -1
    je      .open
    cmp     eax, [lx_esc]
    jne     .add
    call    lx_getc
    cmp     eax, -1
    je      .open
.add:
    call    add_byte
    jmp     .byte
.open:
    call    lx_unget
    call    lx_kept
    lexerr  "this name has no end:", token
    mov     eax, tk_symbol
    ret
.end:
    mov     rdx, [lx_buf + 8]
    mov     rsi, [lx_buf]
    call    ucs_name
    jc      .name
    mov     [tk_num], rax
    mov     eax, tk_ucs
    ret
.name:
    cmp     byte [lx_charmap], 0        ;only there are words written like this
    je      .kept
    call    lx_word_of
    cmp     eax, kw_code_set_name
    jae     .out
    cmp     eax, kw_escape_char
    je      .out
    cmp     eax, kw_comment_char
    je      .out
    cmp     eax, kw_include
    je      .out
.kept:
    call    lx_kept
    mov     eax, tk_symbol
.out:
    ret

; lx_kept: a copy of what lx_buf holds becomes the text of the token
lx_kept:
    mov     rsi, [lx_buf]
    mov     rdx, [lx_buf + 8]
    call    keep_text
    mov     [tk_str], rax
    mov     [tk_len], rdx
    ret

; ucs_name: the name rsi, rdx is U and 4 or 8 digits -> rax = the number, else CF
ucs_name:
    cmp     rdx, 5
    je      .length
    cmp     rdx, 9
    jne     .no
.length:
    cmp     byte [rsi], 'U'
    jne     .no
hex_name:                               ;the same with another letter
    push    rcx
    push    rdx
    mov     rdx, rsi
    add     rdx, [rsp]
    push    rsi
    xor     ecx, ecx
    inc     rsi
.digit:
    movzx   eax, byte [rsi]
    call    hex_digit
    jc      .bad
    shl     rcx, 4
    or      rcx, rax
    inc     rsi
    cmp     rsi, rdx
    jb      .digit
    mov     rax, rcx
    clc
.bad:
    pop     rsi
    pop     rdx
    pop     rcx
    ret
ucs_name.no:
    stc
    ret

; lx_ident: a word that begins with eax
lx_ident:
    mov     rdi, lx_buf
    mov     qword [rdi + 8], 0
.add:
    call    add_byte
    call    lx_getc
    cmp     eax, -1
    je      .end
    call    is_space
    je      .end
    cmp     eax, '"'
    je      .end
    cmp     eax, ';'
    je      .end
    cmp     eax, '<'
    je      .end
    cmp     eax, ','
    je      .end
    cmp     eax, [lx_esc]
    jne     .add
    call    lx_getc
    cmp     eax, 10
    je      .bad
    cmp     eax, -1
    jne     .add
.bad:
    lexerr  "a word ends with the escape character"
.end:
    call    lx_unget
    mov     rdx, [lx_buf + 8]
    call    lx_word_of
    test    eax, eax
    jz      .name
    cmp     byte [lx_charmap], 0
    je      .word
    cmp     eax, kw_END
    je      .word
    cmp     eax, kw_CHARMAP
    jb      .name
    cmp     eax, kw_WIDTH_DEFAULT
    ja      .name
.word:
    push    rax                         ;the text can be of use, too
    call    lx_kept
    pop     rax
    ret
.name:
    call    lx_kept
    mov     eax, tk_ident
    ret

; lx_string: a string, as bytes of the character set and as numbers
lx_string:
    mov     qword [lx_buf + 8], 0
    mov     qword [lx_wbuf + 8], 0
    mov     qword [lx_bad], 0
    cmp     qword [lx_raw], 0
    jne     .raw
.byte:
    call    lx_getc
    cmp     eax, '"'
    je      .end
    cmp     eax, 10
    je      .open
    cmp     eax, -1
    je      .open
    cmp     eax, '<'
    je      .name
    cmp     eax, [lx_esc]
    jne     .plain
    call    lx_getc
    cmp     eax, 10
    je      .open
    cmp     eax, -1
    je      .open
    cmp     eax, 0x80
    jae     .bad_escape
.ascii:
    mov     rdi, lx_buf
    call    add_byte
.wide:
    mov     edx, eax
    mov     rdi, lx_wbuf
    mov     esi, 4
    call    vec_room
    mov     [rax], edx
    jmp     .byte
.plain:
    cmp     eax, 0x80
    jb      .ascii
    call    lx_utf8
    jc      .illegal
.ucs:
    push    rax
    call    add_ucs
    pop     rax
    jnc     .wide
    mov     qword [lx_bad], 1
    jmp     .wide
.bad_escape:
    lexerr  "the escape character stands before a byte that is not ASCII"
.illegal:
    mov     qword [lx_bad], 1
    jmp     .byte
.name:
    mov     rdi, lx_sym
    mov     qword [rdi + 8], 0
.name_byte:
    call    lx_getc
    cmp     eax, '>'
    je      .name_end
    cmp     eax, 10
    je      .open
    cmp     eax, -1
    je      .open
    cmp     eax, [lx_esc]
    jne     .name_add
    call    lx_getc
    cmp     eax, 10
    je      .open
    cmp     eax, -1
    je      .open
.name_add:
    call    add_byte
    jmp     .name_byte
.name_end:
    mov     rsi, [lx_sym]
    mov     rdx, [lx_sym + 8]
    test    rdx, rdx
    jz      .illegal
    call    ucs_name
    jnc     .ucs
    call    char_by_name
    jz      .unknown
    push    rax
    mov     rsi, rax
    mov     rdi, lx_buf
    call    add_char
    pop     rax
    mov     eax, [rax + CH_UCS]
    cmp     eax, NO_UCS
    jne     .wide
.unknown:
    xor     eax, eax
    mov     rdi, lx_sym
    call    add_byte
    mov     rax, [lx_sym]
    mov     [tk_str], rax
    lexerr  "the character map does not have", token
    jmp     .illegal
.open:
    lexerr  "this string has no end"
    call    lx_unget
    mov     qword [lx_bad], 1
.end:
    cmp     qword [lx_bad], 0
    jne     .no_string
    call    lx_kept
    mov     rdi, lx_wbuf
    mov     esi, 4
    call    vec_room
    mov     dword [rax], 0
    mov     rdx, [lx_wbuf + 8]
    mov     rsi, [lx_wbuf]
    call    keep_text
    mov     [tk_wide], rax
    shr     rdx, 2
    mov     [tk_wlen], rdx
    mov     eax, tk_string
    ret
.no_string:
    xor     eax, eax
    mov     [tk_str], rax
    mov     [tk_len], rax
    mov     [tk_wide], rax
    mov     [tk_wlen], rax
    mov     eax, tk_string
    ret
.raw:
    call    lx_getc
    cmp     eax, '"'
    je      .raw_end
    cmp     eax, 10
    je      .raw_open
    cmp     eax, -1
    je      .raw_open
    mov     rdi, lx_buf
    call    add_byte
    jmp     .raw
.raw_open:
    lexerr  "this string has no end"
    call    lx_unget
.raw_end:
    call    lx_kept
    mov     qword [tk_wide], 0
    mov     eax, tk_string
    ret

; add_char: the bytes of the character rsi to the vector rdi
add_char:
    mov     rdx, rsi
    mov     esi, [rdx + CH_COUNT]
    call    vec_room
    mov     ecx, esi
    lea     rsi, [rdx + CH_BYTES]
    push    rdi
    mov     rdi, rax
    rep     movsb
    pop     rdi
    ret

; add_ucs: the character eax to lx_buf, or what replaces it. CF when there is
; nothing.
add_ucs:
    push    rax
    call    char_by_ucs
    pop     rdx
    jz      .replace
    mov     rsi, rax
    mov     rdi, lx_buf
    call    add_char
    clc
    ret
.replace:
    push    rbx
    mov     eax, edx
    call    replacement                 ;-> rax = numbers that end with 0, or 0
    test    rax, rax
    jz      .none
    mov     rbx, rax
.next:
    mov     eax, [rbx]
    add     rbx, 4
    test    eax, eax
    jz      .done
    call    char_by_ucs
    jz      .next
    mov     rsi, rax
    mov     rdi, lx_buf
    call    add_char
    jmp     .next
.none:
    stc
    jmp     .out
.done:
    clc
.out:
    pop     rbx
    ret

; ---- the character map ------------------------------------------------------

char_by_name:
    mov     rdi, cm_names
    call    map_find
    jz      .out
    mov     rax, [rax + ME_VALUE]
    test    rax, rax
.out:
    ret

char_by_ucs:
    mov     eax, eax
    cmp     eax, UCS_LIMIT
    jae     .none
    shl     rax, 3
    add     rax, [cm_ucs]
    mov     rax, [rax]
    test    rax, rax
    ret
.none:
    xor     eax, eax
    ret

section .bss
    lx_charmap  resb 1                  ;1 while reading a character map
    alignb 8
section .text

charmap_read:
    push    rbx
    push    r12
    push    r13
    mov     r12, rdi
    mov     rdi, UCS_LIMIT * 8
    call    xalloc
    mov     [cm_ucs], rax
    mov     rdi, cm_names
    call    map_init
    mov     rdi, cm_codes
    call    map_init
    mov     qword [cm_width], 1
    test    r12, r12
    jnz     .named
    mov     r12, cm_default
.named:
    mov     rdi, r12
    call    charmap_find
    jc      .missing
    mov     rsi, r12
    call    charmap_parse
    cmp     qword [cm_set], 0
    jne     .check
    mov     rsi, r12                    ;its name is that of the file
    mov     [cm_set], rsi
.base:
    lodsb
    cmp     al, '/'
    jne     .not_slash
    mov     [cm_set], rsi
.not_slash:
    test    al, al
    jnz     .base
.check:
    mov     r13, cm_ascii
    lea     rbx, [r13 + cm_ascii_len]
.ascii:
    mov     rdi, cm_codes
    mov     rsi, r13
    mov     edx, 1
    call    map_find
    jz      .not_ascii
    mov     rax, [rax + ME_VALUE]
    movzx   ecx, byte [r13]
    cmp     [rax + CH_UCS], ecx
    jne     .not_ascii
    inc     r13
    cmp     r13, rbx
    jb      .ascii
    jmp     .out
.not_ascii:
    mov     byte [cm_nonascii], 1
    mov     qword [lx_name], 0
    cmp     byte [no_ascii_warn], 0
    jne     .out
    lexwarn "the character map is not a superset of ASCII"
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret
.missing:
    mov     rdi, r12
    call    warn_errno
    finish  4

section .bss
    no_ascii_warn resb 1
    dir_buf     resb 32768
section .text

; try_charmap: read the file path_buf, or that with .gz -> as read_source
try_charmap:
    mov     rdi, path_buf
    call    read_source
    jnc     .out
    mov     rdi, path_buf
    call    text_end
    mov     dword [rdi], '.gz'
    mov     rdi, path_buf
    jmp     read_source
.out:
    ret

; text_end: rdi = text -> rdi = the NUL after it
text_end:
    cmp     byte [rdi], 0
    je      .out
    inc     rdi
    jmp     text_end
.out:
    ret

; put_path: the text rsi after rdi, which moves on. CF when path_buf is full.
put_path:
    lodsb
    cmp     rdi, path_buf + 4200
    jae     .full
    mov     [rdi], al
    inc     rdi
    test    al, al
    jnz     put_path
    dec     rdi
    clc
    ret
.full:
    mov     byte [rdi], 0
    stc
    ret

; has_slash: ZF when there is none in rdi
has_slash:
    mov     rax, rdi
.byte:
    cmp     byte [rax], 0
    je      .out
    cmp     byte [rax], '/'
    je      .yes
    inc     rax
    jmp     .byte
.yes:
    or      eax, 1
.out:
    ret

; in_i18npath: rdi = a file name, rsi = the directory it can be in below those of
; I18NPATH, rdx = a routine that reads path_buf -> rax, rdx = the contents, or CF
in_i18npath:
    push    rbx
    push    rbp
    push    r12
    push    r13
    push    r14
    mov     r12, rdi
    mov     r13, rsi
    mov     rbp, rdx
    mov     rdi, lx_i18npath
    mov     rsi, [opt_envp]
    call    __find_env
    mov     rbx, rax
    test    rax, rax
    jz      .none
.dir:
    mov     r14d, 2                     ;with the directory below it, then without
.way:
    mov     rsi, rbx
    mov     rdi, path_buf
.byte:
    lodsb
    test    al, al
    jz      .copied
    cmp     al, ':'
    je      .copied
    cmp     rdi, path_buf + 4000
    jae     .copied
    stosb
    jmp     .byte
.copied:
    lea     rax, [rsi - 1]
    push    rax
    mov     rsi, r13
    cmp     r14d, 2
    je      .below
    mov     rsi, .slash
.below:
    call    put_path
    mov     rsi, r12
    call    put_path
    call    rbp
    pop     rcx
    jnc     .out
    dec     r14d
    jnz     .way
    lea     rbx, [rcx + 1]
    cmp     byte [rcx], 0
    jne     .dir
.none:
    mov     rax, -2                     ;ENOENT
    stc
.out:
    pop     r14
    pop     r13
    pop     r12
    pop     rbp
    pop     rbx
    ret
section .rodata
.slash:
    db "/", 0
section .text

; charmap_find: rdi = name of a character map -> rax, rdx = its contents, else CF
charmap_find:
    push    rbx
    push    r12
    push    r13
    push    r14
    mov     r12, rdi
    mov     rsi, rdi                    ;a file as it is
    mov     rdi, path_buf
    call    put_path
    mov     rdi, path_buf
    call    read_source
    jnc     .out
    mov     rdi, r12
    call    has_slash
    jnz     .none
    mov     rdi, r12
    mov     rsi, cm_sub
    mov     rdx, try_charmap
    call    in_i18npath
    jnc     .out
    mov     rdi, path_buf
    mov     rsi, cm_dir
    call    put_path
    mov     rsi, r12
    call    put_path
    call    try_charmap
    jnc     .out

    mov     eax, SYS_OPEN               ;one of them can have this alias
    mov     rdi, cm_dir
    mov     esi, 0o200000               ;O_DIRECTORY
    xor     edx, edx
    syscall
    test    rax, rax
    js      .none
    mov     ebx, eax
.read:
    mov     eax, SYS_GETDENTS64
    mov     edi, ebx
    mov     rsi, dir_buf
    mov     edx, 32768
    syscall
    test    rax, rax
    jle     .close
    mov     r13, dir_buf
    lea     r14, [r13 + rax]
.entry:
    cmp     r13, r14
    jae     .read
    cmp     byte [r13 + 19], '.'
    je      .next
    mov     rdi, path_buf
    mov     rsi, cm_dir
    call    put_path
    lea     rsi, [r13 + 19]
    call    put_path
    mov     rdi, path_buf
    call    read_source
    jc      .next
    push    rax
    push    rdx
    mov     rdi, r12
    call    has_alias
    pop     rdx
    pop     rax
    jne     .next
    push    rax
    push    rdx
    mov     eax, SYS_CLOSE
    mov     edi, ebx
    syscall
    pop     rdx
    pop     rax
    clc
    jmp     .out
.next:
    movzx   eax, word [r13 + 16]
    add     r13, rax
    jmp     .entry
.close:
    mov     eax, SYS_CLOSE
    mov     edi, ebx
    syscall
.none:
    mov     rax, -2
    stc
.out:
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; has_alias: ZF when the character map rax, rdx has the name rdi, in any case
has_alias:
    mov     r8, rax
    lea     r9, [rax + rdx]
.line:
    cmp     r8, r9
    jae     .no
    mov     rsi, .set
    call    .prefix
    je      .name
    mov     rsi, .alias
    call    .prefix
    je      .name
    mov     rsi, .body
    call    .prefix
    je      .no
.skip:
    cmp     r8, r9
    jae     .no
    inc     r8
    cmp     byte [r8 - 1], 10
    jne     .skip
    jmp     .line
.name:
    mov     rdx, rdi
.char:
    movzx   eax, byte [r8]
    movzx   ecx, byte [rdx]
    call    .lower
    xchg    eax, ecx
    call    .lower
    test    eax, eax
    jz      .ends
    cmp     eax, ecx
    jne     .skip
    inc     r8
    inc     rdx
    jmp     .char
.ends:
    cmp     ecx, ' '
    ja      .skip
    cmp     eax, eax
    ret
.no:
    or      eax, 1
    ret
.lower:
    lea     r10d, [rax - 'A']
    cmp     r10d, 26
    jae     .kept
    add     eax, 32
.kept:
    ret
.prefix:                                ;ZF when r8 has the text rsi, and is behind it then
    mov     rcx, r8
.compare:
    lodsb
    test    al, al
    jz      .has
    cmp     rcx, r9
    jae     .no
    cmp     al, [rcx]
    jne     .no
    inc     rcx
    jmp     .compare
.has:
    mov     r8, rcx
    cmp     eax, eax
    ret
section .rodata
.set:
    db "<code_set_name> ", 0
.alias:
    db "% alias ", 0
.body:
    db "CHARMAP", 0
section .text

; charmap_parse: read rax, rdx, a file with the name rsi
charmap_parse:
    push    rbx
    push    r12
    push    rax
    push    rdx
    push    rsi
    mov     rsi, locale_words
    mov     r8d, tk_words
    call    words_map
    mov     r12, rax
    push    r13
    mov     rbx, charmap_words
    mov     r13d, kw_CHARMAP
    mov     rdi, rax
    call    words_add
    pop     r13
    mov     rdi, r12
    pop     rsi
    pop     rdx
    pop     rax
    call    lx_open
    mov     byte [lx_charmap], 1
    mov     qword [lx_raw], 1
.prolog:
    call    lx_token
    cmp     eax, tk_eol
    je      .prolog
    cmp     eax, tk_eof
    je      .early
    cmp     eax, kw_CHARMAP
    je      .body
    mov     ebx, eax
    cmp     eax, kw_g0esc
    jae     .maybe_ignored
    cmp     eax, kw_code_set_name
    je      .word
    cmp     eax, kw_mb_cur_max
    je      .count
    cmp     eax, kw_mb_cur_min
    je      .count
    cmp     eax, kw_escape_char
    je      .sign
    cmp     eax, kw_comment_char
    je      .sign
    cmp     eax, kw_repertoiremap
    je      .ignored
.what:
    lexerr  "this is not known here"
.ignored:
    call    lx_skip
    jmp     .prolog
.maybe_ignored:
    cmp     eax, kw_escseq
    jbe     .ignored
    jmp     .what
.word:
    call    lx_token
    cmp     eax, tk_ident
    je      .set
    cmp     eax, tk_string
    jne     .what
.set:
    push    qword [tk_str]
    pop     qword [cm_set]
    call    lx_skip_all
    jmp     .prolog
.count:
    call    lx_token
    cmp     eax, tk_number
    jne     .what
    mov     rax, [tk_num]
    dec     rax
    cmp     rax, 16
    jae     .what
    inc     rax
    cmp     ebx, kw_mb_cur_max
    jne     .minimum
    mov     [cm_max], rax
    call    lx_skip_all
    jmp     .prolog
.minimum:
    mov     [cm_min], rax
    call    lx_skip_all
    jmp     .prolog
.sign:
    call    lx_token
    call    one_sign
    jc      .what
    jmp     .prolog
.early:
    lexerr  "the file ends too early"
    jmp     .out

.body:
    cmp     qword [cm_max], 0
    jne     .has_max
    mov     qword [cm_max], 1
.has_max:
    cmp     qword [cm_min], 0
    jne     .has_min
    push    qword [cm_max]
    pop     qword [cm_min]
.has_min:
    call    lx_skip_all
.character:
    call    lx_token
    cmp     eax, tk_eol
    je      .character
    cmp     eax, tk_eof
    je      .early
    cmp     eax, kw_END
    je      .body_end
    mov     rdi, cm_from
    call    char_name
    jc      .bad_line
    mov     qword [cm_to], 0
    mov     qword [cm_step], 1
    call    lx_token
    cmp     eax, tk_dots2
    jb      .code
    cmp     eax, tk_dots4_2
    ja      .code
    xor     ecx, ecx
    cmp     eax, tk_dots2
    setne   cl
    mov     [cm_dec], rcx
    cmp     eax, tk_dots2_2
    jb      .range
    mov     qword [cm_step], 2
.range:
    call    lx_token
    mov     rdi, cm_to
    call    char_name
    jc      .bad_line
    call    lx_token
.code:
    cmp     eax, tk_bytes
    jne     .bad_line
    mov     rax, [tk_len]
    cmp     rax, [cm_min]
    jb      .bad_line
    cmp     rax, [cm_max]
    ja      .bad_line
    call    charmap_add
    call    lx_skip
    jmp     .character
.bad_line:
    lexerr  "this is not a name and the bytes of a character"
    call    lx_skip
    jmp     .character
.body_end:
    call    lx_token
    cmp     eax, kw_CHARMAP
    je      .after
    lexerr  "END CHARMAP is missing"
.after:
    call    lx_skip
.section:
    call    lx_token
    cmp     eax, tk_eol
    je      .section
    cmp     eax, tk_eof
    je      .out
    cmp     eax, kw_WIDTH
    je      .widths
    cmp     eax, kw_WIDTH_VARIABLE
    je      .variable
    cmp     eax, kw_WIDTH_DEFAULT
    je      .default
    lexerr  "only WIDTH can follow CHARMAP"
    jmp     .after
.default:
    call    lx_token
    cmp     eax, tk_number
    jne     .bad_width
    push    qword [tk_num]
    pop     qword [cm_width]
    jmp     .after
.variable:
    call    lx_skip
    call    lx_token
    cmp     eax, tk_eof
    je      .early
    cmp     eax, kw_END
    jne     .variable
    jmp     .after

.widths:
    call    lx_skip_all
.width:
    call    lx_token
    cmp     eax, tk_eol
    je      .width
    cmp     eax, tk_eof
    je      .early
    cmp     eax, kw_END
    je      .after
    call    char_token
    jz      .bad_width
    mov     rbx, rax
    mov     r12, rax
    call    lx_token
    cmp     eax, tk_dots3
    jne     .value
    call    lx_token
    call    char_token
    jz      .bad_width
    mov     r12, rax
    mov     eax, [rbx + CH_COUNT]
    cmp     eax, [r12 + CH_COUNT]
    jne     .bad_width
    call    lx_token
.value:
    cmp     eax, tk_number
    jne     .bad_width
    mov     rdi, cm_widths
    mov     esi, 24
    call    vec_room
    mov     [rax], rbx
    mov     [rax + 8], r12
    mov     rdx, [tk_num]
    mov     [rax + 16], rdx
    call    lx_skip_all
    jmp     .width
.bad_width:
    lexerr  "this is not a character or a range, and a width"
    call    lx_skip
    jmp     .width
.out:
    mov     byte [lx_charmap], 0
    pop     r12
    pop     rbx
    ret

; one_sign: ebx = the word before, eax = the token after it: a new escape or
; comment character, from the next line on. CF when it is not one character.
one_sign:
    cmp     eax, tk_ident
    je      .word
    cmp     eax, tk_words
    jb      .no
.word:
    cmp     qword [tk_len], 1
    jne     .no
    mov     rax, [tk_str]
    movzx   eax, byte [rax]
    push    rax
    call    lx_skip_all
    pop     rax
    cmp     ebx, kw_escape_char
    jne     .comment
    mov     [lx_esc], eax
    clc
    ret
.comment:
    mov     [lx_com], eax
    clc
    ret
.no:
    stc
    ret

; char_token: eax = a token -> rax = the character that it names, 0 and ZF when it
; does not name one
char_token:
    cmp     eax, tk_ucs
    jne     .name
    mov     eax, [tk_num]
    jmp     char_by_ucs
.name:
    cmp     eax, tk_symbol
    jne     .none
    mov     rsi, [tk_str]
    mov     rdx, [tk_len]
    jmp     char_by_name
.none:
    xor     eax, eax
    ret

; char_name: eax = a token -> its name in full and the length at rdi, CF when it is
; no name
char_name:
    cmp     eax, tk_ucs
    je      .number
    cmp     eax, tk_symbol
    jne     .no
    mov     rsi, [tk_str]
    mov     rdx, [tk_len]
    mov     [rdi], rsi
    mov     [rdi + 8], rdx
    clc
    ret
.number:
    push    rdi
    mov     edi, 10
    call    alloc
    pop     rdi
    mov     [rdi], rax
    mov     qword [rdi + 8], 9
    mov     byte [rax], 'U'
    mov     rdx, [tk_num]
    mov     ecx, 8
    jmp     put_hex
.no:
    stc
    ret

; put_hex: ecx digits of rdx at rax + 1. Clobbers rcx, rdx, rsi.
put_hex:
    mov     esi, edx
    and     esi, 15
    movzx   esi, byte [.digits + rsi]
    mov     [rax + rcx], sil
    shr     rdx, 4
    dec     ecx
    jnz     put_hex
    clc
    ret
section .rodata
.digits:
    db "0123456789ABCDEF"
section .text

; charmap_add: the characters cm_from to cm_to, or just the first when there is no
; other, with the bytes tk_raw
charmap_add:
    mov     rcx, .name
    call    each_name
    ret
.name:
    call    charmap_new
    mov     rcx, [tk_len]               ;the next bytes
.carry:
    test    rcx, rcx
    jz      .full
    dec     rcx
    inc     byte [tk_raw + rcx]
    jz      .carry
    clc
    ret
.full:
    stc
    ret

; each_name: call rcx with the name rsi, rdx of each character from cm_from to
; cm_to, which can end this with CF
each_name:
    push    rbx
    push    rbp
    push    r12
    push    r13
    push    r14
    push    rcx
    cmp     qword [cm_to], 0
    jne     .range
    mov     rsi, [cm_from]
    mov     rdx, [cm_from + 8]
    call    rcx
    jmp     .out
.range:
    mov     rbx, [cm_from]
    mov     r12, [cm_from + 8]
    cmp     r12, [cm_to + 8]
    jne     .bad
    mov     r13, r12                    ;where the number in it begins
.back:
    test    r13, r13
    jz      .split
    movzx   eax, byte [rbx + r13 - 1]
    call    hex_digit
    jc      .split
    cmp     qword [cm_dec], 0
    je      .is_digit
    cmp     eax, 10
    jae     .split
.is_digit:
    dec     r13
    jmp     .back
.split:
    cmp     r13, r12
    je      .bad
    mov     rsi, rbx
    mov     rdi, [cm_to]
    mov     rcx, r13
    cmp     ecx, ecx
    repe    cmpsb
    jne     .bad
    lea     rsi, [rbx + r13]
    call    .value
    mov     rbp, rax
    mov     rsi, [cm_to]
    add     rsi, r13
    call    .value
    jc      .bad
    mov     r14, rax
    cmp     rbp, r14
    ja      .bad
.next:
    mov     rsi, rbx
    mov     rdx, r12
    call    keep_text
    push    rax
    lea     rax, [rax + r13 - 1]
    mov     rcx, r12
    sub     rcx, r13
    mov     rdx, rbp
    cmp     qword [cm_dec], 0
    jne     .decimal
    call    put_hex
    jmp     .named
.decimal:
    mov     rdi, rax
    mov     rax, rdx
    mov     esi, 10
.digit:
    xor     edx, edx
    div     rsi
    add     dl, '0'
    mov     [rdi + rcx], dl
    dec     ecx
    jnz     .digit
.named:
    pop     rsi
    mov     rdx, r12
    call    [rsp]
    jc      .full
    add     rbp, [cm_step]
    cmp     rbp, r14
    jbe     .next
    jmp     .out
.full:
    cmp     rbp, r14
    je      .out
    lexerr  "there are not enough bytes for this range"
    jmp     .out
.bad:
    lexerr  "these names are not the ends of a range"
.out:
    pop     rcx
    pop     r14
    pop     r13
    pop     r12
    pop     rbp
    pop     rbx
    ret
.value:                                 ;the number at rsi, up to r12 characters less r13
    mov     rcx, r12
    sub     rcx, r13
    cmp     ecx, 9
    ja      .too_big
    xor     edi, edi
.value_digit:
    movzx   eax, byte [rsi]
    call    hex_digit
    jc      .value_out
    inc     rsi
    mov     edx, 16
    cmp     qword [cm_dec], 0
    je      .base
    mov     edx, 10
.base:
    imul    rdi, rdx
    add     rdi, rax
    dec     ecx
    jnz     .value_digit
    clc
.value_out:
    mov     rax, rdi
    ret
.too_big:
    stc
    ret

; charmap_new: a character with the name rsi, rdx and the bytes tk_raw. The first
; one with a name, or with these bytes, stays.
charmap_new:
    push    rbx
    push    r12
    push    r13
    mov     r12, rsi
    mov     r13, rdx
    mov     edi, CH_SIZE
    call    alloc
    mov     rbx, rax
    mov     [rbx + CH_NAME], r12
    mov     rax, [tk_len]
    mov     [rbx + CH_COUNT], eax
    mov     rax, [tk_raw]
    mov     [rbx + CH_BYTES], rax
    mov     rax, [tk_raw + 8]
    mov     [rbx + CH_BYTES + 8], rax
    mov     dword [rbx + CH_UCS], NO_UCS
    cmp     r13, 5
    je      .length
    cmp     r13, 9
    jne     .insert
.length:
    cmp     byte [r12], 'U'
    je      .number
    cmp     byte [r12], 'P'
    jne     .insert
.number:
    call    hex_name
    jc      .insert
    bt      rax, 31
    jc      .insert
    mov     [rbx + CH_UCS], eax
    cmp     byte [r12], 'U'
    jne     .insert
    cmp     eax, UCS_LIMIT
    jae     .insert
    shl     rax, 3
    add     rax, [cm_ucs]
    cmp     qword [rax], 0
    jne     .insert
    mov     [rax], rbx
.insert:
    mov     rdi, cm_names
    mov     rsi, r12
    mov     rdx, r13
    mov     rcx, rbx
    call    map_add
    mov     rdi, cm_codes
    lea     rsi, [rbx + CH_BYTES]
    mov     edx, [rbx + CH_COUNT]
    mov     rcx, rbx
    call    map_add
    pop     r13
    pop     r12
    pop     rbx
    ret

    %endif
