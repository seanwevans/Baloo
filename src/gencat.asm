; src/gencat.asm -- gencat(1): make a message catalog for catopen(3).
; Usage: gencat CATFILE [MSGFILE...]
;
; Without MSGFILE, or for "-", the source is standard input. When CATFILE
; exists its messages are kept, except where a source replaces or deletes them;
; "-" writes to standard output. Nothing is written when a source has errors.
;
; Catalogs are in the format glibc reads on this machine: a header, a hash
; table in native byte order, the same table byte-swapped, then the strings.

    %include "include/sysdefs.inc"

    %define PROG "gencat"

    %include "include/util.inc"

    %define MAGIC 0x960408DE
    %define HEADER 12
    %define ENTRIES_CAP (1 << 20)
    %define E_SET 0
    %define E_NUM 8
    %define E_TEXT 16
    %define E_LEN 24
    %define E_FRESH 32                  ;came from a source, not the old catalog
    %define E_SIZE 40

section .bss
    entries     resq 1                  ;sorted by set, then number
    count       resq 1
    catalog     resq 1                  ;CATFILE
    source      resq 1                  ;name of the current MSGFILE
    line_no     resq 1
    set         resq 1
    size        resq 1                  ;hash table: slots per plane...
    depth       resq 1                  ;...and planes
    table       resq 1
    chains      resq 1
    quote       resb 1
    status      resb 1

section .rodata
    dash        db "-", 0
    w_set       db "set"
    w_delset    db "delset"
    w_quote     db "quote"
    prefix      db "gencat: ", 0
    colon       db ": ", 0
    m_directive db "unknown directive", 10, 0
    m_line      db "malformed line", 10, 0
    m_number    db "invalid number", 10, 0
    m_dup       db "duplicate message number", 10, 0
    m_quote     db "unterminated message", 10, 0

section .text
global _start

_start:
    args_init
    call    next_arg
    test    rax, rax
    jz      .usage
    mov     [catalog], rax
    mov     rdi, ENTRIES_CAP * E_SIZE
    call    xalloc
    mov     [entries], rax
    call    load_catalog
    call    next_arg
    test    rax, rax
    jnz     .source
    mov     rax, dash
.source:
    mov     [source], rax
    mov     rdi, rax
    call    open_in
    jc      .failed
    mov     rbx, rax
    mov     rdi, rax
    mov     qword [slurp_ptr], 0        ;the texts stay in this buffer
    call    slurp
    mov     r12, rax
    mov     r13, rdx
    mov     rax, [slurp_err]
    test    rax, rax
    js      .unreadable
    mov     rdi, rbx
    call    close_in
    mov     rsi, r12
    mov     rdx, r13
    call    parse_source
.next:
    call    next_arg
    test    rax, rax
    jnz     .source
    cmp     byte [status], 0
    jne     .bad
    call    build_table
    call    write_catalog
    finish  0
.unreadable:
    mov     rdi, [source]
    call    warn_errno
.failed:
    mov     byte [status], 1
    jmp     .next
.bad:
    finish  1
.usage:
    usage   1, "gencat CATFILE [MSGFILE...]"

; load_catalog: add the messages of an existing CATFILE
load_catalog:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    mov     rdi, [catalog]
    cmp     word [rdi], '-'
    je      .out
    mov     eax, SYS_OPEN
    xor     esi, esi
    xor     edx, edx
    syscall
    cmp     rax, -ENOENT
    je      .out
    test    rax, rax
    js      .error
    mov     rbx, rax
    mov     rdi, rax
    call    slurp
    mov     r12, rax
    mov     r13, rdx
    mov     rdi, rbx
    call    close_in
    mov     rax, [slurp_err]
    test    rax, rax
    js      .error
    test    r13, r13
    jz      .out
    cmp     r13, HEADER
    jb      .invalid
    mov     eax, MAGIC
    cmp     [r12], eax
    jne     .invalid
    mov     eax, [r12 + 4]
    mov     ecx, [r12 + 8]
    imul    rax, rcx                    ;entries; cannot overflow
    mov     rcx, r13
    shr     rcx, 2
    cmp     rax, rcx
    ja      .invalid
    lea     r14, [rax + rax*2]          ;words in the table
    lea     rcx, [r14*8 + HEADER]
    cmp     rcx, r13
    ja      .invalid
    lea     r15, [r12 + rcx]            ;strings
    add     r13, r12                    ;end
    add     r12, HEADER
    lea     r14, [r12 + r14*4]          ;end of the first table
