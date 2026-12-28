; src/m4.asm -- m4(1): a small macro processor.
; Usage: m4 [FILE...]   (no FILE or "-" = stdin)
;
; Handles define, undefine, ifdef and dnl, and replaces the name of a macro by
; its text. Input, names and texts can have any size. Arguments of macros,
; scanning a replacement again, quotes outside of the arguments of these four,
; and the other builtins are not implemented.

    %include "include/sysdefs.inc"

    %define PROG "m4"

    %include "include/util.inc"
    %include "include/slurp.inc"

    %define MACRO_COUNT (1 << 20)

section .bss
    arg1_buf    resq 1                  ;each as large as the file
    arg2_buf    resq 1
    arg3_buf    resq 1
    arg_cap     resq 1
    names       resq MACRO_COUNT        ;length, then the name; 0 when unused
    values      resq MACRO_COUNT        ;length, then the text
    store_next  resq 1                  ;memory for those
    store_left  resq 1
    name_hash   resd MACRO_COUNT
    macros      resq 1
    status      resb 1

section .rodata
    s_dash      db "-", 0
    no_options  db 0

section .text
global _start

_start:
    args_init
    mov     rdi, no_options
    call    getopt
    cmp     al, '?'
    je      .usage
    call    next_arg
    test    rax, rax
    jnz     .file
    mov     rax, s_dash
.file:
    mov     rdi, rax
    call    process_file
    call    next_arg
    test    rax, rax
    jnz     .file
    movzx   edi, byte [status]
    jmp     finish_rdi
.usage:
    usage   1, "m4 [FILE...]"

process_file:
    push    r12
    push    r13
    push    r14
    push    r15
    mov     r12, rdi
    call    open_in
    jc      .failed
    mov     r15, rax
    mov     rdi, rax
    call    slurp
    mov     r13, rax
    lea     r14, [rax + rdx]
    mov     rdi, r15
    call    close_in
    mov     rax, [slurp_err]
    test    rax, rax
    jz      .read
    mov     rdi, r12
    call    warn_errno
    mov     byte [status], 1
.read:
    mov     rax, r14
    sub     rax, r13
    inc     rax
    cmp     rax, [arg_cap]
    jbe     .process
    mov     r12, rax
    mov     [arg_cap], rax
    lea     rdi, [r12 + r12*2]
    call    xalloc
    mov     [arg1_buf], rax
    add     rax, r12
    mov     [arg2_buf], rax
    add     rax, r12
    mov     [arg3_buf], rax
.process:
    call    process_input
    jmp     .out
.failed:
    mov     byte [status], 1
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    ret

process_input:
.loop:
    cmp         r13, r14
    jae         .done
    mov         al, [r13]
    call        is_name_start
    cmp         al, 1
    jne         .literal

    mov         rsi, r13
    call        scan_name
    mov         rdx, rax                ;token length

    cmp         rdx, 6
    jne         .check_undef
    mov         rsi, r13
    mov         rdi, define_word
    mov         rcx, 6
    call        memeq_const
    cmp         rax, 1
    jne         .check_undef
    call        try_parse_define
    cmp         rax, 1
    je          .loop
    jmp         .emit_token

.check_undef:
    cmp         rdx, 8
    jne         .check_ifdef
    mov         rsi, r13
    mov         rdi, undef_word
    mov         rcx, 8
    call        memeq_const
    cmp         rax, 1
    jne         .check_ifdef
    call        try_parse_undefine
    cmp         rax, 1
    je          .loop
    jmp         .emit_token

.check_ifdef:
    cmp         rdx, 5
    jne         .check_dnl
    mov         rsi, r13
    mov         rdi, ifdef_word
    mov         rcx, 5
    call        memeq_const
    cmp         rax, 1
    jne         .check_dnl
    call        try_parse_ifdef
    cmp         rax, 1
    je          .loop
    jmp         .emit_token

.check_dnl:
    cmp         rdx, 3
    jne         .macro_lookup
    mov         rsi, r13
    mov         rdi, dnl_word
    mov         rcx, 3
    call        memeq_const
    cmp         rax, 1
    jne         .macro_lookup
.skip_dnl:
    add         r13, 3
.skip_dnl_loop:
    cmp         r13, r14
    jae         .loop
    mov         al, [r13]
    inc         r13
    cmp         al, WHITESPACE_NL
    jne         .skip_dnl_loop
    jmp         .loop

.macro_lookup:
    mov         r12, rdx
    mov         rsi, r13
    call        find_macro
    cmp         rax, -1
    je          .emit_token
    mov         rbx, rax
    mov         rax, rbx
    mov         rsi, [values + rax * 8]
    mov         rdx, [rsi]
    add         rsi, 8
    call        emit_bytes
    add         r13, r12
    jmp         .loop

.emit_token:
    mov         rsi, r13
    call        scan_name
    mov         rdx, rax
    call        emit_bytes
    add         r13, rdx
    jmp         .loop

