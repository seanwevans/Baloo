; include/catalog.inc -- translations from message catalogs, for gettext and
; ngettext. Needs include/util.inc and include/slurp.inc.
;
;   catalog_open    rdi = domain; reads its catalogs for all the languages that
;                   the user wants, or finds none
;   catalog_find    rdi = message, rsi = context or 0, rdx = number for a choice
;                   of plural forms, and ecx = 1 if there is one
;                   -> rax, rdx = translation and length, rax = 0 without one
;   expand_escapes  rdi = string, in which \n and so on are replaced; and \c
;                   removed if esi = 1 -> CF set when there was one of those
;
; A catalog is $TEXTDOMAINDIR/LANGUAGE/LC_MESSAGES/DOMAIN.mo. The languages are
; those of $LANGUAGE, separated by colons, or else that of $LC_ALL, $LC_MESSAGES
; or $LANG. For de_AT.UTF-8@euro, a message is looked for in all of
;   de_AT.UTF-8@euro de_AT@euro de@euro de_AT.UTF-8 de_AT de
; The text comes out in the encoding of the catalog.

    %define CAT_MAX 64
    %define CAT_PATH 8192
    %define CAT_FORMS 1000              ;more than any language has

section .bss
    cat_data    resq CAT_MAX
    cat_size    resq CAT_MAX
    cat_count   resq 1
    cat_domain  resq 1
    cat_path    resb CAT_PATH
    cat_swap    resb 1                  ;the numbers have the other byte order
    cat_expr    resq 1                  ;place in the expression for the plural
    cat_expr_end resq 1
    cat_n       resq 1
    cat_bad     resb 1                  ;the expression makes no sense
    cat_depth   resd 1

section .rodata
    cat_LC_ALL  db "LC_ALL=", 0
    cat_LC_MESSAGES db "LC_MESSAGES=", 0
    cat_LANG    db "LANG=", 0
    cat_LANGUAGE db "LANGUAGE=", 0
    cat_DIR     db "TEXTDOMAINDIR=", 0
    cat_default db "/usr/share/locale", 0
    cat_middle  db "/LC_MESSAGES/", 0
    cat_mo      db ".mo", 0
    cat_POSIX   db "POSIX", 0
    cat_forms   db "Plural-Forms:", 0
    cat_number  db "nplurals=", 0
    cat_plural  db "plural=", 0

section .text

catalog_open:
    push    rbx
    push    r12
    mov     [cat_domain], rdi
    mov     rdi, cat_LC_ALL
    call    cat_variable
    jnz     .locale
    mov     rdi, cat_LC_MESSAGES
    call    cat_variable
    jnz     .locale
    mov     rdi, cat_LANG
    call    cat_variable
    jz      .out
.locale:
    mov     rbx, rax                    ;none for these two, whatever $LANGUAGE is
    mov     rdi, rax
    cmp     word [rdi], "C"
    je      .out
    cmp     word [rdi], "C."            ;C.UTF-8
    je      .out
    mov     rsi, cat_POSIX
    call    streq
    je      .out
    mov     rdi, cat_LANGUAGE
    call    cat_variable
    cmovnz  rbx, rax
.language:
    mov     r12, rbx                    ;to the next colon
.end:
    mov     al, [r12]
    test    al, al
    jz      .ended
    cmp     al, ':'
    je      .ended
    inc     r12
    jmp     .end
.ended:
    cmp     r12, rbx
    je      .next
    mov     rdi, rbx
    mov     rsi, r12
    call    cat_language
.next:
    mov     rbx, r12
    cmp     byte [r12], 0
    je      .out
    inc     rbx
    jmp     .language
.out:
    pop     r12
    pop     rbx
    ret

; cat_variable: rax = the variable rdi. ZF set when it is empty or not there.
cat_variable:
    mov     rsi, [opt_envp]
    call    __find_env
    test    rax, rax
    jz      .out
    cmp     byte [rax], 0
.out:
    ret

; cat_language: open all catalogs for the language from rdi to rsi
; rbx = start, r12 = end, r13 = "_" or where it would be, r14 = ".", r15 = "@"
cat_language:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    mov     rbx, rdi
    mov     r12, rsi
    mov     r13, rsi
    mov     r14, rsi
    mov     r15, rsi
.scan:
    cmp     rsi, rbx
    je      .scanned
    dec     rsi
    mov     al, [rsi]
    cmp     al, '@'
    jne     .dot
    mov     r15, rsi
    mov     r14, rsi
    mov     r13, rsi
    jmp     .scan
.dot:
    cmp     al, '.'
    jne     .underscore
    mov     r14, rsi
    mov     r13, rsi
    jmp     .scan
