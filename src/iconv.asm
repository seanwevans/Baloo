; src/iconv.asm -- convert text from one encoding to another.
; Usage: iconv [-cs] [-f FROM] [-t TO] [-o OUTPUT] [--verbose] [FILE...]
;        iconv -l
;   -f, --from-code  the encoding of the input
;   -t, --to-code    the encoding of the output
;   -c               leave out what cannot be converted
;   -o, --output     write to this file
;   -s, --silent     accepted; there are no warnings to leave out
;   -l, --list       show the names of all encodings
;   --verbose        show the names of the files as they are converted
; Without -f or -t, that encoding is the one of LC_ALL, LC_CTYPE or LANG, or
; UTF-8 if they do not name one. After TO there can be "//TRANSLIT", to write
; something similar for a character that TO does not have, and "//IGNORE", to
; leave it out but exit with 1.
;
; The tables are in include/charsets.db. Its format is described in
; scripts/make_charsets.py, which makes it.

    %define PROG "iconv"
    %include "include/sysdefs.inc"
    %include "include/util.inc"
    %include "include/slurp.inc"
    %include "include/permute.inc"
    %include "include/longopts.inc"

    %define NONE 0xFFFF
    %define HAVE_BIT 24
    %define HAVE (1 << HAVE_BIT)
    %define DEC_NOTHING -1              ;read something that is no character
    %define DEC_BAD -2
    %define DEC_SHORT -3                ;the input ends inside a character
    %define REC_SIZE 28
    %define GB_BMP 39420                ;four byte codes for the basic plane
    %define GB_REST 189000              ;the first one for the others

section .bss
    from_name   resq 1
    to_name     resq 1
    output      resq 1
    start       resq 1                  ;of the character
    begin       resq 1                  ;of the input
    decoder     resq 1
    encoder     resq 1
    from_id     resq 1                  ;numbers of what needs no table, or 0
    to_id       resq 1
    char        resd 1
    dec_state   resd 1
    dec_bits    resd 1
    dec_count   resd 1
    dec_high    resd 1                  ;high surrogate in UTF-7
    enc_state   resd 1
    enc_bits    resd 1
    enc_count   resd 1
    enc_header  resb 1
    skip        resb 1                  ;-c or //IGNORE
    ignore      resb 1                  ;//IGNORE
    skipped     resb 1
    translit    resb 1
    listing     resb 1
    verbose     resb 1
    status      resb 1
    dec_big     resb 1
    enc_big     resb 1
    dec_gb      resb 1
    enc_gb      resb 1
    dec_imap    resb 1
    enc_imap    resb 1
    dec_ucs2    resb 1
    enc_ucs2    resb 1
    encoding    resb 1                  ;1 while loading tables for the output
    alignb 8
    firsts      resb 256
    seconds     resb 256
    single      resw 256
    dense       resw 32768
    dec_lead    resb 256
    dec_single  resw 256
    dec_double  resw 65536
    dec_triple  resw 65536
    enc_table   resd 65536              ;HAVE and the bytes for each character, or 0
    namebuf     resb 64

section .rodata
    align   8
charsets:
    incbin  "include/charsets.db"

    optstring   db "cf:lo:st:", 1, 0
    longnames   db "from-code", 0, "f", "to-code", 0, "t", "list", 0, "l"
    db "output", 0, "o", "silent", 0, "s", "verbose", 0, 1, 0
    e_all       db "LC_ALL=", 0
    e_ctype     db "LC_CTYPE=", 0
    e_lang      db "LANG=", 0
    s_utf8      db "UTF-8", 0
    s_eucjp     db "EUC-JP", 0
    s_euckr     db "EUC-KR", 0
    s_translit  db "translit"
    s_ignore    db "ignore"
    m_from      db "iconv: conversion from '", 0
    m_to        db "iconv: conversion to '", 0
    m_unknown   db "' is not supported", 10, 0
    m_position  db "iconv: cannot convert the input at position ", 0
    m_short     db "iconv: the input ends inside a character", 10, 0
    m_skipped   db "iconv: some of the input could not be converted", 10, 0
    m_colon     db ":", 10, 0
    base64      db "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    direct      db "'(),-./:? ", 9, 10, 13, 0
    also_direct db '!"#$%&*;<=>@[]^_`{|}', 0

; bytes of each shape: ranges for the first, 0, ranges for the second, 0
    big5        db 0xA1, 0xF9, 0, 0x40, 0x7E, 0xA1, 0xFE, 0
    gbk         db 0x81, 0xFE, 0, 0x40, 0x7E, 0x80, 0xFE, 0
    uhc         db 0x81, 0xFE, 0, 0x41, 0x5A, 0x61, 0x7A, 0x81, 0xFE, 0
    sjis        db 0x81, 0x9F, 0xE0, 0xFC, 0, 0x40, 0x7E, 0x80, 0xFC, 0
    euc         db 0xA1, 0xFE, 0, 0xA1, 0xFE, 0
    align       8
    shapes      dq big5, gbk, uhc, sjis, euc
; in the order of the numbers in the table
    decoders    dq dec_table, dec_utf8, dec_u16, dec_u16, dec_u16, dec_u32, dec_u32
    dq dec_u32, dec_u16, dec_u16, dec_u16, dec_utf7, dec_utf7, dec_jp, dec_kr
    dq dec_u16
    encoders    dq enc_tables, enc_utf8, enc_u16, enc_u16, enc_u16, enc_u32, enc_u32
    dq enc_u32, enc_u16, enc_u16, enc_u16, enc_utf7, enc_utf7, enc_jp, enc_kr
    dq enc_u16
    big_endian  db 0, 0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0

section .text
global _start

_start:
    call    args_init
    mov     rdi, optstring
    mov     rsi, longnames
    xor     edx, edx
    mov     ecx, 1
    call    long_args
.options:
    mov     rdi, optstring
    call    getopt_any
    test    al, al
    jz      .parsed
    mov     rdi, [opt_arg]
    cmp     al, 'f'
    je      .from
    cmp     al, 't'
    je      .to
    cmp     al, 'o'
    je      .output
    cmp     al, 'c'
    je      .skip
    cmp     al, 'l'
    je      .list
    cmp     al, 's'
    je      .options
    cmp     al, 1
    je      .verbose
    usage   1, "iconv [-cs] [-f FROM] [-t TO] [-o OUTPUT] [FILE...] | iconv -l"