.entry:
    cmp     r12, r14
    jae     .out
    mov     edi, [r12]
    test    edi, edi
    jz      .skip
    dec     edi
    mov     edx, [r12 + 8]
    add     rdx, r15
    xor     ecx, ecx
.length:
    lea     rax, [rdx + rcx]
    cmp     rax, r13
    jae     .invalid
    cmp     byte [rax], 0
    je      .add
    inc     rcx
    jmp     .length
.add:
    mov     esi, [r12 + 4]
    xor     r8d, r8d
    call    add_entry
.skip:
    add     r12, 12
    jmp     .entry
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret
.error:
    mov     rdi, [catalog]
    call    warn_errno
    finish  1
.invalid:
    die     1, "the output file exists and is not a message catalog"

; find_entry: rdi = set, rsi = number -> rax = the first entry not before it,
; ZF set when it is that very one
find_entry:
    mov     rax, [count]
    imul    rax, E_SIZE
    add     rax, [entries]
.back:                                  ;sources are nearly always in order
    cmp     rax, [entries]
    je      .here
    cmp     [rax - E_SIZE + E_SET], rdi
    jb      .here
    ja      .earlier
    cmp     [rax - E_SIZE + E_NUM], rsi
    jb      .here
    je      .same
.earlier:
    sub     rax, E_SIZE
    jmp     .back
.same:
    sub     rax, E_SIZE
    cmp     eax, eax
    ret
.here:
    or      ecx, 1
    ret

; add_entry: rdi = set, rsi = number, rdx, rcx = text, r8 = 1 from a source.
; CF set when a source already defined it.
add_entry:
    push    rcx
    call    find_entry
    pop     rcx
    jne     .insert
    test    r8, [rax + E_FRESH]
    jz      .store
    stc
    ret
.insert:
    cmp     qword [count], ENTRIES_CAP
    jae     .full
    push    rcx
    push    rsi
    push    rdi
    mov     rcx, [count]                ;move the ones after it up
    imul    rcx, E_SIZE
    add     rcx, [entries]
    lea     rsi, [rcx - 8]
    lea     rdi, [rsi + E_SIZE]
    sub     rcx, rax
    shr     rcx, 3
    std
    rep     movsq
    cld
    pop     rdi
    pop     rsi
    pop     rcx
    inc     qword [count]
.store:
    mov     [rax + E_SET], rdi
    mov     [rax + E_NUM], rsi
    mov     [rax + E_TEXT], rdx
    mov     [rax + E_LEN], rcx
    mov     [rax + E_FRESH], r8
    clc
    ret
.full:
    die     1, "too many messages"

; delete_range: remove set rdi from message rsi on, r8 = 1 for that one only
delete_range:
    push    rbx
    push    r12
    mov     r12, r8
    mov     rbx, rdi
    call    find_entry
.entry:
    mov     rdx, [count]
    imul    rdx, E_SIZE
    add     rdx, [entries]              ;end
    cmp     rax, rdx
    jae     .out
    cmp     [rax + E_SET], rbx
    jne     .out
    test    r12, r12
    jz      .remove
    cmp     [rax + E_NUM], rsi
    jne     .out
.remove:
    push    rsi
    mov     rdi, rax
    lea     rsi, [rax + E_SIZE]
    mov     rcx, rdx
    sub     rcx, rsi
    shr     rcx, 3
    rep     movsq
    pop     rsi
    dec     qword [count]
    test    r12, r12
    jz      .entry
.out:
    pop     r12
    pop     rbx
    ret