.underscore:
    cmp     al, '_'
    jne     .scan
    mov     r13, rsi
    jmp     .scan
.scanned:
    cmp     r15, r12
    je      .plain
    mov     rcx, r15                    ;with the modifier
    call    .four
.plain:
    mov     rcx, r12
    call    .four
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

.four:                                  ;with and without the country and encoding
    cmp     r13, r14
    je      .no_country
    mov     rdx, r15
    cmp     r14, r15
    je      .no_encoding
    push    rcx
    call    .try
    pop     rcx
.no_encoding:
    mov     rdx, r14
    push    rcx
    call    .try
    pop     rcx
.no_country:
    mov     rdx, r13
; try the name from rbx to rdx, and then that from rcx to r12
.try:
    push    rcx
    push    rdx
    mov     rdi, cat_DIR
    call    cat_variable
    mov     rsi, cat_default
    cmovnz  rsi, rax
    mov     rdi, cat_path
    call    .append
    mov     al, '/'
    stosb
    pop     rdx
    mov     rsi, rbx
    call    .append_part
    pop     rsi
    mov     rdx, r12
    call    .append_part
    mov     rsi, cat_middle
    call    .append
    mov     rsi, [cat_domain]
    call    .append
    mov     rsi, cat_mo
    call    .append
    mov     byte [rdi], 0
    jmp     cat_load
.append:                                ;what does not fit makes the path too
    lodsb                               ;long for the kernel
    test    al, al
    jz      .appended
    cmp     rdi, cat_path + CAT_PATH - 8
    jae     .appended
    stosb
    jmp     .append
.append_part:
    cmp     rsi, rdx
    jae     .appended
    cmp     rdi, cat_path + CAT_PATH - 8
    jae     .appended
    movsb
    jmp     .append_part
.appended:
    ret

; cat_load: read [cat_path]. CF set when it is not a catalog.
cat_load:
    push    rbx
    cmp     qword [cat_count], CAT_MAX
    jae     .none
    mov     eax, SYS_OPEN
    mov     rdi, cat_path
    xor     esi, esi
    xor     edx, edx
    syscall
    test    rax, rax
    js      .none
    mov     ebx, eax
    mov     edi, eax
    mov     qword [slurp_ptr], 0        ;keep the one that was read before
    call    slurp
    push    rax
    push    rdx
    mov     eax, SYS_CLOSE
    mov     edi, ebx
    syscall
    pop     rdx
    pop     rax
    cmp     rdx, 28
    jb      .none
    cmp     dword [rax], 0x950412DE
    je      .good
    cmp     dword [rax], 0xDE120495
    jne     .none
.good:
    mov     rcx, [cat_count]
    mov     [cat_data + rcx*8], rax
    mov     [cat_size + rcx*8], rdx
    inc     qword [cat_count]
    pop     rbx
    clc
    ret
.none:
    pop     rbx
    stc
    ret

; catalog_find: rbx = number of the catalog, r12 = message, r13 = context,
; r14 = n, r15 = 1 for plurals
catalog_find:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    mov     r12, rdi
    mov     r13, rsi
    mov     r14, rdx
    mov     r15d, ecx
    xor     ebx, ebx
.catalog:
    cmp     rbx, [cat_count]
    jae     .none
    mov     rdi, r12
    mov     rsi, r13
    call    cat_search
    test    rax, rax
    jnz     .found
    inc     ebx
    jmp     .catalog
.none:
    xor     eax, eax
    xor     edx, edx
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret
.found:
    push    rax
    push    rdx
    xor     eax, eax
    test    r15d, r15d
    jz      .chosen
    mov     rdx, r14
    call    cat_choose                  ;rax = which of the forms
.chosen:
    mov     rsi, [rsp + 8]
    mov     rdx, [rsp]
.form:                                  ;rsi, rdx = the forms that are left
    mov     rdi, rsi
    mov     rcx, rdx
    xor     r8d, r8d
.length:
    cmp     r8, rcx
    jae     .last
    cmp     byte [rdi + r8], 0
    je      .length_found
    inc     r8
    jmp     .length
.last:
    test    rax, rax
    jz      .length_found
    mov     rsi, [rsp + 8]              ;there are fewer: the first
    mov     rdx, [rsp]
    xor     eax, eax
    jmp     .form
.length_found:
    test    rax, rax
    jz      .use
    dec     rax
    lea     rsi, [rsi + r8 + 1]
    sub     rdx, r8
    dec     rdx
    jmp     .form
.use:
    mov     rax, rsi
    mov     rdx, r8
    add     rsp, 16
    jmp     .out