.from:
    mov     [from_name], rdi
    jmp     .options
.to:
    mov     [to_name], rdi
    jmp     .options
.output:
    mov     [output], rdi
    jmp     .options
.skip:
    mov     byte [skip], 1
    jmp     .options
.list:
    mov     byte [listing], 1
    jmp     .options
.verbose:
    mov     byte [verbose], 1
    jmp     .options

.parsed:
    cmp     byte [listing], 0
    jne     list_names
    mov     rdi, [from_name]
    call    find_encoding
    mov     rsi, m_from
    jc      unknown
    mov     r12d, eax
    mov     rdi, [to_name]
    call    find_encoding
    mov     rsi, m_to
    jc      unknown
    mov     r13d, eax

    mov     edi, r12d                   ;how to read
    call    record
    movzx   ecx, word [rax + 2]
    cmp     byte [rax], 0
    je      .from_built_in
    mov     [dec_gb], cl
    xor     ecx, ecx
.from_built_in:
    mov     [from_id], rcx
    mov     rax, [decoders + rcx*8]
    mov     [decoder], rax
    cmp     ecx, 12
    sete    [dec_imap]
    lea     eax, [rcx - 8]
    cmp     eax, 3
    setb    al
    cmp     ecx, 15
    sete    dl
    or      al, dl
    mov     [dec_ucs2], al
    mov     edi, r12d
    call    table_for
    call    load_table

    mov     edi, r13d                   ;how to write
    call    record
    movzx   ecx, word [rax + 2]
    cmp     byte [rax], 0
    je      .to_built_in
    mov     [enc_gb], cl
    xor     ecx, ecx
.to_built_in:
    mov     [to_id], rcx
    mov     rax, [encoders + rcx*8]
    mov     [encoder], rax
    cmp     ecx, 12
    sete    [enc_imap]
    mov     al, [big_endian + rcx]
    mov     [enc_big], al
    lea     eax, [rcx - 8]
    cmp     eax, 3
    setb    al
    cmp     ecx, 15
    sete    dl
    or      al, dl
    mov     [enc_ucs2], al
    mov     byte [encoding], 1
    mov     edi, r13d
    call    table_for
    call    load_table

    call    next_arg
    test    rax, rax
    jnz     .file
    mov     rax, s_dash
.file:
    mov     r12, rax
    mov     rdi, rax
    call    open_in
    jc      .failed
    mov     r13, rax
    mov     rdi, rax
    call    slurp
    mov     rdi, r13
    call    close_in
    mov     rax, [slurp_err]
    test    rax, rax
    js      .no_file
    cmp     byte [verbose], 0
    je      .convert
    mov     rsi, r12
    call    err_str
    mov     rsi, m_colon
    call    err_str
.convert:
    call    open_output
    call    convert
.next_file:
    call    next_arg
    test    rax, rax
    jnz     .file
    call    open_output                 ;even if there was nothing to write
    cmp     byte [ignore], 0
    je      .done
    cmp     byte [skipped], 0
    je      .done
    call    out_flush
    mov     rsi, m_skipped
    call    err_str
    mov     byte [status], 1
.done:
    movzx   edi, byte [status]
    jmp     finish_rdi
.no_file:
    mov     rdi, r12
    mov     rsi, rax
    call    warn_errno
.failed:
    mov     byte [status], 1
    jmp     .next_file

; unknown: rdi = the name, rsi = the start of the message
unknown:
    push    rdi
    call    err_str
    pop     rsi
    call    err_str
    mov     rsi, m_unknown
    call    err_str
    mov     edi, 1
    jmp     finish_rdi

; open_output: make the file of -o the standard output. This is after the first
; file was read, as it can be the same one.
open_output:
    mov     rdi, [output]
    test    rdi, rdi
    jz      .out
    mov     qword [output], 0
    push    rdi
    mov     esi, O_WRONLY | O_CREAT | O_TRUNC
    mov     edx, 0o666
    mov     eax, SYS_OPEN
    syscall
    pop     rdi
    test    rax, rax
    js      .failed
    cmp     eax, STDOUT_FILENO
    je      .out
    push    rax
    mov     edi, eax
    mov     esi, STDOUT_FILENO
    mov     eax, SYS_DUP2
    syscall
    pop     rdi
    mov     eax, SYS_CLOSE
    syscall
.out:
    ret
.failed:
    mov     rsi, rax
    call    warn_errno
    mov     edi, 1
    jmp     finish_rdi

list_names:
    mov     eax, [charsets]
    lea     rbx, [charsets + rax]
.name:
    cmp     byte [rbx], 0
    je      .done
    mov     rsi, rbx
    call    out_str
    mov     rsi, s_end
    call    out_str
.end:
    inc     rbx
    cmp     byte [rbx - 1], 0
    jne     .end
    inc     rbx                         ;its encoding
    jmp     .name
.done:
    finish  0

section .rodata
    s_dash      db "-", 0
    s_end       db "//", 10, 0
section .text

; convert: the slurped input to the output
convert:
    push    r12
    push    r13
    push    r14
    push    r15
    mov     r12, [slurp_ptr]
    mov     [begin], r12
    mov     r13, r12
    add     r13, [slurp_len]
    mov     r14, [decoder]
    mov     r15, [encoder]
    xor     eax, eax
    mov     [dec_state], eax
    mov     [dec_bits], eax
    mov     [dec_count], eax
    mov     [dec_high], eax
    mov     [enc_state], eax
    mov     [enc_bits], eax
    mov     [enc_count], eax
    mov     [enc_header], al
    cmp     r12, r13
    je      .out
    call    begin_input
    call    begin_output
.next:
    cmp     r12, r13
    jae     .end
    mov     [start], r12
    call    r14
    test    eax, eax
    js      .problem
    mov     [char], eax
    mov     edi, eax
    call    r15
    jnc     .next
    mov     eax, [char]                 ;language tags are of no use elsewhere
    shr     eax, 7
    cmp     eax, 0xE0000 >> 7
    je      .next
    cmp     byte [translit], 0
    je      .bad
    call    similar
    jnc     .next
