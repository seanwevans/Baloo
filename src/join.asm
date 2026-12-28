; src/join.asm -- join(1): join the lines of two files on a common field.
; Usage: join [-iz] [-1 N] [-2 N] [-j N] [-t CHAR] [-a FILENO] [-v FILENO]
;             [-e TEXT] [-o LIST] FILE1 FILE2        ("-" = stdin)
;   -1, -2  the field to join on in FILE1 or FILE2 (default 1), -j in both
;   -t      what separates fields, otherwise runs of blanks
;   -a      also print the lines of file 1 or 2 that match none; -v only those
;   -e      stands in for empty or missing fields
;   -o      the fields to print: FILENO.FIELD, or 0 for the join field
;   -i      ignore case
;   -z      lines end in NUL instead of newline
;
; Both files have to be sorted on the join field, bytewise. Input that turns
; out not to be is reported once per file, and the exit status is then 1.

    %include "include/sysdefs.inc"

    %define PROG "join"

    %include "include/util.inc"

; a line
    %define L_TEXT 0                    ;0 for none
    %define L_LEN 8
    %define L_KEY 16
    %define L_KEYLEN 24
    %define L_SIZE 32
; a file, which starts with its current line
    %define F_NEXT 32                   ;start of the line after
    %define F_END 40
    %define F_FIELD 48                  ;index of the join field
    %define F_NAME 56
    %define F_NUMBER 64
    %define F_BAD 72                    ;disorder reported
    %define F_ONLY 73                   ;print its lines without a match
    %define F_SIZE 80

    %define OUTPUTS_CAP 4096

section .bss
    file1       resb F_SIZE
    file2       resb F_SIZE
    group       resb L_SIZE             ;a line of file 2 with the same key
    group_next  resq 1                  ;where that line and the next start
    group_first resq 1
    outputs     resq OUTPUTS_CAP * 2    ;-o: file (0 to 2) and field index
    output_count resq 1
    filler      resq 1
    separator   resb 1
    has_sep     resb 1
    opt_i       resb 1
    opt_v       resb 1
    unpaired    resb 1                  ;seen a line without a match
    not_first   resb 1
    status      resb 1

section .data
    delim       db 10

section .rodata
    optstring   db "1:2:a:e:ij:o:t:v:z", 0
    empty       db 0
    prefix      db "join: ", 0
    m_order     db ": not in sorted order", 10, 0

section .text
global _start

_start:
    args_init
    mov     qword [file1 + F_NUMBER], 1
    mov     qword [file2 + F_NUMBER], 2
    mov     qword [filler], empty
    mov     byte [separator], ' '
.options:
    mov     rdi, optstring
    call    getopt
    test    al, al
    jz      .parsed
    mov     rdi, [opt_arg]
    cmp     al, '1'
    je      .field
    cmp     al, '2'
    je      .field
    cmp     al, 'j'
    je      .field
    cmp     al, 'a'
    je      .only
    cmp     al, 'v'
    je      .only
    cmp     al, 'e'
    je      .filler
    cmp     al, 'i'
    je      .case
    cmp     al, 'o'
    je      .outputs
    cmp     al, 't'
    je      .separator
    cmp     al, 'z'
    jne     .usage
    mov     byte [delim], 0
    jmp     .options
.field:
    push    rax
    call    parse_uint
    pop     rcx
    jc      .badfield
    dec     rax
    js      .badfield
    cmp     cl, '2'
    je      .field2
    mov     [file1 + F_FIELD], rax
    cmp     cl, '1'
    je      .options
.field2:
    mov     [file2 + F_FIELD], rax
    jmp     .options
.only:
    cmp     al, 'v'
    sete    al
    or      [opt_v], al
    cmp     word [rdi], '1'
    je      .only1
    cmp     word [rdi], '2'
    jne     .badfile
    mov     byte [file2 + F_ONLY], 1
    jmp     .options
.only1:
    mov     byte [file1 + F_ONLY], 1
    jmp     .options
.filler:
    mov     [filler], rdi
    jmp     .options
.case:
    mov     byte [opt_i], 1
    jmp     .options
.outputs:
    call    add_outputs
    jc      .badlist
    jmp     .options