; complain: rsi = what is wrong with the current line
complain:
    push    rsi
    mov     byte [status], 1
    mov     rsi, prefix
    call    err_str
    mov     rsi, [source]
    call    err_str
    mov     rsi, colon
    call    err_str
    mov     rax, [line_no]
    call    fmt_uint
    mov     eax, SYS_WRITE
    mov     edi, STDERR_FILENO
    syscall
    mov     rsi, colon
    call    err_str
    pop     rsi
    jmp     err_str

; number: rsi = text ending at r13 -> rax, rsi past it. CF set without digits
; or when it does not fit in 31 bits.
number:
    xor     eax, eax
    mov     rdx, rsi
.digit:
    cmp     rsi, r13
    jae     .end
    movzx   ecx, byte [rsi]
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .end
    lea     rax, [rax + rax*4]
    lea     rax, [rcx + rax*2]
    inc     rsi
    cmp     rax, 0x7FFFFFFE
    jbe     .digit
.bad:
    stc
    ret
.end:
    cmp     rsi, rdx
    je      .bad
    clc
    ret

; parse_source: rsi, rdx = the text of a message file. Within, r12 = position,
; r13 = end of the current line, r14 = end of the text.
parse_source:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    mov     r12, rsi
    lea     r14, [rsi + rdx]
    mov     qword [line_no], 0
    mov     qword [set], 1
    mov     byte [quote], 0
.line:
    cmp     r12, r14
    jae     .out
    inc     qword [line_no]
    mov     r15d, 0                     ;continuation lines
    mov     r13, r12
.end:                                   ;a backslash hides a newline after it
    cmp     r13, r14
    jae     .ended
    mov     al, [r13]
    cmp     al, 10
    je      .ended
    inc     r13
    cmp     al, '\'
    jne     .end
    cmp     r13, r14
    jae     .ended
    cmp     byte [r13], 10
    jne     .hidden
    inc     r15d
.hidden:
    inc     r13
    jmp     .end
.ended:
    cmp     r12, r13
    je      .next                       ;an empty line
    cmp     byte [r12], '$'
    je      .directive

    mov     rsi, r12
    movzx   eax, byte [rsi]
    sub     eax, '0'
    cmp     eax, 9
    ja      .malformed
    call    number
    jc      .badnumber
    test    rax, rax
    jz      .badnumber
    mov     rbx, rax
    cmp     rsi, r13
    je      .delete                     ;a number alone deletes the message
    mov     al, [rsi]
    cmp     al, ' '
    je      .message
    cmp     al, 9
    jne     .malformed
.message:
    inc     rsi
    call    unescape
    jc      .unterminated
    mov     rdi, [set]
    mov     rsi, rbx
    mov     r8d, 1
    call    add_entry
    jnc     .next
    mov     rsi, m_dup
    jmp     .report
.delete:
    mov     rdi, [set]
    mov     rsi, rbx
    mov     r8d, 1
    call    delete_range
    jmp     .next

.directive:
    lea     rdi, [r12 + 1]
    cmp     rdi, r13
    je      .next
    cmp     byte [rdi], ' '             ;"$ " starts a comment
    je      .next
    cmp     byte [rdi], 9
    je      .next
    mov     rsi, w_set
    mov     ecx, 3
    call    word_is
    je      .set
    mov     rsi, w_delset
    mov     ecx, 6
    call    word_is
    je      .delset
    mov     rsi, w_quote
    mov     ecx, 5
    call    word_is
    je      .quote
    mov     rsi, m_directive
    jmp     .report
.set:
    call    set_number
    jc      .badnumber
    mov     [set], rax
    jmp     .next
.delset:
    call    set_number
    jc      .badnumber
    mov     rdi, rax
    xor     esi, esi
    xor     r8d, r8d
    call    delete_range
    jmp     .next
.quote:
    mov     byte [quote], 0
    call    skip_blanks
    cmp     rsi, r13
    je      .next
    mov     al, [rsi]
    mov     [quote], al
.next:
    add     [line_no], r15
    lea     r12, [r13 + 1]
    jmp     .line
.unterminated:
    mov     rsi, m_quote
    jmp     .report
.badnumber:
    mov     rsi, m_number
    jmp     .report
.malformed:
    mov     rsi, m_line