.bad:
    cmp     byte [skip], 0
    je      .fail
    mov     byte [skipped], 1
    jmp     .next
.problem:
    cmp     eax, DEC_NOTHING
    je      .next
    cmp     eax, DEC_BAD
    je      .bad
    mov     rsi, m_short
    call    end_output
    mov     r12, m_short
    jmp     .message
.end:
    call    end_output
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    ret
.fail:
    call    out_flush
    mov     rsi, m_position
    call    err_str
    mov     rax, [start]
    sub     rax, [begin]
    call    fmt_uint
    mov     edi, STDERR_FILENO
    call    write_all
    mov     r12, util_nl
.message:
    call    out_flush
    mov     rsi, r12
    mov     edx, 1
    cmp     r12, util_nl
    je      .newline
    call    err_str
    jmp     .exit
.newline:
    mov     edi, STDERR_FILENO
    call    write_all
.exit:
    mov     edi, 1
    jmp     finish_rdi

; similar: write ASCII for the character [char], or a "?". CF set if that is
; not possible.
similar:
    push    rbx
    push    rbp
    mov     eax, [charsets + 12]
    lea     rbx, [charsets + rax]
    mov     edx, [char]
.next:
    movzx   eax, word [rbx]
    test    eax, eax
    jz      .unknown
    movzx   ebp, byte [rbx + 2]
    add     rbx, 3
    cmp     eax, edx
    je      .write
    add     rbx, rbp
    jmp     .next
.unknown:
    mov     edi, '?'
    call    [encoder]
    jmp     .out
.write:
    dec     ebp
    js      .good
    movzx   edi, byte [rbx]
    inc     rbx
    call    [encoder]
    jnc     .write
    jmp     .out
.good:
    clc
.out:
    pop     rbp
    pop     rbx
    ret

; ---------------------------------------------------------------- the tables

; record: rax = the entry of encoding edi
record:
    imul    eax, edi, REC_SIZE
    mov     ecx, [charsets + 4]
    add     rax, rcx
    add     rax, charsets
    ret

; find_encoding: eax = the number of the encoding with the name rdi, CF set if
; there is none. A null or empty name is for the one of the locale.
find_encoding:
    push    rbx
    push    r12
    push    rdi
    test    rdi, rdi
    jz      .locale
.blank:
    cmp     byte [rdi], ' '
    jne     .look
    inc     rdi
    jmp     .blank
.look:
    call    copy_name
    cmp     byte [namebuf], 0
    je      .locale
    xor     r12d, r12d                  ;first the exact name
    call    lookup
    jnc     .out
    inc     r12d                        ;then without "-" and the like
    call    lookup
.out:
    pop     rdi
    pop     r12
    pop     rbx
    ret
.locale:
    mov     rdi, e_all
    call    .variable
    jnz     .set
    mov     rdi, e_ctype
    call    .variable
    jnz     .set
    mov     rdi, e_lang
    call    .variable
    jz      .utf8
.set:
    cmp     byte [rax], '.'
    je      .codeset
    inc     rax
    cmp     byte [rax - 1], 0
    jne     .set
.utf8:
    mov     rdi, s_utf8
    call    copy_name
    xor     r12d, r12d
    call    lookup
    jmp     .out
.codeset:
    lea     rdi, [rax + 1]
    call    copy_name
    mov     r12d, 1
    call    lookup
    jnc     .out
    jmp     .utf8
.variable:                              ;ZF set when it is empty or not there
    mov     rsi, [opt_envp]
    call    __find_env
    test    rax, rax
    jz      .none
    cmp     byte [rax], 0
.none:
    ret

; copy_name: rdi to [namebuf] in capitals, up to "//" or "@", with a look at
; what follows it
copy_name:
    mov     rsi, namebuf
    lea     r8, [rsi + 62]
.next:
    mov     al, [rdi]
    test    al, al
    jz      .end
    cmp     al, '@'
    je      .end
    cmp     word [rdi], "//"
    je      .suffix
    cmp     al, 'a'
    jb      .store
    cmp     al, 'z'
    ja      .store
    sub     al, 32
.store:
    cmp     rsi, r8
    jae     .skip_it
    mov     [rsi], al
    inc     rsi
.skip_it:
    inc     rdi
    jmp     .next
.suffix:
    mov     byte [rsi], 0
.word:
    cmp     byte [rdi], 0
    je      .out
    mov     rdx, s_translit
    mov     ecx, 8
    call    .is
    jne     .not_translit
    mov     byte [translit], 1
.not_translit:
    mov     rdx, s_ignore
    mov     ecx, 6
    call    .is
    jne     .not_ignore
    mov     byte [ignore], 1
    mov     byte [skip], 1
.not_ignore:
    inc     rdi
    jmp     .word
.end:
    mov     byte [rsi], 0
.out:
    ret
.is:                                    ;ZF set if rdi begins with rdx
    xor     r9d, r9d
.letter:
    mov     al, [rdi + r9]
    or      al, 0x20
    cmp     al, [rdx + r9]
    jne     .is_not
    inc     r9d
    cmp     r9d, ecx
    jne     .letter
.is_not:
    ret

; lookup: eax = the encoding with the name [namebuf], CF set if there is none.
; r12 = 1 to ignore all but letters and digits
lookup:
    mov     eax, [charsets]
    lea     rbx, [charsets + rax]
.name:
    cmp     byte [rbx], 0
    je      .none
    mov     rsi, namebuf
    mov     rdi, rbx
.char:
    mov     al, [rdi]
    mov     dl, [rsi]
    test    r12d, r12d
    jz      .compare
    call    .plain
    jc      .skip_left
    xchg    al, dl
    call    .plain
    jc      .skip_right
.compare:
    cmp     al, dl
    jne     .next
    inc     rdi
    inc     rsi
    test    al, al
    jnz     .char
    movzx   eax, byte [rdi]
    clc
    ret