.literal:
    mov         al, [r13]
    call        emit_char
    inc         r13
    jmp         .loop
.done:
    ret

    define_word db "define"
    undef_word  db "undefine"
    ifdef_word  db "ifdef"
    dnl_word    db "dnl"

; r13 points at define token. On success, advances r13 past call and returns 1.
try_parse_define:
    push        r12
    mov         r15, r13
    add         r15, 6
    call        skip_blanks
    cmp         r15, r14
    jae         .fail
    cmp         byte [r15], '('
    jne         .fail
    inc         r15
    mov         rdi, [arg1_buf]
    call        parse_arg
    cmp         rax, 0
    je          .fail
    mov         r12, rax
    call        skip_blanks
    cmp         r15, r14
    jae         .fail
    cmp         byte [r15], ','
    jne         .fail
    inc         r15
    mov         rdi, [arg2_buf]
    call        parse_arg
    mov         rbx, rax
    call        skip_blanks
    cmp         r15, r14
    jae         .fail
    cmp         byte [r15], ')'
    jne         .fail
    inc         r15
    mov         rsi, [arg1_buf]
    mov         rdx, r12
    mov         rdi, [arg2_buf]
    mov         rcx, rbx
    call        define_macro
    mov         r13, r15
    mov         rax, 1
    pop         r12
    ret
.fail:
    xor         rax, rax
    pop         r12
    ret

try_parse_undefine:
    push        r12
    mov         r15, r13
    add         r15, 8
    call        skip_blanks
    cmp         r15, r14
    jae         .fail
    cmp         byte [r15], '('
    jne         .fail
    inc         r15
    mov         rdi, [arg1_buf]
    call        parse_arg
    cmp         rax, 0
    je          .fail
    mov         r12, rax
    call        skip_blanks
    cmp         r15, r14
    jae         .fail
    cmp         byte [r15], ')'
    jne         .fail
    inc         r15
    mov         rsi, [arg1_buf]
    mov         rdx, r12
    call        undef_macro
    mov         r13, r15
    mov         rax, 1
    pop         r12
    ret
.fail:
    xor         rax, rax
    pop         r12
    ret

try_parse_ifdef:
    push        r12
    mov         r15, r13
    add         r15, 5
    call        skip_blanks
    cmp         r15, r14
    jae         .fail
    cmp         byte [r15], '('
    jne         .fail
    inc         r15
    mov         rdi, [arg1_buf]
    call        parse_arg
    cmp         rax, 0
    je          .fail
    mov         r12, rax
    call        skip_blanks
    cmp         r15, r14
    jae         .fail
    cmp         byte [r15], ','
    jne         .fail
    inc         r15
    mov         rdi, [arg2_buf]
    call        parse_arg
    mov         rbx, rax                ;true length
    call        skip_blanks
    xor         r8, r8                  ;false length defaults to 0
    cmp         r15, r14
    jae         .fail
    cmp         byte [r15], ','
    jne         .need_close
    inc         r15
    push        rbx
    mov         rdi, [arg3_buf]
    call        parse_arg
    mov         r8, rax
    pop         rbx
.need_close:
    call        skip_blanks
    cmp         r15, r14
    jae         .fail
    cmp         byte [r15], ')'
    jne         .fail
    inc         r15
    mov         rsi, [arg1_buf]
    mov         rdx, r12
    call        find_macro
    cmp         rax, -1
    je          .emit_false
    mov         rsi, [arg2_buf]
    mov         rdx, rbx
    call        emit_bytes
    jmp         .ok
.emit_false:
    cmp         r8, 0
    je          .ok
    mov         rsi, [arg3_buf]
    mov         rdx, r8
    call        emit_bytes
.ok:
    mov         r13, r15
    mov         rax, 1
    pop         r12
    ret
.fail:
    xor         rax, rax
    pop         r12
    ret

skip_blanks:
.loop:
    cmp         r15, r14
    jae         .done
    mov         al, [r15]
    cmp         al, WHITESPACE_SPACE
    je          .next
    cmp         al, WHITESPACE_TAB
    je          .next
    cmp         al, WHITESPACE_NL
    je          .next
    ret
.next:
    inc         r15
    jmp         .loop
.done:
    ret

; r15 input pointer, rdi destination. Returns length in rax.
parse_arg:
    push        rbx
    push        rdi
    xor         rbx, rbx
    call        skip_blanks
    cmp         r15, r14
    jae         .done
    cmp         byte [r15], '`'
    je          .quoted
.unquoted:
    cmp         r15, r14
    jae         .done
    mov         al, [r15]
    cmp         al, ','
    je          .done
    cmp         al, ')'
    je          .done
    mov         [rdi + rbx], al
    inc         rbx
    inc         r15
    jmp         .unquoted
.quoted:
    inc         r15
.quoted_loop:
    cmp         r15, r14
    jae         .done
    mov         al, [r15]
    cmp         al, 39
    je          .end_quote
    mov         [rdi + rbx], al
    inc         rbx
    inc         r15
    jmp         .quoted_loop