.separator:
    mov     al, [rdi]
    test    al, al
    jnz     .char
    mov     al, [delim]                 ;-t '': the whole line is one field
    jmp     .set
.char:
    cmp     byte [rdi + 1], 0
    jne     .badsep
.set:
    mov     [separator], al
    mov     byte [has_sep], 1
    jmp     .options

.parsed:
    call    next_arg
    mov     [file1 + F_NAME], rax
    test    rax, rax
    jz      .usage
    call    next_arg
    mov     [file2 + F_NAME], rax
    test    rax, rax
    jz      .usage
    call    next_arg
    test    rax, rax
    jnz     .usage
    mov     r12, file1
    mov     r13, file2
    mov     rbx, r12
    call    load
    mov     rbx, r13
    call    load
.compare:
    cmp     qword [r12 + L_TEXT], 0
    je      .rest2
    cmp     qword [r13 + L_TEXT], 0
    je      .less
    mov     rsi, r12
    mov     rdi, r13
    call    compare
    jb      .less
    ja      .greater
    call    join_group
    jmp     .compare
.rest2:
    cmp     qword [r13 + L_TEXT], 0
    je      .done
.greater:
    mov     rbx, r13
    jmp     .alone
.less:
    mov     rbx, r12
.alone:
    mov     byte [unpaired], 1
    cmp     byte [rbx + F_ONLY], 0
    je      .skip
    mov     rsi, rbx
    xor     edi, edi
    cmp     rbx, r12
    je      .print
    xchg    rsi, rdi
.print:
    call    print_pair
.skip:
    call    advance
    jmp     .compare
.done:
    movzx   edi, byte [status]
    jmp     finish_rdi
.badfield:
    die     1, "invalid field number"
.badfile:
    die     1, "invalid file number"
.badlist:
    die     1, "invalid field list"
.badsep:
    die     1, "the separator has to be a single character"
.usage:
    usage   1, "join [-iz] [-1 N] [-2 N] [-j N] [-t CHAR] [-a N] [-v N] [-e TEXT] [-o LIST] FILE1 FILE2"

; add_outputs: parse the -o list rdi. CF set when it is malformed.
add_outputs:
.item:
    cmp     qword [output_count], OUTPUTS_CAP
    jae     .bad
    movzx   edx, byte [rdi]
    sub     edx, '0'
    cmp     edx, 2
    ja      .bad
    inc     rdi
    xor     eax, eax
    test    edx, edx
    jz      .add
    cmp     byte [rdi], '.'
    jne     .bad
.digit:
    inc     rdi
    movzx   ecx, byte [rdi]
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .number
    imul    rax, 10
    add     rax, rcx
    bt      rax, 58                     ;far more fields than there can be
    jnc     .digit
    jmp     .bad
.number:
    dec     rax                         ;fields count from 1
    js      .bad
.add:
    mov     rcx, [output_count]
    inc     qword [output_count]
    shl     rcx, 4
    mov     [outputs + rcx], rdx
    mov     [outputs + rcx + 8], rax
    mov     al, [rdi]
    inc     rdi
    cmp     al, ','
    je      .item
    cmp     al, ' '
    je      .item
    cmp     al, 9
    je      .item
    test    al, al
    jnz     .bad
    ret
.bad:
    stc
    ret

; load: read the file rbx names, up to its first line
load:
    mov     rdi, [rbx + F_NAME]
    call    open_in
    jc      .failed
    push    rax
    mov     rdi, rax
    mov     qword [slurp_ptr], 0
    call    slurp
    mov     [rbx + F_NEXT], rax
    add     rdx, rax
    mov     [rbx + F_END], rdx
    pop     rdi
    call    close_in
    mov     rax, [slurp_err]
    test    rax, rax
    js      .unreadable
    mov     rsi, rbx
    mov     rdi, [rbx + F_NEXT]
    call    line_at
    mov     [rbx + F_NEXT], rax
    ret
.unreadable:
    mov     rdi, [rbx + F_NAME]
    call    warn_errno
.failed:
    finish  1