.skip_left:
    inc     rdi
    jmp     .char
.skip_right:
    inc     rsi
    jmp     .char
.next:
    inc     rbx
    cmp     byte [rbx - 1], 0
    jne     .next
    inc     rbx
    jmp     .name
.none:
    stc
    ret
.plain:                                 ;CF set when al does not count
    test    al, al
    jz      .counts
    cmp     al, '0'
    jb      .out
    cmp     al, ':'
    je      .no
    cmp     al, '_'
    je      .no
.counts:
    clc
.out:
    ret
.no:
    stc
    ret

; table_for: ISO-2022 needs the tables of EUC. edi = encoding, before and after
table_for:
    push    rdi
    call    record
    pop     rdi
    cmp     byte [rax], 0
    jne     .out
    push    r12
    push    rbx
    mov     ecx, [rax + 2]
    mov     rax, s_eucjp
    cmp     cx, 13
    je      .look
    mov     rax, s_euckr
    cmp     cx, 14
    jne     .restore
.look:
    mov     rdi, rax
    call    copy_name
    xor     r12d, r12d
    call    lookup
    mov     edi, eax
.restore:
    pop     rbx
    pop     r12
.out:
    ret

; load_table: fill the tables for encoding edi
load_table:
    push    rbx
    push    rbp
    push    r12
    push    r13
    push    r14
    push    r15
    call    record
    mov     rbx, rax
    cmp     byte [encoding], 0
    jne     .clean
    mov     rdi, dec_single
    mov     ecx, 256 + 65536 * 2
    mov     eax, NONE
    rep     stosw
.clean:
    cmp     byte [rbx], 0
    je      .out
    mov     rdi, single
    mov     ecx, 256
    mov     eax, NONE
    rep     stosw
    mov     edi, [rbx + 4]
    call    load_single
    xor     r12d, r12d
.single:
    movzx   eax, word [single + r12*2]
    mov     edx, r12d
    call    put
    inc     r12d
    cmp     r12d, 256
    jne     .single
    cmp     byte [rbx], 2
    jne     .pairs

    movzx   eax, byte [rbx + 1]
    mov     rsi, [shapes + rax*8]
    mov     rdi, firsts
    call    expand
    mov     r13, rax
    mov     rdi, seconds
    call    expand
    mov     r14, rax
    mov     rcx, r13
    imul    rcx, r14
    mov     esi, [rbx + 16]
    add     rsi, charsets
    mov     rdi, dense
    rep     movsw
    mov     esi, [rbx + 20]
    add     rsi, charsets
    movzx   edx, word [rsi]
    add     rsi, 2
.change:
    dec     edx
    js      .changed
    movzx   edi, word [rsi]
    lea     rdi, [dense + rdi*2]
    movzx   ecx, word [rsi + 2]
    movzx   eax, word [rsi + 4]
    add     rsi, 6
    rep     stosw
    jmp     .change
.changed:
    mov     r15, dense
    xor     r12d, r12d
.first:
    xor     ebp, ebp
.second:
    movzx   edx, byte [firsts + r12]
    shl     edx, 8
    mov     dl, [seconds + rbp]
    movzx   eax, word [r15]
    add     r15, 2
    call    put
    inc     ebp
    cmp     ebp, r14d
    jne     .second
    inc     r12d
    cmp     r12d, r13d
    jne     .first

    mov     r15d, [rbx + 24]            ;after 0x8F
    test    r15d, r15d
    jz      .pairs
    add     r15, charsets
    mov     r12d, 0x8FA1
.third:
    mov     ebp, 0xA1
.fourth:
    mov     edx, r12d
    shl     edx, 8
    or      edx, ebp
    movzx   eax, word [r15]
    add     r15, 2
    call    put
    inc     ebp
    cmp     ebp, 0xFF
    jne     .fourth
    inc     r12d
    cmp     r12d, 0x8FFF
    jne     .third

.pairs:
    mov     r15d, [rbx + 8]
    test    r15d, r15d
    jz      .extras
    add     r15, charsets
    movzx   r12d, word [r15]
.pair:
    add     r15, 2
    dec     r12d
    js      .extras
    movzx   edx, word [r15]
    add     r15, 2
    movzx   eax, word [r15]
    call    put
    jmp     .pair
.extras:
    cmp     byte [encoding], 0
    je      .out
    mov     r15d, [rbx + 12]
    test    r15d, r15d
    jz      .out
    add     r15, charsets
    movzx   ecx, word [r15]
    add     r15, 2
.extra:
    dec     ecx
    js      .out
    movzx   eax, word [r15]
    mov     edx, [r15 + 2]
    mov     [enc_table + rax*4], edx
    add     r15, 6
    jmp     .extra
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbp
    pop     rbx
    ret

; load_single: fill [single] with the entry at offset edi and what it is based on
load_single:
    push    rbx
    lea     rbx, [charsets + rdi]
    movzx   edi, word [rbx]
    shl     edi, 2
    jz      .mine
    call    load_single
.mine:
    movzx   ecx, word [rbx + 2]
    add     rbx, 4
.next:
    dec     ecx
    js      .out
    movzx   eax, byte [rbx]
    movzx   edx, word [rbx + 1]
    mov     [single + rax*2], dx
    add     rbx, 3
    jmp     .next
.out:
    pop     rbx
    ret

; expand: the ranges at rsi to bytes at rdi, rax = how many
expand:
    xor     eax, eax
.range:
    movzx   ecx, byte [rsi]
    inc     rsi
    test    ecx, ecx
    jz      .out
    movzx   edx, byte [rsi]
    inc     rsi
.next:
    mov     [rdi + rax], cl
    inc     eax
    inc     ecx
    cmp     ecx, edx
    jbe     .next
    jmp     .range
.out:
    ret

; put: the bytes edx are the character eax. The first ones for it count.
put:
    cmp     eax, NONE
    je      .out
    cmp     byte [encoding], 0
    je      .decode
    cmp     dword [enc_table + rax*4], 0
    jne     .out
    or      edx, HAVE
    mov     [enc_table + rax*4], edx
.out:
    ret