; cat_search: look in catalog rbx for the message rdi with the context rsi or 0
; rax, rdx = its translation, with all plural forms, or rax = 0
cat_search:
    push    rbx
    push    rbp
    push    r12
    push    r13
    push    r14
    push    r15
    push    rdi
    push    rsi
    mov     r12, [cat_data + rbx*8]
    mov     r13, [cat_size + rbx*8]
    cmp     dword [r12], 0x950412DE
    setne   [cat_swap]
    mov     eax, [r12 + 8]
    call    cat_fix
    mov     r14, rax                    ;how many
    mov     eax, [r12 + 12]
    call    cat_fix
    mov     r15, rax                    ;the originals
    mov     eax, [r12 + 16]
    call    cat_fix
    mov     rbp, rax                    ;the translations
    lea     rax, [r15 + r14*8]
    cmp     rax, r13
    ja      .none
    lea     rax, [rbp + r14*8]
    cmp     rax, r13
    ja      .none
    add     r15, r12
    add     rbp, r12
    xor     ebx, ebx
.next:
    cmp     rbx, r14
    jae     .none
    lea     rsi, [r15 + rbx*8]
    call    .entry
    jc      .no
    lea     rdx, [rax + rcx]            ;its end
    mov     rdi, [rsp]                  ;the context first
    test    rdi, rdi
    jz      .message
    call    .same
    jne     .no
    cmp     rax, rdx
    jae     .no
    cmp     byte [rax], 4
    jne     .no
    inc     rax
.message:
    mov     rdi, [rsp + 8]
    call    .same
    jne     .no
    cmp     rax, rdx                    ;a plural follows after a 0
    je      .found
    cmp     byte [rax], 0
    je      .found
.no:
    inc     rbx
    jmp     .next
.found:
    lea     rsi, [rbp + rbx*8]
    call    .entry
    jc      .none
    mov     rdx, rcx
    jmp     .out
.none:
    xor     eax, eax
.out:
    pop     rsi
    pop     rdi
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbp
    pop     rbx
    ret

.entry:                                 ;rax, rcx = the string that rsi is about
    mov     eax, [rsi]                  ;CF set when that is not in the file
    call    cat_fix
    mov     rcx, rax
    mov     eax, [rsi + 4]
    call    cat_fix
    lea     rdi, [rax + rcx]
    cmp     r13, rdi
    jb      .entry_out
    add     rax, r12                    ;no carry
.entry_out:
    ret
.same:                                  ;ZF set when the string rdi is at rax,
    mov     cl, [rdi]                   ;before rdx; rax moves behind it
    test    cl, cl
    jz      .same_out
    cmp     rax, rdx
    jae     .differs
    cmp     cl, [rax]
    jne     .same_out
    inc     rdi
    inc     rax
    jmp     .same
.differs:
    test    cl, cl                      ;ZF clear
.same_out:
    ret

cat_fix:                                ;eax in our byte order
    cmp     byte [cat_swap], 0
    je      .out
    bswap   eax
.out:
    ret

; cat_choose: rax = which form catalog rbx has for the number rdx. Without a
; rule, that is the first for 1, and the second for the others.
; r12 = place in the header, r13 = its end
cat_choose:
    push    r12
    push    r13
    push    r14
    mov     [cat_n], rdx
    mov     rdi, .header
    xor     esi, esi
    call    cat_search
    test    rax, rax
    jz      .default
    mov     r12, rax
    lea     r13, [rax + rdx]
.line:
    mov     rdi, cat_forms
    call    .at
    je      .forms
.skip:
    cmp     r12, r13
    jae     .default
    inc     r12
    cmp     byte [r12 - 1], 10
    jne     .skip
    jmp     .line
.forms:                                 ;to the end of the line
    mov     r14, r12
.line_end:
    cmp     r14, r13
    jae     .line_ended
    cmp     byte [r14], 10
    je      .line_ended
    inc     r14
    jmp     .line_end
.line_ended:
    mov     r13, r14
    push    r12
    mov     rdi, cat_number
    call    .find
    pop     rax
    jc      .default
    push    rax
    xor     r14d, r14d                  ;how many there are
.spaces:
    cmp     r12, r13
    jae     .digits_end
    cmp     byte [r12], ' '
    jne     .digit
    inc     r12
    jmp     .spaces
.digit:
    cmp     r12, r13
    jae     .digits_end
    movzx   eax, byte [r12]
    sub     eax, '0'
    cmp     eax, 9
    ja      .digits_end
    inc     r12
    cmp     r14d, CAT_FORMS
    ja      .digit
    imul    r14d, 10
    add     r14d, eax
    jmp     .digit