.report:
    call    complain
    jmp     .next
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; word_is: ZF set when the word at rdi is the rcx bytes at rsi; then rdi is
; past it
word_is:
    mov     rax, r13
    sub     rax, rdi
    cmp     rax, rcx
    jb      .no
    mov     r8, rdi
    repe    cmpsb
    jne     .other
    cmp     rdi, r13
    je      .yes
    cmp     byte [rdi], ' '
    je      .out
    cmp     byte [rdi], 9
    jne     .other
.out:
    ret
.yes:
    ret
.other:
    mov     rdi, r8
.no:
    or      eax, 1
    ret

; skip_blanks: rdi -> rsi = first non-blank at or after it, at most r13
skip_blanks:
    mov     rsi, rdi
.next:
    cmp     rsi, r13
    jae     .out
    cmp     byte [rsi], ' '
    je      .blank
    cmp     byte [rsi], 9
    jne     .out
.blank:
    inc     rsi
    jmp     .next
.out:
    ret

; set_number: the operand of $set or $delset at rdi -> rax, CF when invalid
set_number:
    call    skip_blanks
    call    number
    jc      .out
    cmp     rax, 1                      ;CF set for 0
.out:
    ret

; unescape: the message at rsi, up to r13, in place -> rdx, rcx = text. CF set
; when it opens with the quote character and does not close.
unescape:
    mov     rdi, rsi
    mov     rdx, rsi                    ;start of the result
    xor     r8d, r8d                    ;closing quote to look for
    movzx   eax, byte [quote]
    test    eax, eax
    jz      .char
    cmp     rsi, r13
    jae     .char
    cmp     al, [rsi]
    jne     .char
    mov     r8d, eax
    inc     rsi
.char:
    cmp     rsi, r13
    jae     .end
    mov     al, [rsi]
    inc     rsi
    test    r8d, r8d
    jz      .unquoted
    cmp     al, r8b
    je      .closed
.unquoted:
    cmp     al, '\'
    jne     .store
    cmp     rsi, r13
    jae     .end
    mov     al, [rsi]
    inc     rsi
    cmp     al, 10                      ;a continued line
    je      .char
    mov     cl, 10
    cmp     al, 'n'
    je      .escaped
    mov     cl, 9
    cmp     al, 't'
    je      .escaped
    mov     cl, 11
    cmp     al, 'v'
    je      .escaped
    mov     cl, 8
    cmp     al, 'b'
    je      .escaped
    mov     cl, 13
    cmp     al, 'r'
    je      .escaped
    mov     cl, 12
    cmp     al, 'f'
    je      .escaped
    movzx   ecx, al
    sub     ecx, '0'
    cmp     ecx, 7
    ja      .store
    mov     r9d, 2                      ;up to two more digits
.octal:
    cmp     rsi, r13
    jae     .escaped
    movzx   eax, byte [rsi]
    sub     eax, '0'
    cmp     eax, 7
    ja      .escaped
    lea     ecx, [rax + rcx*8]
    inc     rsi
    dec     r9d
    jnz     .octal
.escaped:
    mov     al, cl
.store:
    mov     [rdi], al
    inc     rdi
    jmp     .char
.end:
    test    r8d, r8d
    jz      .closed
    stc
    ret
.closed:
    mov     rcx, rdi
    sub     rcx, rdx
    clc
    ret

; build_table: choose the smallest hash table the messages fit in, [size]
; slots and [depth] planes, and fill it with entry numbers + 1
build_table:
    push    rbx
    push    r12
    push    r13
    push    r14
    mov     r12, [count]
    mov     qword [size], 1
    mov     qword [depth], 1
    test    r12, r12
    jz      .allocate
    lea     rdi, [r12*4 + 4]
    call    xalloc
    mov     [chains], rax
    mov     r14, -1                     ;best total so far
    mov     r13d, 1                     ;size to try
.try:
    mov     rdi, [chains]
    mov     rcx, r13
    xor     eax, eax
    rep     stosd
    mov     ebx, 1                      ;depth it needs
    mov     rsi, [entries]
    mov     r8, r12