.decode:
    cmp     edx, 0x100
    jb      .single
    cmp     edx, 0x10000
    jb      .double
    movzx   edx, dx
    mov     [dec_triple + rdx*2], ax
    mov     byte [dec_lead + 0x8F], 1
    ret
.single:
    mov     [dec_single + rdx*2], ax
    ret
.double:
    mov     [dec_double + rdx*2], ax
    shr     edx, 8
    mov     byte [dec_lead + rdx], 1
    ret

; ------------------------------------------------------------------ decoders
; r12 = input, r13 = its end. They give a character in eax or one of DEC_..., and
; move r12 past what they have read.

; begin_input: find the order of the bytes
begin_input:
    mov     rcx, [from_id]
    mov     al, [big_endian + rcx]
    mov     [dec_big], al
    mov     rax, r13
    sub     rax, r12
    cmp     ecx, 5
    je      .utf32
    cmp     ecx, 14
    je      .korean
    cmp     ecx, 15
    je      .utf16
    cmp     ecx, 2
    jne     .out
.utf16:
    cmp     rax, 2
    jb      .out
    cmp     word [r12], 0xFEFF
    je      .little16
    cmp     word [r12], 0xFFFE
    jne     .out
    mov     byte [dec_big], 1
.little16:
    add     r12, 2
.out:
    ret
.utf32:
    cmp     rax, 4
    jb      .out
    cmp     dword [r12], 0xFEFF
    je      .little32
    cmp     dword [r12], 0xFFFE0000
    jne     .out
    mov     byte [dec_big], 1
.little32:
    add     r12, 4
    ret
.korean:
    cmp     rax, 4
    jb      .out
    cmp     dword [r12], `\e$)C`
    je      .little32
    ret

dec_utf8:
    movzx   eax, byte [r12]
    inc     r12
    test    al, al
    jns     .out
    cmp     al, 0xC2
    jb      .bad
    cmp     al, 0xF4
    ja      .bad
    mov     ecx, 1                      ;more bytes
    mov     r8d, 0x80                   ;the least with this length
    mov     edx, 0x1F
    cmp     al, 0xE0
    jb      .more
    inc     ecx
    mov     r8d, 0x800
    mov     edx, 0x0F
    cmp     al, 0xF0
    jb      .more
    inc     ecx
    mov     r8d, 0x10000
    mov     edx, 0x07
.more:
    and     eax, edx
.next:
    cmp     r12, r13
    jae     .short
    movzx   edx, byte [r12]
    xor     edx, 0x80
    cmp     edx, 0x3F
    ja      .bad
    shl     eax, 6
    or      eax, edx
    inc     r12
    dec     ecx
    jnz     .next
    cmp     eax, r8d
    jb      .bad
is_scalar:                              ;can eax be a character?
    cmp     eax, 0x10FFFF
    ja      dec_utf8.bad
    lea     ecx, [rax - 0xD800]
    cmp     ecx, 0x800
    jb      dec_utf8.bad
    ret
dec_utf8.out:
    ret
dec_utf8.bad:
    mov     eax, DEC_BAD
    ret
dec_utf8.short:
    mov     eax, DEC_SHORT
    ret

dec_u16:
    call    unit
    jc      dec_utf8.short
    lea     ecx, [rax - 0xD800]
    cmp     ecx, 0x800
    jae     .out
    cmp     ecx, 0x400
    jae     .bad
    cmp     byte [dec_ucs2], 0
    jne     .bad
    mov     edx, eax
    call    unit
    jc      dec_utf8.short
    sub     eax, 0xDC00
    cmp     eax, 0x400
    jae     .alone
    shl     edx, 10
    lea     eax, [rax + rdx - (0xD800 << 10) + 0x10000]
.out:
    ret
.alone:
    sub     r12, 2
.bad:
    mov     eax, DEC_BAD
    ret

; unit: the next 16 bits in eax, CF set at the end
unit:
    lea     rax, [r12 + 2]
    cmp     r13, rax
    jb      .out
    movzx   eax, word [r12]
    add     r12, 2
    cmp     byte [dec_big], 0
    je      .out
    xchg    al, ah
.out:
    ret

dec_u32:
    lea     rax, [r12 + 4]
    cmp     r13, rax
    jb      dec_utf8.short
    mov     eax, [r12]
    add     r12, 4
    cmp     byte [dec_big], 0
    je      is_scalar
    bswap   eax
    jmp     is_scalar

dec_table:
    movzx   ecx, byte [r12]
    mov     r8, r13
    sub     r8, r12                     ;what is left
    cmp     byte [dec_gb], 0
    je      .double
    cmp     r8, 2
    jb      .double
    movzx   eax, byte [r12 + 1]
    sub     eax, '0'
    cmp     eax, 9
    jbe     .four
.double:
    cmp     byte [dec_lead + rcx], 0
    je      .single
    cmp     r8, 1
    je      .last
    mov     edx, ecx
    shl     edx, 8
    mov     dl, [r12 + 1]
    movzx   eax, word [dec_double + rdx*2]
    cmp     eax, NONE
    je      .triple
    add     r12, 2
    ret
.triple:
    cmp     ecx, 0x8F
    jne     .single
    cmp     r8, 2
    je      .last
    movzx   edx, word [r12 + 1]
    xchg    dl, dh
    movzx   eax, word [dec_triple + rdx*2]
    cmp     eax, NONE
    je      .single
    add     r12, 3
    ret
.single:
    movzx   eax, word [dec_single + rcx*2]
    inc     r12
    cmp     eax, NONE
    je      dec_utf8.bad
    ret
.last:                                  ;a first byte, or a character
    movzx   eax, word [dec_single + rcx*2]
    cmp     eax, NONE
    je      dec_utf8.short
    inc     r12
    ret
.four:
    sub     ecx, 0x81
    cmp     ecx, 0xFE - 0x81
    ja      .not_four
    cmp     r8, 4
    jb      dec_utf8.short
    imul    ecx, ecx, 10
    add     eax, ecx
    movzx   ecx, byte [r12 + 2]
    sub     ecx, 0x81
    cmp     ecx, 0xFE - 0x81
    ja      .bad_four
    imul    eax, eax, 126
    add     eax, ecx
    movzx   ecx, byte [r12 + 3]
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .bad_four
    imul    eax, eax, 10
    add     eax, ecx
    add     r12, 4
    cmp     eax, GB_BMP
    jb      .range
    sub     eax, GB_REST - 0x10000
    cmp     eax, 0x10000
    jb      dec_utf8.bad
    jmp     is_scalar