.end_quote:
    inc         r15
.done:
    pop         rdi
    mov         byte [rdi + rbx], 0
    mov         rax, rbx
    pop         rbx
    ret

scan_name:
    xor         rax, rax
.loop:
    lea         rbx, [rsi + rax]
    cmp         rbx, r14
    jae         .done
    mov         dl, [rsi + rax]
    push        rax
    call        is_name_char
    mov         bl, al
    pop         rax
    cmp         bl, 1
    jne         .done
    inc         rax
    jmp         .loop
.done:
    ret

is_name_start:
    cmp         al, '_'
    je          .yes
    cmp         al, 'A'
    jb          .no
    cmp         al, 'Z'
    jbe         .yes
    cmp         al, 'a'
    jb          .no
    cmp         al, 'z'
    jbe         .yes
.no:
    xor         al, al
    ret
.yes:
    mov         al, 1
    ret

is_name_char:
    mov         al, dl
    call        is_name_start
    cmp         al, 1
    je          .done
    cmp         dl, '0'
    jb          .no
    cmp         dl, '9'
    jbe         .yes
.no:
    xor         al, al
    ret
.yes:
    mov         al, 1
.done:
    ret

memeq_const:
.loop:
    cmp         rcx, 0
    je          .yes
    mov         al, [rsi]
    cmp         al, [rdi]
    jne         .no
    inc         rsi
    inc         rdi
    dec         rcx
    jmp         .loop
.yes:
    mov         rax, 1
    ret
.no:
    xor         rax, rax
    ret

; find_macro: rax = the number of the macro with the name of rdx bytes at rsi,
; or -1. Keeps the others, but r9 = the hash of the name and r10 = where it
; would go.
find_macro:
    push        rbx
    push        rcx
    push        rdi
    push        rsi
    push        rdx
    mov         r9d, 5381
    xor         ecx, ecx
.hash:
    cmp         rcx, rdx
    jae         .hashed
    movzx       eax, byte [rsi + rcx]
    imul        r9d, r9d, 33
    xor         r9d, eax
    inc         rcx
    jmp         .hash
.hashed:
    mov         ebx, r9d
.probe:
    and         ebx, MACRO_COUNT - 1
    mov         rdi, [names + rbx * 8]
    test        rdi, rdi
    jz          .not_found
    cmp         [name_hash + rbx * 4], r9d
    jne         .next
    cmp         [rdi], rdx
    jne         .next
    push        rsi
    add         rdi, 8
    mov         rcx, rdx
    repe        cmpsb
    pop         rsi
    je          .found
.next:
    inc         ebx
    jmp         .probe
.found:
    mov         rax, rbx
    cmp         qword [values + rbx * 8], 0
    jne         .restore                ;0 when it was undefined
.not_found:
    mov         rax, -1
.restore:
    mov         r10, rbx
    pop         rdx
    pop         rsi
    pop         rdi
    pop         rcx
    pop         rbx
    ret

; define_macro: the name of rdx bytes at rsi stands for the rcx bytes at rdi
define_macro:
    push        rbx
    push        rbp
    push        r12
    push        r13
    mov         r12, rdi
    mov         r13, rcx
    call        find_macro
    mov         rbx, r10
    cmp         qword [names + rbx * 8], 0
    jne         .named
    inc         qword [macros]
    cmp         qword [macros], MACRO_COUNT / 2
    ja          .many
    mov         [name_hash + rbx * 4], r9d
    mov         rdi, rsi
    mov         rcx, rdx
    call        store
    mov         [names + rbx * 8], rax
.named:
    mov         rdi, r12
    mov         rcx, r13
    call        store
    mov         [values + rbx * 8], rax
    pop         r13
    pop         r12
    pop         rbp
    pop         rbx
    ret
.many:
    die         1, "too many macros"

; store: rax = a copy of the rcx bytes at rdi, after their number
store:
    push        rbx
    push        r12
    mov         rbx, rdi
    mov         r12, rcx
    lea         rdi, [rcx + 15]
    and         rdi, -8
    cmp         rdi, [store_left]
    jbe         .room
    push        rdi
    add         rdi, 1 << 20
    mov         [store_left], rdi
    call        xalloc
    mov         [store_next], rax
    pop         rdi
.room:
    mov         rax, [store_next]
    add         [store_next], rdi
    sub         [store_left], rdi
    mov         [rax], r12
    lea         rdi, [rax + 8]
    mov         rsi, rbx
    mov         rcx, r12
    rep         movsb
    pop         r12
    pop         rbx
    ret

undef_macro:
    call        find_macro
    cmp         rax, -1
    je          .done
    mov         qword [values + rax * 8], 0
.done:
    ret

emit_char:
    jmp         out_byte

emit_bytes:
    push        rdx
    call        out_buf
    pop         rdx
    ret