; line_at: set the line rsi to the one at rdi in file rbx -> rax = the start
; of the one after
line_at:
    push    r12
    mov     r12, rsi
    mov     rcx, [rbx + F_END]
    sub     rcx, rdi
    mov     rax, rdi
    mov     qword [r12 + L_TEXT], 0
    jz      .out
    mov     [r12 + L_TEXT], rdi
    mov     al, [delim]
    repne   scasb
    push    rdi
    jne     .unended
    dec     rdi
.unended:
    sub     rdi, [r12 + L_TEXT]
    mov     [r12 + L_LEN], rdi
    mov     rdi, r12
    mov     rcx, [rbx + F_FIELD]
    call    find_field
    mov     [r12 + L_KEY], rsi
    mov     [r12 + L_KEYLEN], rdx
    pop     rax
.out:
    pop     r12
    ret

; advance: move file rbx to its next line, and look whether that sorts before
; the last one
advance:
    push    qword [rbx + L_KEYLEN]      ;a line on the stack
    push    qword [rbx + L_KEY]
    push    qword [rbx + L_LEN]
    push    qword [rbx + L_TEXT]
    mov     rsi, rbx
    mov     rdi, [rbx + F_NEXT]
    call    line_at
    mov     [rbx + F_NEXT], rax
    cmp     qword [rbx + L_TEXT], 0
    je      .out
    cmp     byte [unpaired], 0          ;files that match need no order
    je      .out
    cmp     byte [rbx + F_BAD], 0
    jne     .out
    mov     rsi, rsp
    mov     rdi, rbx
    call    compare
    jbe     .out
    mov     byte [rbx + F_BAD], 1
    mov     byte [status], 1
    call    out_flush
    mov     rsi, prefix
    call    err_str
    mov     rsi, [rbx + F_NAME]
    call    err_str
    mov     rsi, m_order
    call    err_str
.out:
    add     rsp, L_SIZE
    ret

; compare: the keys of lines rsi and rdi; flags as after an unsigned cmp
compare:
    mov     r8, [rsi + L_KEYLEN]
    mov     r9, [rdi + L_KEYLEN]
    mov     rsi, [rsi + L_KEY]
    mov     rdi, [rdi + L_KEY]
    mov     rcx, r8
    cmp     rcx, r9
    cmova   rcx, r9
    cmp     byte [opt_i], 0
    jne     .fold
    cmp     eax, eax                    ;equal, for a length of 0
    repe    cmpsb
    jne     .out
    cmp     r8, r9
.out:
    ret
.fold:
    test    rcx, rcx
    jz      .lengths
    movzx   eax, byte [rsi]
    call    upper
    mov     edx, eax
    movzx   eax, byte [rdi]
    call    upper
    inc     rsi
    inc     rdi
    dec     rcx
    cmp     edx, eax
    je      .fold
    ret
.lengths:
    cmp     r8, r9
    ret

upper:
    lea     r10d, [rax - 'a']
    cmp     r10d, 25
    ja      .out
    sub     eax, 32
.out:
    ret

; join_group: the lines r12 and r13 match. Join every line of file 1 with that
; key to every one of file 2, and leave both files after them.
join_group:
    push    r14
    mov     rax, [r13 + F_NEXT]
    mov     [group_first], rax
.line1:
    cmp     byte [opt_v], 0
    jne     .next1
    mov     rsi, r12
    mov     rdi, r13
    call    print_pair
    mov     rdi, [group_first]
.line2:
    mov     rbx, r13
    mov     rsi, group
    call    line_at
    mov     [group_next], rax
    cmp     qword [group + L_TEXT], 0
    je      .next1
    mov     rsi, r13
    mov     rdi, group
    call    compare
    jne     .next1
    mov     rsi, r12
    mov     rdi, group
    call    print_pair
    mov     rdi, [group_next]
    jmp     .line2
.next1:
    mov     rbx, r12
    call    advance
    cmp     qword [r12 + L_TEXT], 0
    je      .skip2
    mov     rsi, r12
    mov     rdi, r13
    call    compare
    je      .line1
.skip2:                                 ;now past the group in file 2
    sub     rsp, L_SIZE
    mov     rsi, r13
    mov     rdi, rsp
    mov     ecx, L_SIZE / 8
    rep     movsq
    mov     rbx, r13