.not_four:
    add     ecx, 0x81
    jmp     .double
.bad_four:
    inc     r12
    jmp     dec_utf8.bad
.range:
    mov     ecx, [charsets + 8]
    movzx   edx, word [charsets + rcx]
    lea     rcx, [charsets + rcx + 2]
    lea     rcx, [rcx + rdx*4]
.back:
    sub     rcx, 4
    movzx   edx, word [rcx]
    cmp     eax, edx
    jb      .back
    sub     eax, edx
    movzx   edx, word [rcx + 2]
    cmp     edx, NONE
    je      dec_utf8.bad
    add     eax, edx
    ret

; in_string: ZF set when the string rsi has the character eax
in_string:
    cmp     byte [rsi], 0
    je      .no
    inc     rsi
    cmp     al, [rsi - 1]
    jne     in_string
    ret
.no:
    test    rsi, rsi
    ret

; is_direct: CF set when the character eax stands for itself in UTF-7
is_direct:
    cmp     eax, 0x80
    jae     .no
    mov     ecx, eax
    or      ecx, 0x20
    sub     ecx, 'a'
    cmp     ecx, 26
    jb      .out
    lea     ecx, [rax - '0']
    cmp     ecx, 10
    jb      .out
    mov     rsi, direct
    call    in_string
    je      .yes
.no:
    clc
.out:
    ret
.yes:
    stc
    ret

; sextet: ecx = the value of the character eax in base 64, CF set if it has none
sextet:
    push    rax
    cmp     eax, 0x80
    jae     .no
    cmp     r8b, 0                      ;"," is for "/" in the form for IMAP
    je      .look
    cmp     al, '/'
    je      .no
    cmp     al, ','
    jne     .look
    mov     al, '/'
.look:
    xor     ecx, ecx
.next:
    cmp     al, [base64 + rcx]
    je      .out
    inc     ecx
    cmp     ecx, 64
    jne     .next
.no:
    stc
.out:
    pop     rax
    ret

dec_utf7:
    movzx   eax, byte [r12]
    inc     r12
    cmp     dword [dec_state], 0
    jne     .base64
    mov     dl, '+'
    cmp     byte [dec_imap], 0
    je      .shift
    mov     dl, '&'
.shift:
    cmp     al, dl
    je      .shifted
    cmp     byte [dec_imap], 0
    jne     .printable
    call    is_direct
    jc      .out
    mov     rsi, also_direct
    call    in_string
    jne     dec_utf8.bad
.out:
    ret
.printable:
    lea     ecx, [rax - 32]
    cmp     ecx, 94
    ja      dec_utf8.bad
    ret
.shifted:
    cmp     r12, r13
    jae     dec_utf8.short
    cmp     byte [r12], '-'             ;the character itself
    je      .itself
    mov     dword [dec_state], 1
    mov     dword [dec_bits], 0
    mov     dword [dec_count], 0
    mov     eax, DEC_NOTHING
    ret
.itself:
    inc     r12
    ret
.base64:
    mov     r8b, [dec_imap]
    call    sextet
    jc      .leave
    mov     eax, [dec_bits]
    shl     eax, 6
    or      eax, ecx
    mov     [dec_bits], eax
    mov     ecx, [dec_count]
    add     ecx, 6
    mov     [dec_count], ecx
    sub     ecx, 16
    jb      .nothing
    mov     [dec_count], ecx
    shr     eax, cl
    mov     edx, 1
    shl     edx, cl
    dec     edx
    and     [dec_bits], edx
    movzx   eax, ax
    mov     edx, [dec_high]
    test    edx, edx
    jnz     .low
    lea     ecx, [rax - 0xD800]
    cmp     ecx, 0x800
    jae     .out
    cmp     ecx, 0x400
    jae     .bad
    mov     [dec_high], eax
.nothing:
    mov     eax, DEC_NOTHING
    ret
.low:
    mov     dword [dec_high], 0
    sub     eax, 0xDC00
    cmp     eax, 0x400
    jae     .bad
    shl     edx, 10
    lea     eax, [rax + rdx - (0xD800 << 10) + 0x10000]
    ret
.leave:
    mov     dword [dec_state], 0
    cmp     dword [dec_high], 0
    jne     .bad
    cmp     dword [dec_count], 6
    jae     .bad
    cmp     dword [dec_bits], 0
    jne     .bad
    cmp     al, '-'
    je      .nothing
    cmp     byte [dec_imap], 0
    jne     .bad
    dec     r12
    jmp     dec_utf7
.bad:
    mov     dword [dec_state], 0
    mov     dword [dec_high], 0
    jmp     dec_utf8.bad

; states: 0 ASCII, 1 the Japanese form of it, 2 two bytes
dec_jp:
    movzx   eax, byte [r12]
    cmp     al, 27
    je      .escape
    inc     r12
    cmp     al, 0x80
    jae     dec_utf8.bad
    cmp     al, 0x21
    jb      .out
    cmp     al, 0x7F
    je      .out
    cmp     dword [dec_state], 1
    jb      .out
    ja      two_bytes
    cmp     al, 0x5C
    je      .yen
    cmp     al, 0x7E
    je      .line
.out:
    ret
.yen:
    mov     eax, 0xA5
    ret
.line:
    mov     eax, 0x203E
    ret
.escape:
    mov     rax, r13
    sub     rax, r12
    cmp     rax, 3
    jb      .itself
    movzx   eax, word [r12 + 1]
    xor     ecx, ecx
    cmp     ax, "(B"
    je      .state
    inc     ecx
    cmp     ax, "(J"
    je      .state
    inc     ecx
    cmp     ax, "$@"
    je      .state
    cmp     ax, "$B"
    je      .state
.itself:                                ;nothing that is known here
    inc     r12
    mov     eax, 27
    ret