.message:
    call    slot
    mov     rdi, [chains]
    inc     dword [rdi + rdx*4]
    mov     eax, [rdi + rdx*4]
    cmp     rax, rbx
    jbe     .shallow
    mov     rbx, rax
    imul    rax, r13
    cmp     rax, r14
    ja      .worse
.shallow:
    add     rsi, E_SIZE
    dec     r8
    jnz     .message
    mov     rax, rbx
    imul    rax, r13
    cmp     rax, r14
    ja      .worse
    mov     r14, rax
    mov     [size], r13
    mov     [depth], rbx
.worse:
    inc     r13
    cmp     r13, r14
    ja      .allocate
    cmp     r13, r12
    jbe     .try
.allocate:
    mov     rdi, [size]
    imul    rdi, [depth]
    shl     rdi, 3
    call    xalloc
    mov     [table], rax
    mov     r13, [size]
    mov     rsi, [entries]
    mov     r8d, 1
.fill:
    cmp     r8, r12
    ja      .out
    call    slot
    mov     rdi, [table]
.plane:
    cmp     qword [rdi + rdx*8], 0
    je      .free
    add     rdx, r13
    jmp     .plane
.free:
    mov     [rdi + rdx*8], r8
    add     rsi, E_SIZE
    inc     r8
    jmp     .fill
.out:
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; slot: entry rsi, table size r13 -> rdx
slot:
    mov     rax, [rsi + E_SET]
    inc     rax                         ;sets are stored one up, 0 is unused
    mul     qword [rsi + E_NUM]
    div     r13
    ret

; write_catalog: write everything to CATFILE
write_catalog:
    push    rbx
    push    r12
    push    r13
    push    r14
    mov     rdi, [catalog]
    cmp     word [rdi], '-'
    je      .opened
    mov     eax, SYS_OPEN
    mov     esi, O_WRONLY | O_CREAT | O_TRUNC
    mov     edx, 0o666
    syscall
    test    rax, rax
    js      .error
    mov     rdi, rax
    mov     eax, SYS_DUP2
    mov     esi, STDOUT_FILENO
    syscall
.opened:
    mov     eax, MAGIC
    call    out_word
    mov     eax, [size]
    call    out_word
    mov     eax, [depth]
    call    out_word

    mov     rsi, [entries]              ;turn lengths into string offsets
    mov     rcx, [count]
    xor     eax, eax
.offset:
    test    rcx, rcx
    jz      .tables
    mov     [rsi + E_FRESH], rax
    add     rax, [rsi + E_LEN]
    inc     rax
    add     rsi, E_SIZE
    dec     rcx
    jmp     .offset
.tables:
    xor     r14d, r14d                  ;1 for the byte-swapped copy
.table:
    mov     r12, [table]
    mov     r13, [size]
    imul    r13, [depth]
.slot:
    mov     rbx, [r12]
    test    rbx, rbx
    jnz     .used
    call    out_zero
    call    out_zero
    call    out_zero
    jmp     .next
.used:
    dec     rbx
    imul    rbx, E_SIZE
    add     rbx, [entries]
    mov     eax, [rbx + E_SET]
    inc     eax
    call    out_ordered
    mov     eax, [rbx + E_NUM]
    call    out_ordered
    mov     eax, [rbx + E_FRESH]
    call    out_ordered
.next:
    add     r12, 8
    dec     r13
    jnz     .slot
    inc     r14d
    cmp     r14d, 2
    jb      .table

    mov     rbx, [entries]
    mov     r12, [count]
    test    r12, r12
    jz      .out
.string:
    mov     rsi, [rbx + E_TEXT]
    mov     rdx, [rbx + E_LEN]
    call    out_buf
    xor     eax, eax
    call    out_byte
    add     rbx, E_SIZE
    dec     r12
    jnz     .string
.out:
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret
.error:
    mov     rdi, [catalog]
    call    warn_errno
    finish  1

out_zero:
    xor     eax, eax
    jmp     out_word
out_ordered:
    test    r14d, r14d
    jz      out_word
    bswap   eax
; out_word: write eax as it is in memory
out_word:
    push    rax
    mov     rsi, rsp
    mov     edx, 4
    call    out_buf
    pop     rax
    ret