.member:
    call    advance
    cmp     qword [r13 + L_TEXT], 0
    je      .out
    mov     rsi, rsp
    mov     rdi, r13
    call    compare
    je      .member
.out:
    add     rsp, L_SIZE
    pop     r14
    ret

; print_pair: rsi, rdi = lines of file 1 and 2, one of which can be 0
print_pair:
    push    rbx
    push    r12
    push    r13
    push    r14
    mov     r12, rsi
    mov     r13, rdi
    mov     byte [not_first], 0
    cmp     qword [output_count], 0
    jne     .listed
    call    put_key
    mov     rbx, r12
    mov     r14, [file1 + F_FIELD]
    call    put_others
    mov     rbx, r13
    mov     r14, [file2 + F_FIELD]
    call    put_others
    jmp     .end
.listed:
    xor     r14d, r14d
    mov     rbx, outputs
.output:
    mov     rax, [rbx]
    test    rax, rax
    jnz     .field
    call    put_key
    jmp     .next
.field:
    mov     rdi, r12
    cmp     eax, 1
    je      .side
    mov     rdi, r13
.side:
    mov     rcx, [rbx + 8]
    call    find_field
    call    put_field
.next:
    add     rbx, 16
    inc     r14
    cmp     r14, [output_count]
    jb      .output
.end:
    mov     al, [delim]
    call    out_byte
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; put_key: print the join field of the pair r12, r13
put_key:
    mov     rax, r12
    test    rax, rax
    cmovz   rax, r13
    mov     rsi, [rax + L_KEY]
    mov     rdx, [rax + L_KEYLEN]
; put_field: print the field rsi, rdx, after a separator if it is not the first
put_field:
    push    rsi
    push    rdx
    cmp     byte [not_first], 0
    je      .text
    mov     al, [separator]
    call    out_byte
.text:
    mov     byte [not_first], 1
    pop     rdx
    pop     rsi
    test    rdx, rdx
    jnz     out_buf
    mov     rsi, [filler]
    jmp     out_str

; put_others: print the fields of line rbx (if not 0) except number r14
put_others:
    test    rbx, rbx
    jz      .out
    mov     rdi, rbx
    call    first_field
.field:
    call    next_field
    jc      .out
    dec     r14
    cmp     r14, -1
    je      .field
    push    r8
    push    r9
    call    put_field
    pop     r9
    pop     r8
    jmp     .field
.out:
    ret

; find_field: field number rcx, from 0, of the line rdi (or 0) -> rsi, rdx,
; empty when there is none
find_field:
    test    rdi, rdi
    jz      .none
    call    first_field
.next:
    call    next_field
    jc      .none
    sub     rcx, 1
    jae     .next
    ret
.none:
    xor     edx, edx
    ret

; first_field: set r8 and r9 so that next_field starts on the line rdi
first_field:
    mov     r8, [rdi + L_TEXT]
    mov     r9, [rdi + L_LEN]
    add     r9, r8
    cmp     r8, r9
    jne     .out
    xor     r8d, r8d
.out:
    ret

; next_field: r8 = position or 0 at the end, r9 = end of the line -> rsi, rdx
; = field, r8 moved on. CF set when there is none. Preserves rcx.
next_field:
    test    r8, r8
    jz      .none
    cmp     byte [has_sep], 0
    je      .blanks
    mov     rsi, r8
    mov     al, [separator]
.char:
    cmp     r8, r9
    jae     .last
    inc     r8
    cmp     al, [r8 - 1]
    jne     .char
    lea     rdx, [r8 - 1]
    sub     rdx, rsi
    clc
    ret
.last:
    mov     rdx, r9
    sub     rdx, rsi
    xor     r8d, r8d
    ret
.blanks:
    cmp     r8, r9
    jae     .none
    mov     al, [r8]
    cmp     al, ' '
    je      .blank
    cmp     al, 9
    jne     .start
.blank:
    inc     r8
    jmp     .blanks
.start:
    mov     rsi, r8
.word:
    inc     r8
    cmp     r8, r9
    jae     .ended
    mov     al, [r8]
    cmp     al, ' '
    je      .ended
    cmp     al, 9
    jne     .word
.ended:
    mov     rdx, r8
    sub     rdx, rsi
    clc
    ret
.none:
    stc
    ret