.state:
    mov     [dec_state], ecx
    add     r12, 3
    mov     eax, DEC_NOTHING
    ret

; two_bytes: a character of two bytes, the first of them in eax
two_bytes:
    cmp     r12, r13
    jae     dec_utf8.short
    mov     edx, eax
    shl     edx, 8
    mov     dl, [r12]
    test    dl, dl
    js      dec_utf8.bad
    or      edx, 0x8080
    movzx   eax, word [dec_double + rdx*2]
    cmp     eax, NONE
    je      dec_utf8.bad
    inc     r12
    ret

dec_kr:
    movzx   eax, byte [r12]
    inc     r12
    cmp     al, 14
    je      .out_shift
    cmp     al, 15
    je      .in_shift
    cmp     al, 27
    je      .escape
    cmp     al, 0x80
    jae     dec_utf8.bad
    cmp     al, 0x21
    jb      .out
    cmp     dword [dec_state], 0
    jne     two_bytes
.out:
    ret
.out_shift:
    mov     dword [dec_state], 1
    jmp     .nothing
.in_shift:
    mov     dword [dec_state], 0
.nothing:
    mov     eax, DEC_NOTHING
    ret
.escape:                                ;the header can come again
    mov     rcx, r13
    sub     rcx, r12
    cmp     rcx, 3
    jb      .out
    cmp     word [r12], "$)"
    jne     .out
    cmp     byte [r12 + 2], 'C'
    jne     .out
    add     r12, 3
    jmp     .nothing

; ------------------------------------------------------------------ encoders
; They write the character edi. CF set if they cannot.

begin_output:
    mov     rax, [to_id]
    cmp     eax, 2
    je      .mark
    cmp     eax, 5
    je      .mark
    cmp     eax, 14
    je      .korean
    cmp     eax, 15
    jne     .out
.mark:
    mov     edi, 0xFEFF
    call    [encoder]
.out:
    ret
.korean:
    mov     rsi, header_kr
    jmp     out_str

section .rodata
    header_kr   db 27, "$)C", 0
section .text

; end_output: back to the first state
end_output:
    mov     rax, [to_id]
    cmp     eax, 11
    je      leave_base64
    cmp     eax, 12
    je      leave_base64
    xor     edx, edx
    cmp     eax, 13
    je      jp_state
    cmp     eax, 14
    je      kr_state
    ret

enc_utf8:
    mov     eax, edi
    cmp     edi, 0x80
    jb      .last
    cmp     edi, 0x800
    jb      .two
    cmp     edi, 0x10000
    jb      .three
    shr     eax, 18
    or      al, 0xF0
    call    out_char
    mov     eax, edi
    shr     eax, 12
    call    .more
    jmp     .second
.three:
    shr     eax, 12
    or      al, 0xE0
    call    out_char
.second:
    mov     eax, edi
    shr     eax, 6
    call    .more
    jmp     .end
.two:
    shr     eax, 6
    or      al, 0xC0
    call    out_char
.end:
    mov     eax, edi
.more:
    and     al, 0x3F
    or      al, 0x80
.last:
    call    out_char
    clc
    ret

; out_char: al to the output, keeps rdi
out_char:
    push    rdi
    call    out_byte
    pop     rdi
    ret

enc_u16:
    cmp     edi, 0x10000
    jae     .high
    lea     eax, [rdi - 0xD800]
    cmp     eax, 0x800
    jb      .no
.unit:
    mov     eax, edi
    cmp     byte [enc_big], 0
    jne     .big
    call    out_char
    mov     eax, edi
    shr     eax, 8
    jmp     .last
.big:
    shr     eax, 8
    call    out_char
    mov     eax, edi
.last:
    call    out_char
    clc
    ret
.high:
    cmp     byte [enc_ucs2], 0
    jne     .no
    push    rdi
    shr     edi, 10
    add     edi, 0xD800 - (0x10000 >> 10)
    call    .unit
    pop     rdi
    and     edi, 0x3FF
    or      edi, 0xDC00
    jmp     .unit
.no:
    stc
    ret

enc_u32:
    cmp     byte [enc_big], 0
    je      .write
    bswap   edi
.write:
    push    rbx
    mov     ebx, 4
.next:
    mov     eax, edi
    call    out_char
    shr     edi, 8
    dec     ebx
    jnz     .next
    pop     rbx
    clc
    ret

enc_tables:
    cmp     edi, 0xFFFF
    ja      .outside
    mov     eax, edi
    mov     edi, [enc_table + rax*4]
    btr     edi, HAVE_BIT
    jc      .write
    mov     edi, eax
    cmp     byte [enc_gb], 0
    jne     .range
.no:
    stc
    ret
.write:
    bsr     ecx, edi                    ;the highest byte first
    jz      .one
    and     ecx, 24
    jz      .one
    cmp     ecx, 16
    jb      .two
    mov     eax, edi
    shr     eax, 16
    call    out_char
.two:
    mov     eax, edi
    shr     eax, 8
    call    out_char
.one:
    mov     eax, edi
    call    out_char
    clc
    ret
.outside:
    cmp     byte [enc_gb], 0
    je      .no
    lea     eax, [rdi + GB_REST - 0x10000]
    jmp     .four
.range:                                 ;which range has this character?
    mov     ecx, [charsets + 8]
    movzx   edx, word [charsets + rcx]
    lea     rsi, [charsets + rcx + 2]
    lea     rdx, [rsi + rdx*4]
    mov     r8d, GB_BMP                 ;the end of the range
.back:
    sub     rdx, 4
    cmp     rdx, rsi
    jb      .no
    movzx   eax, word [rdx]
    movzx   ecx, word [rdx + 2]
    cmp     ecx, NONE
    je      .before
    neg     ecx
    add     ecx, edi
    js      .before
    add     ecx, eax
    cmp     ecx, r8d
    jb      .in_range
.before:
    mov     r8d, eax
    jmp     .back
.in_range:
    mov     eax, ecx