.digits_end:
    pop     r12
.plural:
    mov     rdi, cat_plural
    call    .find
    jc      .default
    mov     [cat_expr], r12
    mov     [cat_expr_end], r13
    mov     byte [cat_bad], 0
    mov     dword [cat_depth], 0
    call    cat_condition
    call    cat_peek                    ;it ends there, or with a ";"
    test    al, al
    jz      .complete
    cmp     al, ';'
    jne     .default
.complete:
    cmp     byte [cat_bad], 0
    jne     .default
    mov     rax, rdx
    cmp     rax, r14
    jb      .out
    xor     eax, eax
    jmp     .out
.default:
    xor     eax, eax
    cmp     qword [cat_n], 1
    setne   al
.out:
    pop     r14
    pop     r13
    pop     r12
    ret
.header:
    db 0
.at:                                    ;ZF set when rdi is at r12: move behind
    mov     rsi, r12
.at_next:
    mov     al, [rdi]
    test    al, al
    jz      .at_end
    cmp     rsi, r13
    jae     .at_no
    cmp     al, [rsi]
    jne     .at_out
    inc     rdi
    inc     rsi
    jmp     .at_next
.at_end:
    mov     r12, rsi
.at_out:
    ret
.at_no:
    test    al, al
    ret
.find:                                  ;look for rdi. CF set when it is not there
    push    rdi
.find_next:
    mov     rdi, [rsp]
    call    .at
    je      .find_out
    inc     r12
    cmp     r12, r13
    jb      .find_next
    pop     rdi
    stc
    ret
.find_out:
    pop     rdi
    clc
    ret

; The rule for the plural is an expression of C with the variable n. These
; read a part of it from [cat_expr] and return its value in rdx.

; cat_peek: al = the next character that is not a space, 0 at the end
cat_peek:
    mov     rsi, [cat_expr]
.next:
    xor     eax, eax
    cmp     rsi, [cat_expr_end]
    jae     .out
    mov     al, [rsi]
    cmp     al, ' '
    je      .skip
    cmp     al, 9
    je      .skip
.out:
    mov     [cat_expr], rsi
    ret
.skip:
    inc     rsi
    jmp     .next

cat_condition:                          ;A ? B : C
    inc     dword [cat_depth]
    cmp     dword [cat_depth], 1000
    ja      cat_error
    xor     edi, edi
    call    cat_binary
    call    cat_peek
    cmp     al, '?'
    jne     .out
    inc     qword [cat_expr]
    push    rdx
    call    cat_condition
    push    rdx
    call    cat_peek
    cmp     al, ':'
    jne     .bad
    inc     qword [cat_expr]
    call    cat_condition
    pop     rax
    pop     rcx
    test    rcx, rcx
    cmovnz  rdx, rax
.out:
    dec     dword [cat_depth]
    ret
.bad:
    add     rsp, 16
    jmp     cat_error

cat_error:                              ;stop there
    mov     byte [cat_bad], 1
    mov     rax, [cat_expr_end]
    mov     [cat_expr], rax
    xor     edx, edx
    ret

; cat_binary: operators that bind tighter than the level edi
cat_binary:
    push    rbx
    push    r12
    push    r13
    mov     ebx, edi
    call    cat_unary
    mov     r12, rdx
.next:
    call    cat_peek
    mov     ah, 0
    lea     rcx, [rsi + 1]
    cmp     rcx, [cat_expr_end]
    jae     .look
    mov     ah, [rsi + 1]
.look:
    mov     rsi, .operators
.operator:
    mov     cx, [rsi]
    test    cx, cx
    jz      .out
    cmp     cl, al
    jne     .other
    test    ch, ch
    jz      .is
    cmp     ch, ah
    je      .is
.other:
    add     rsi, 12
    jmp     .operator
.is:
    movzx   edi, byte [rsi + 2]
    cmp     edi, ebx
    jbe     .out
    inc     qword [cat_expr]
    test    ch, ch
    jz      .short
    inc     qword [cat_expr]
.short:
    mov     r13, [rsi + 4]
    call    cat_binary
    mov     rax, r12
    mov     rcx, rdx
    call    r13
    mov     r12, rax
    jmp     .next
.out:
    mov     rdx, r12
    pop     r13
    pop     r12
    pop     rbx
    ret

    %macro cat_operator 3               ;characters, level, routine
    db %1
    times 2 - ($ - .operators) % 12 db 0
    dw %2
    dq %3
    %endmacro
    align   4
