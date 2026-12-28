; src/msgfmt.asm -- msgfmt(1): compile a .po file into a binary .mo catalog.
; Usage: msgfmt [-cf] [-o OUTPUT] [INPUT.po]
;
;   -c  accepted, but nothing more is checked
;   -f  use fuzzy translations too
;   -o  the catalog, messages.mo if it is not given; "-" is standard output
;
; INPUT is read from the named file, or standard input. The catalog is little
; endian, with the original strings sorted, so that a gettext runtime can
; search it. No hash table is written; it is optional.
;
; Handles strings in several parts, escape sequences, contexts and plural
; forms. Entries without a translation are left out, and so are fuzzy ones
; except for the header, as GNU msgfmt does.

    %include "include/sysdefs.inc"

    %define PROG "msgfmt"

    %include "include/util.inc"
    %include "include/permute.inc"
    %include "include/slurp.inc"
    %include "include/msort.inc"

    %define EN_ID 0                     ;the original: address and length
    %define EN_ID_LEN 8
    %define EN_STR 16
    %define EN_STR_LEN 24
    %define EN_SIZE 32

; what the strings that are being read belong to
    %define IN_NOTHING 0
    %define IN_CONTEXT 1
    %define IN_ID 2
    %define IN_STR 3

section .bss
    in_name     resq 1
    out_name    resq 1
    entries     resq 1
    ncount      resq 1
    sorted      resq 1
    offset      resq 1
    state       resb 1
    fuzzy       resb 1                  ;1 when a comment said so
    opt_f       resb 1

section .rodata
    optstring   db "cfo:", 0
    default_out db "messages.mo", 0
    dash        db "-", 0
    w_msgctxt   db "msgctxt", 0
    w_msgid     db "msgid", 0
    w_plural    db "msgid_plural", 0
    w_msgstr    db "msgstr", 0
    escapes     db "n", 10, "t", 9, "r", 13, "f", 12, "b", 8, "a", 7, "v", 11
    escapes_n   equ ($ - escapes) / 2

section .text
global _start

_start:
    args_init
    mov     qword [out_name], default_out
.options:
    mov     rdi, optstring
    call    getopt_any
    test    al, al
    jz      .parsed
    cmp     al, 'c'
    je      .options
    cmp     al, 'f'
    je      .f
    cmp     al, 'o'
    jne     .usage
    mov     rax, [opt_arg]
    mov     [out_name], rax
    jmp     .options
.f:
    mov     byte [opt_f], 1
    jmp     .options
.parsed:
    call    next_arg
    test    rax, rax
    jnz     .named
    mov     rax, dash
.named:
    mov     [in_name], rax
    call    next_arg
    test    rax, rax
    jnz     .usage
    mov     rdi, [in_name]
    call    open_in
    jc      .failed
    mov     rdi, rax
    call    slurp
    mov     r12, rax                    ;cursor
    lea     r15, [rax + rdx]            ;end
    mov     byte [r15], 0
    mov     rax, [slurp_err]
    test    rax, rax
    jz      .read
    mov     rdi, [in_name]
    call    warn_errno
.failed:
    finish  1
.read:
    mov     rbx, rdx
; a string takes at least the room here that it does there: it has quotes, and
; a word in front
    lea     rdi, [rbx + 16]
    call    xalloc
    mov     r13, rax                    ;where strings go
    lea     rdi, [rbx * 4 + EN_SIZE]    ;an entry has more than 8 bytes
    call    xalloc
    mov     [entries], rax
    mov     r14, rax                    ;current entry

.line:
    cmp     r12, r15
    jae     .eof
    mov     rsi, r12
    call    skip_blank
    mov     al, [rsi]
    cmp     al, '#'
    je      .comment
    cmp     al, '"'
    je      .string
    cmp     al, 10
    je      .nextline
    cmp     al, 13
    je      .nextline
    cmp     rsi, r15
    jae     .nextline
    mov     rdi, w_msgctxt
    call    word_is
    je      .context
    mov     rdi, w_plural
    call    word_is
    je      .plural
    mov     rdi, w_msgid
    call    word_is
    je      .id
    mov     rdi, w_msgstr
    call    word_is
    je      .str
    jmp     .syntax

.comment:
    cmp     byte [rsi + 1], ','
    jne     .nextline
.flag:
    inc     rsi
    mov     al, [rsi]
    cmp     al, 10
    je      .nextline
    cmp     rsi, r15
    jae     .nextline
    cmp     dword [rsi], 'fuzz'
    jne     .flag
    cmp     byte [rsi + 4], 'y'
    jne     .flag
    call    end_entry                   ;the flag is for the next one
    mov     byte [fuzzy], 1
    jmp     .nextline