.four:
    push    rbx
    xor     edx, edx
    mov     ecx, 10
    div     ecx
    lea     ebx, [rdx + '0']
    xor     edx, edx
    mov     ecx, 126
    div     ecx
    shl     ebx, 8
    lea     ebx, [rbx + rdx + 0x81]
    xor     edx, edx
    mov     ecx, 10
    div     ecx
    shl     ebx, 8
    lea     ebx, [rbx + rdx + '0']
    shl     ebx, 8
    lea     edi, [rbx + rax + 0x81]
    pop     rbx
    jmp     enc_u32.write

; states: 1 while in base 64, with enc_count bits left in enc_bits
enc_utf7:
    push    rbx
    mov     ebx, edi
    mov     eax, edi
    cmp     byte [enc_imap], 0
    jne     .imap
    call    is_direct
    jnc     .encode
    jmp     .plain
.imap:
    lea     ecx, [rax - 32]
    cmp     ecx, 94
    ja      .encode
.plain:
    cmp     dword [enc_state], 0
    je      .write
    cmp     byte [enc_imap], 0
    jne     .marked
    mov     r8d, 0
    call    sextet                      ;could be taken for a part of it
    jnc     .marked
    cmp     al, '-'
    je      .marked
    call    pad_base64
    jmp     .write
.marked:
    call    leave_base64
.write:
    mov     eax, ebx
    call    out_byte
    cmp     bl, '&'
    jne     .good
    mov     al, '-'
    call    out_byte
    jmp     .good
.encode:
    cmp     dword [enc_state], 0
    jne     .shifted
    mov     al, '&'
    cmp     byte [enc_imap], 0
    jne     .shift
    mov     al, '+'
    cmp     ebx, '+'
    jne     .shift
    call    out_byte
    mov     al, '-'
    call    out_byte
    jmp     .good
.shift:
    call    out_byte
    mov     dword [enc_state], 1
.shifted:
    mov     edi, ebx
    cmp     ebx, 0x10000
    jb      .last
    shr     edi, 10
    add     edi, 0xD800 - (0x10000 >> 10)
    call    .unit
    mov     edi, ebx
    and     edi, 0x3FF
    or      edi, 0xDC00
.last:
    call    .unit
.good:
    pop     rbx
    clc
    ret
.unit:
    shl     dword [enc_bits], 16
    or      [enc_bits], edi
    add     dword [enc_count], 16
.six:
    mov     ecx, [enc_count]
    sub     ecx, 6
    jb      .unit_done
    mov     [enc_count], ecx
    mov     eax, [enc_bits]
    shr     eax, cl
    call    digit
    jmp     .six
.unit_done:
    ret

; digit: write the low 6 bits of eax
digit:
    and     eax, 63
    mov     al, [base64 + rax]
    cmp     al, '/'
    jne     .write
    cmp     byte [enc_imap], 0
    je      .write
    mov     al, ','
.write:
    jmp     out_byte

; pad_base64: write the bits that are left
pad_base64:
    cmp     dword [enc_count], 0
    je      .done
    mov     eax, [enc_bits]
    mov     ecx, 6
    sub     ecx, [enc_count]
    shl     eax, cl
    call    digit
.done:
    xor     eax, eax
    mov     [enc_state], eax
    mov     [enc_count], eax
    mov     [enc_bits], eax
    ret

leave_base64:
    cmp     dword [enc_state], 0
    je      .out
    call    pad_base64
    mov     al, '-'
    jmp     out_byte
.out:
    ret

enc_jp:
    push    rbx
    mov     ebx, edi
    cmp     edi, 0x80
    jae     .not_ascii
    xor     edx, edx
    cmp     dword [enc_state], 1
    jne     .single
    cmp     edi, 10                     ;lines end in ASCII
    je      .single
    cmp     edi, 13
    je      .single
    cmp     edi, 0x5C
    je      .single
    cmp     edi, 0x7E
    je      .single
    inc     edx                         ;the same in both
.single:
    call    jp_state
    mov     eax, ebx
    call    out_byte
.good:
    pop     rbx
    clc
    ret
.not_ascii:
    mov     edx, 1
    mov     ebx, 0x5C
    cmp     edi, 0xA5
    je      .single
    mov     ebx, 0x7E
    cmp     edi, 0x203E
    je      .single
    call    two_byte_code
    jc      .no
    mov     edx, 2
    call    jp_state
    call    write_two
    jmp     .good
.no:
    pop     rbx
    stc
    ret

; two_byte_code: ebx = the two bytes of the character edi, CF set for none
two_byte_code:
    cmp     edi, 0xFFFF
    ja      .no
    mov     ebx, [enc_table + rdi*4]
    btr     ebx, HAVE_BIT
    cmp     ebx, 0xFFFF
    ja      .no
    mov     eax, ebx
    and     eax, 0x8080
    cmp     eax, 0x8080
    jne     .no
    cmp     ebx, 0xA100                 ;after 0x8E
    ret
.no:
    stc
    ret

write_two:
    mov     eax, ebx
    shr     eax, 8
    and     al, 0x7F
    call    out_byte
    mov     eax, ebx
    and     al, 0x7F
    jmp     out_byte

; jp_state: change to the state edx, if it is another one
jp_state:
    cmp     [enc_state], edx
    je      .out
    mov     [enc_state], edx
    mov     rsi, jp_escapes
    lea     rsi, [rsi + rdx*4]
    jmp     out_str
.out:
    ret

section .rodata
    jp_escapes  db 27, "(B", 0, 27, "(J", 0, 27, "$B", 0
section .text

enc_kr:
    push    rbx
    mov     ebx, edi
    cmp     edi, 0x80
    jae     .not_ascii
    xor     edx, edx
    call    kr_state
    mov     eax, ebx
    call    out_byte
    jmp     .good
.not_ascii:
    cmp     edi, 0x20A9                 ;EUC-KR has it as another one
    je      .no
    call    two_byte_code
    jc      .no
    mov     edx, 1
    call    kr_state
    call    write_two
.good:
    pop     rbx
    clc
    ret
.no:
    pop     rbx
    stc
    ret

kr_state:
    cmp     [enc_state], edx
    je      .out
    mov     [enc_state], edx
    mov     al, 15
    sub     al, dl
    jmp     out_byte
.out:
    ret