.operators:
    cat_operator "||", 1, .logical_or
    cat_operator "&&", 2, .logical_and
    cat_operator "==", 3, .equal
    cat_operator "!=", 3, .unequal
    cat_operator "<=", 4, .at_most
    cat_operator ">=", 4, .at_least
    cat_operator "<", 4, .less
    cat_operator ">", 4, .more
    cat_operator "+", 5, .add
    cat_operator "-", 5, .subtract
    cat_operator "*", 6, .multiply
    cat_operator "/", 6, .divide
    cat_operator "%", 6, .modulo
    dw 0

.logical_or:
    or      rax, rcx
    jmp     .true
.logical_and:
    test    rax, rax
    cmovnz  rax, rcx
.true:
    test    rax, rax
    setnz   al
    jmp     .truth
.equal:
    cmp     rax, rcx
    sete    al
    jmp     .truth
.unequal:
    cmp     rax, rcx
    setne   al
    jmp     .truth
.at_most:
    cmp     rax, rcx
    setbe   al
    jmp     .truth
.at_least:
    cmp     rax, rcx
    setae   al
    jmp     .truth
.less:
    cmp     rax, rcx
    setb    al
    jmp     .truth
.more:
    cmp     rax, rcx
    seta    al
.truth:
    movzx   eax, al
    ret
.add:
    add     rax, rcx
    ret
.subtract:
    sub     rax, rcx
    ret
.multiply:
    imul    rax, rcx
    ret
.divide:
    call    .check_zero
    xor     edx, edx
    div     rcx
    ret
.modulo:
    call    .check_zero
    xor     edx, edx
    div     rcx
    mov     rax, rdx
    ret
.check_zero:
    test    rcx, rcx
    jnz     .nonzero
    xor     eax, eax                    ;0, maybe in a branch that is not taken
    mov     ecx, 1
.nonzero:
    ret

cat_unary:
    call    cat_peek
    cmp     al, '!'
    je      .not
    cmp     al, '('
    je      .parentheses
    cmp     al, 'n'
    je      .n
    sub     al, '0'
    cmp     al, 9
    ja      cat_error
    xor     edx, edx
    mov     rsi, [cat_expr]
.digit:
    cmp     rsi, [cat_expr_end]
    jae     .number
    movzx   eax, byte [rsi]
    sub     eax, '0'
    cmp     eax, 9
    ja      .number
    imul    rdx, rdx, 10
    add     rdx, rax
    inc     rsi
    jmp     .digit
.number:
    mov     [cat_expr], rsi
    ret
.n:
    inc     qword [cat_expr]
    mov     rdx, [cat_n]
    ret
.not:
    inc     qword [cat_expr]
    inc     dword [cat_depth]
    cmp     dword [cat_depth], 1000
    ja      cat_error
    call    cat_unary
    dec     dword [cat_depth]
    xor     eax, eax
    test    rdx, rdx
    setz    al
    mov     rdx, rax
    ret
.parentheses:
    inc     qword [cat_expr]
    call    cat_condition
    push    rdx
    call    cat_peek
    pop     rdx
    cmp     al, ')'
    jne     cat_error
    inc     qword [cat_expr]
    ret

; expand_escapes: in place, as the result is never longer
expand_escapes:
    mov     r9d, esi
    mov     rsi, rdi
    xor     edx, edx                    ;1 after \c
.next:
    lodsb
    cmp     al, '\'
    je      .escape
.store:
    stosb
    test    al, al
    jnz     .next
.end:
    neg     edx                         ;CF
    ret
.escape:
    mov     al, [rsi]
    mov     r8, .letters
.letter:
    mov     cl, [r8]
    test    cl, cl
    jz      .octal
    cmp     cl, al
    je      .known
    add     r8, 2
    jmp     .letter
.known:
    inc     rsi
    mov     al, [r8 + 1]
    jmp     .store
.letters:
    db "a", 7, "b", 8, "f", 12, "n", 10, "r", 13, "t", 9, "v", 11, 0x5C, 0x5C, 0
.octal:
    cmp     al, 'c'
    je      .c
    sub     al, '0'
    cmp     al, 7
    ja      .plain
    xor     eax, eax
    mov     ecx, 3
.octal_digit:
    movzx   r8d, byte [rsi]
    sub     r8d, '0'
    cmp     r8d, 7
    ja      .octal_end
    inc     rsi
    lea     eax, [r8 + rax*8]
    loop    .octal_digit
.octal_end:
    test    al, al
    jnz     .store
    jmp     .next                       ;a 0 cannot be in the string
.c:
    test    r9d, r9d
    jz      .plain
    inc     rsi
    mov     edx, 1
    jmp     .next
.plain:
    mov     al, '\'
    jmp     .store