.context:
    call    end_entry
    mov     [r14 + EN_ID], r13
    mov     byte [state], IN_CONTEXT
    jmp     .strings
.id:
    cmp     byte [state], IN_CONTEXT
    je      .after_context
    call    end_entry
    mov     [r14 + EN_ID], r13
    jmp     .in_id
.after_context:
    mov     byte [r13], 4
    inc     r13
.in_id:
    mov     byte [state], IN_ID
    jmp     .strings
.plural:
    cmp     byte [state], IN_ID
    jne     .syntax
    mov     byte [r13], 0
    inc     r13
    jmp     .strings
.str:
    mov     byte [r13], 0               ;ends the original or the form before
    inc     r13
    cmp     byte [state], IN_STR
    je      .index
    cmp     byte [state], IN_ID
    jne     .syntax
    mov     rax, r13
    dec     rax
    sub     rax, [r14 + EN_ID]
    mov     [r14 + EN_ID_LEN], rax
    mov     [r14 + EN_STR], r13
    mov     byte [state], IN_STR
.index:                                 ;[N]; they come in order
    call    skip_blank
    cmp     byte [rsi], '['
    jne     .strings
.bracket:
    inc     rsi
    mov     al, [rsi]
    cmp     al, 10
    je      .syntax
    cmp     rsi, r15
    jae     .syntax
    cmp     al, ']'
    jne     .bracket
    inc     rsi
.strings:                               ;the rest of the line
    call    skip_blank
    cmp     byte [rsi], '"'
    jne     .nextline
.string:
    cmp     byte [state], IN_NOTHING
    je      .syntax
    call    unquote
    jc      .syntax
    jmp     .strings
.nextline:
    mov     r12, rsi
.newline:
    cmp     r12, r15
    jae     .line
    inc     r12
    cmp     byte [r12 - 1], 10
    jne     .newline
    jmp     .line
.syntax:
    die     1, "syntax error in the input"
.usage:
    usage   1, "msgfmt [-cf] [-o OUTPUT] [INPUT.po]"

.eof:
    call    end_entry
    mov     rbx, [ncount]
    lea     rdi, [rbx * 8]
    call    xalloc
    mov     rdi, rax
    mov     rdx, [entries]
    xor     ecx, ecx
.index_entries:
    cmp     rcx, rbx
    jae     .sort
    mov     [rdi + rcx*8], rdx
    add     rdx, EN_SIZE
    inc     rcx
    jmp     .index_entries
.sort:
    mov     rsi, rbx
    mov     rdx, compare
    call    msort
    mov     [sorted], rax
    mov     ebp, 1
.unique:
    cmp     rbp, rbx
    jae     .write
    mov     rax, [sorted]
    mov     rdi, [rax + rbp*8 - 8]
    mov     rsi, [rax + rbp*8]
    call    compare
    je      .duplicate
    inc     rbp
    jmp     .unique
.duplicate:
    die     1, "a message is defined twice"

.write:
    mov     rdi, [out_name]
    mov     rsi, dash
    call    streq
    je      .opened
    mov     eax, SYS_OPEN
    mov     rdi, [out_name]
    mov     esi, O_WRONLY | O_CREAT | O_TRUNC
    mov     edx, 0o666
    syscall
    test    rax, rax
    js      .badout
    mov     rdi, rax
    mov     eax, SYS_DUP2
    mov     esi, STDOUT_FILENO
    syscall
.opened:
    mov     eax, 0x950412de
    call    put32
    xor     eax, eax                    ;revision
    call    put32
    mov     eax, ebx
    call    put32
    mov     eax, 28                     ;the table of the originals
    call    put32
    lea     eax, [28 + rbx*8]           ;and that of the translations
    call    put32
    xor     eax, eax                    ;a hash table of no entries
    call    put32
    mov     eax, ebx
    shl     eax, 4
    add     eax, 28
    mov     [offset], rax
    call    put32
    mov     r12d, EN_ID
    call    put_table
    mov     r12d, EN_STR
    call    put_table
    mov     r12d, EN_ID
    call    put_strings
    mov     r12d, EN_STR
    call    put_strings
    finish  0
.badout:
    mov     rdi, [out_name]
    call    warn_errno
    finish  1

; skip_blank: rsi = after spaces and tabs
skip_blank:
    cmp     byte [rsi], ' '
    je      .next
    cmp     byte [rsi], 9
    jne     .out
.next:
    inc     rsi
    jmp     skip_blank
.out:
    ret

; word_is: ZF set, and rsi after it, when the word rdi is at rsi
word_is:
    mov     rcx, rsi
.byte:
    mov     al, [rdi]
    test    al, al
    jz      .ended
    cmp     al, [rcx]
    jne     .out
    inc     rdi
    inc     rcx
    jmp     .byte
