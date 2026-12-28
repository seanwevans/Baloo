; include/longopts.inc -- long options, as another way to write short ones.
;
;   long_args   rdi = optstring, as for getopt; rsi = names, each with a 0 and
;               the character of its option after it, and an empty one at the
;               end; edx = 1 when the options end at the first operand.
;               Changes the arguments that begin with "--" to short options,
;               so that getopt or getopt_any can do the rest. A name can be cut
;               short as long as only one fits. Exits with rcx = status after
;               a message about one that is unknown.
;
; An option without a short form can have any character, such as 1, that is in
; the optstring. Needs include/util.inc; call it after args_init.

    %ifndef BALOO_LONGOPTS_INC
    %define BALOO_LONGOPTS_INC

section .rodata
    long_bad    db ": unknown or ambiguous option '", 0
    long_value  db ": this option does not take a value: '", 0
    long_empty  db ": a value is missing for '", 0

section .text

; r12 = the place in argv, r13 = optstring, r14 = names
long_args:
    push    rbx
    push    rbp
    push    r12
    push    r13
    push    r14
    push    r15
    push    rcx
    push    rdx
    mov     r13, rdi
    mov     r14, rsi
    mov     r12, [opt_argv]
.next:
    add     r12, 8
.this:
    mov     rbx, [r12]
    test    rbx, rbx
    jz      .out
    cmp     byte [rbx], '-'
    jne     .operand
    cmp     byte [rbx + 1], 0
    je      .operand
    cmp     byte [rbx + 1], '-'
    je      .long
    inc     rbx                         ;does the next argument belong to it?
.cluster:
    movzx   eax, byte [rbx]
    inc     rbx
    test    eax, eax
    jz      .next
    call    .takes_value
    jne     .cluster
    cmp     byte [rbx], 0
    jne     .next
    add     r12, 8
    cmp     qword [r12], 0
    je      .out
    jmp     .next
.operand:
    cmp     qword [rsp], 0
    je      .next
.out:
    pop     rdx
    pop     rcx
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbp
    pop     rbx
    ret

.long:
    cmp     byte [rbx + 2], 0           ;"--" ends the options
    je      .out
    mov     rsi, r14
    xor     ebp, ebp                    ;the character of what fits
    xor     r15d, r15d                  ;how many do
.name:
    cmp     byte [rsi], 0
    je      .tried
    lea     rdi, [rbx + 2]
.char:
    mov     al, [rdi]
    test    al, al
    jz      .fits
    cmp     al, '='
    je      .fits
    cmp     al, [rsi]
    jne     .skip
    inc     rsi
    inc     rdi
    jmp     .char
.fits:
    mov     rdx, rdi
    cmp     byte [rsi], 0
    je      .exact
    inc     r15d
.skip:
    lodsb
    test    al, al
    jnz     .skip
    lodsb
    cmp     r15d, 1
    jne     .name
    test    ebp, ebp
    jnz     .name
    movzx   ebp, al
    mov     rcx, rdx
    jmp     .name
.exact:
    movzx   ebp, byte [rsi + 1]
    mov     rcx, rdx
    mov     r15d, 1
.tried:
    mov     rsi, long_bad
    cmp     r15d, 1
    jne     .error
    mov     eax, ebp
    mov     r15, rcx                    ;end of the name
    call    .takes_value
    je      .valued
    mov     rsi, long_value
    cmp     byte [r15], 0
    jne     .error
.short:
    mov     [rbx + 1], bpl
    mov     byte [rbx + 2], 0
    jmp     .this
.valued:
    mov     rsi, long_empty
    cmp     byte [r15], 0
    jne     .attached
    cmp     qword [r12 + 8], 0
    je      .error
    jmp     .short
.attached:
    cmp     byte [r15 + 1], 0
    je      .error
    mov     byte [r15 - 1], '-'         ;"-", the character, and the value
    mov     [r15], bpl
    dec     r15
    mov     [r12], r15
    jmp     .next

.error:
    push    rsi
    call    out_flush
    mov     rsi, util_prog
    call    err_str
    pop     rsi
    call    err_str
    mov     rsi, rbx
    call    err_str
    mov     rsi, util_quote_nl
    call    err_str
    mov     rdi, [rsp + 8]
    jmp     finish_rdi

.takes_value:                           ;ZF set when option al has one
    mov     rsi, r13
.find:
    mov     cl, [rsi]
    inc     rsi
    test    cl, cl
    jz      .no
    cmp     cl, al
    jne     .find
    cmp     byte [rsi], ':'
    ret
.no:
    or      cl, 1
    ret

    %endif