.ended:                                 ;msgid is also how msgid_plural begins
    mov     al, [rcx]
    cmp     al, '_'
    je      .no
    mov     rsi, rcx
    cmp     al, al
.out:
    ret
.no:
    cmp     al, 0
    ret

; end_entry: the current entry is complete; keep it if it is to be used
end_entry:
    cmp     byte [state], IN_NOTHING
    je      .out
    cmp     byte [state], IN_STR
    jne     _start.syntax
    mov     byte [state], IN_NOTHING
    mov     rax, r13
    sub     rax, [r14 + EN_STR]
    mov     [r14 + EN_STR_LEN], rax
    mov     byte [r13], 0
    inc     r13
    mov     rcx, [r14 + EN_STR]
    cmp     byte [rcx], 0               ;not translated
    je      .drop
    cmp     byte [fuzzy], 0
    je      .keep
    cmp     byte [opt_f], 0
    jne     .keep
    cmp     qword [r14 + EN_ID_LEN], 0
    jne     .drop
.keep:
    add     r14, EN_SIZE
    inc     qword [ncount]
.drop:
    mov     byte [fuzzy], 0
.out:
    ret

; unquote: add the string that begins at rsi to r13; rsi = after it. CF set
; when it does not end on the line.
unquote:
    inc     rsi
.byte:
    cmp     rsi, r15
    jae     .bad
    mov     al, [rsi]
    inc     rsi
    cmp     al, '"'
    je      .out
    cmp     al, 10
    je      .bad
    cmp     al, '\'
    je      .escape
.store:
    mov     [r13], al
    inc     r13
    jmp     .byte
.escape:
    cmp     rsi, r15
    jae     .bad
    mov     al, [rsi]
    inc     rsi
    cmp     al, 10
    je      .bad
    xor     ecx, ecx
.known:
    cmp     al, [escapes + rcx*2]
    je      .found
    inc     ecx
    cmp     ecx, escapes_n
    jb      .known
    cmp     al, 'x'
    je      .hex
    lea     ecx, [rax - '0']
    cmp     cl, 7
    ja      .store                      ;a quote, a backslash
    movzx   edx, cl
    mov     edi, 2                      ;up to two more octal digits
.octal:
    movzx   ecx, byte [rsi]
    sub     ecx, '0'
    cmp     ecx, 7
    ja      .octal_end
    inc     rsi
    lea     edx, [rcx + rdx*8]
    dec     edi
    jnz     .octal
.octal_end:
    mov     al, dl
    jmp     .store
.found:
    mov     al, [escapes + rcx*2 + 1]
    jmp     .store
.hex:
    xor     edx, edx
.hexdigit:
    movzx   ecx, byte [rsi]
    sub     ecx, '0'
    cmp     ecx, 9
    jbe     .hexadd
    or      ecx, 0x20
    sub     ecx, 'a' - '0' - 10
    cmp     ecx, 10
    jb      .octal_end
    cmp     ecx, 15
    ja      .octal_end
.hexadd:
    inc     rsi
    shl     edx, 4
    add     edx, ecx
    jmp     .hexdigit
.bad:
    stc
    ret
.out:
    clc
    ret

; compare: the originals of entries rdi and rsi, as strcmp does
compare:
    mov     rdi, [rdi + EN_ID]
    mov     rsi, [rsi + EN_ID]
.byte:
    mov     al, [rdi]
    cmp     al, [rsi]
    jne     .out
    inc     rdi
    inc     rsi
    test    al, al
    jnz     .byte
.out:
    ret

; put_table: for each entry the length and the offset of the string at r12
put_table:
    xor     ebp, ebp
.entry:
    cmp     rbp, rbx
    jae     .out
    mov     rax, [sorted]
    mov     rdx, [rax + rbp*8]
    mov     rax, [rdx + r12 + 8]
    push    rax
    call    put32
    mov     rax, [offset]
    call    put32
    pop     rax
    inc     rax
    add     [offset], rax
    inc     rbp
    jmp     .entry
.out:
    ret

; put_strings: the string at r12 of each entry, with a NUL
put_strings:
    xor     ebp, ebp
.entry:
    cmp     rbp, rbx
    jae     .out
    mov     rax, [sorted]
    mov     rax, [rax + rbp*8]
    mov     rsi, [rax + r12]
    mov     rdx, [rax + r12 + 8]
    inc     rdx
    call    out_buf
    inc     rbp
    jmp     .entry
.out:
    ret

; put32: write eax, little endian
put32:
    push    rax
    mov     rsi, rsp
    mov     edx, 4
    call    out_buf
    pop     rax
    ret
