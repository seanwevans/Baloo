; ---------------------------------------------------------------------------
; -b, -o and -s
; ---------------------------------------------------------------------------
block_option:
    mov     rsi, [opt_arg]
    xor     eax, eax
.digit:
    movzx   ecx, byte [rsi]
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .unit
    imul    rax, rax, 10
    add     rax, rcx
    inc     rsi
    cmp     rax, 1 << 30
    jbe     .digit
    jmp     .bad
.unit:
    mov     cl, [rsi]
    test    cl, cl
    jz      .check
    cmp     byte [rsi + 1], 0
    jne     .bad
    mov     edx, 512
    cmp     cl, 'b'
    je      .times
    mov     edx, 1024
    cmp     cl, 'k'
    je      .times
    mov     edx, 1 << 20
    cmp     cl, 'm'
    jne     .bad
.times:
    imul    rax, rdx
.check:
    test    rax, rax
    jz      .bad
    test    eax, BLOCK - 1
    jnz     .bad
    mov     rcx, 1 << 30
    cmp     rax, rcx
    ja      .bad
    mov     [block_size], rax
    ret
.bad:
    die     1, "the size for -b has to be a multiple of 512"

; add_node: a node of rdi bytes, zeroed, at the end of the list rbx -> rax
add_node:
    call    xalloc
    mov     rcx, [rbx + 8]
    test    rcx, rcx
    jnz     .link
    mov     rcx, rbx
.link:
    mov     [rcx], rax                  ;the first field is the next node
    mov     [rbx + 8], rax
    ret

; substitution: the argument of -s
substitution:
    push    rbx
    push    r12
    push    r13
    push    r14
    mov     r12, [opt_arg]
    mov     r13b, [r12]                 ;what is between the parts
    test    r13b, r13b
    jz      .bad
    inc     r12
    mov     rbx, subs
    mov     edi, S_SIZE
    call    add_node
    mov     r14, rax
    call    .part
    push    rsi
    mov     rdx, rdi
    sub     rdx, rsi
    xor     edi, edi
    call    rx_compile
    jc      .expression
    mov     [r14 + S_PROG], rax
    pop     rsi
    call    .part
    mov     [r14 + S_NEW], rsi
.flag:
    mov     al, [r12]
    inc     r12
    mov     ecx, 1
    cmp     al, 'g'
    je      .set
    mov     ecx, 2
    cmp     al, 'p'
    je      .set
    test    al, al
    jnz     .bad
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret
.set:
    or      [r14 + S_FLAGS], rcx
    jmp     .flag
.bad:
    die     1, "-s needs /OLD/NEW/, with g or p after it"
.expression:
    mov     rbx, rsi
    mov     rsi, s_prog
    call    err_str
    mov     rsi, rbx
    call    err_str
    mov     rsi, util_nl
    call    err_str
    finish  1
.part:                                  ;rsi to rdi = a copy of the next part
    mov     rsi, r12
    call    length
    lea     rdi, [rdx + 1]
    call    xalloc
    mov     rsi, rax
    mov     rdi, rax
.byte:
    mov     al, [r12]
    test    al, al
    jz      .bad
    inc     r12
    cmp     al, r13b
    je      .ended
    cmp     al, 92
    jne     .store
    mov     dl, [r12]
    test    dl, dl
    jz      .bad
    inc     r12
    cmp     dl, r13b
    je      .second
    stosb
.second:
    mov     al, dl
.store:
    stosb
    jmp     .byte
.ended:
    mov     byte [rdi], 0
    ret

; header_options: the argument of -o
header_options:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    mov     r12, [opt_arg]
.next:
    mov     al, [r12]                   ;blanks and commas in front
    cmp     al, ' '
    je      .skip
    cmp     al, 9
    je      .skip
    cmp     al, 10
    je      .skip
    cmp     al, ','
    je      .skip
    test    al, al
    jz      .out
    mov     rsi, r12
    call    length
    push    rdx
    lea     rdi, [rdx*2 + 8]
    call    xalloc
    pop     rdx
    mov     r13, rax                    ;the key, and after that "KEY=VALUE"
    lea     r14, [rax + rdx + 2]
    mov     rdi, rax
    xor     r15d, r15d                  ;0 without "=", 2 for ":="
.key:
    mov     al, [r12]
    test    al, al
    jz      .keyed
    cmp     al, ','
    je      .keyed
    inc     r12
    cmp     al, '='
    je      .equal
    cmp     al, ':'
    jne     .letter
    cmp     byte [r12], '='
    jne     .letter
    inc     r12
    mov     r15d, 2
    jmp     .keyed
.letter:
    stosb
    jmp     .key
.skip:
    inc     r12
    jmp     .next
.equal:
    mov     r15d, 1
.keyed:
    mov     byte [rdi], 0
    mov     rsi, r13                    ;"KEY="
    mov     rdi, r14
.copy:
    lodsb
    stosb
    test    al, al
    jnz     .copy
    mov     byte [rdi - 1], '='
    mov     rbx, rdi                    ;value
    push    rdi
    mov     rdi, r13
    mov     rsi, k_listopt
    call    streq
    pop     rdi
    je      .listopt
    test    r15d, r15d
    jz      .valued
.value:
    mov     al, [r12]
    test    al, al
    jz      .valued
    cmp     al, ','
    je      .valued
    inc     r12
    cmp     al, 92
    jne     .store
    cmp     byte [r12], ','
    jne     .store
    mov     al, ','
    inc     r12
.store:
    stosb
    jmp     .value
.valued:
    mov     byte [rdi], 0
    mov     [time_mem], rdi             ;its end
    mov     rsi, k_linkdata
    call    .is
    je      .linkdata
    mov     rsi, k_times
    call    .is
    je      .pax
    test    r15d, r15d
    jz      .bad
    mov     rcx, deletes
    mov     rsi, k_delete
    call    .is
    je      .node
    mov     rsi, k_exthdr
    call    .is
    mov     rcx, ext_name
    je      .set
    mov     rsi, k_globhdr
    call    .is
    mov     rcx, glob_name
    je      .set
    mov     rsi, k_invalid
    call    .is
    je      .invalid
    mov     rcx, global_o
    cmp     r15d, 2
    jne     .node
    mov     rcx, each_o
.node:
    push    rbx
    mov     rbx, rcx
    mov     edi, L_SIZE
    call    add_node
    pop     rbx
    mov     [rax + L_KEY], r13
    mov     [rax + L_VALUE], rbx
    mov     [rax + L_TEXT], r14
    mov     rcx, [time_mem]
    sub     rcx, r14
    mov     [rax + L_LEN], rcx
    jmp     .next
.set:
    mov     [rcx], rbx
    jmp     .next
.linkdata:
    mov     byte [linkdata], 1
.pax:
    cmp     byte [format], FORMAT_ANY
    jne     .next
    mov     byte [format], FORMAT_PAX
    jmp     .next
.invalid:
    mov     r15, invalids
.action:
    cmp     byte [r15], 0
    je      .bad
    mov     rdi, rbx
    mov     rsi, r15
    call    streq
    je      .next
    mov     rsi, r15
    call    length
    lea     r15, [r15 + rdx + 1]
    jmp     .action
.listopt:                               ;all that follows, after what was there
    mov     rsi, r12
    call    length
    push    rdx
    mov     rsi, [listopt]
    xor     edx, edx
    test    rsi, rsi
    jz      .none
    call    length
.none:
    push    rdx
    lea     rdi, [rdx + 1]
    add     rdi, [rsp + 8]
    call    xalloc
    pop     rcx
    mov     rsi, [listopt]
    mov     rdi, rax
    rep     movsb
    pop     rcx
    mov     rsi, r12
    rep     movsb
    mov     [listopt], rax
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret
.is:                                    ;ZF set when the key is rsi
    push    rcx
    mov     rdi, r13
    call    streq
    pop     rcx
    ret
.bad:
    mov     rdi, r13
    mov     rsi, .unknown
    call    complain_of
    finish  1
section .rodata
.unknown:
    db      ": unknown or wrong keyword for -o", 10, 0
section .text

; deleted: CF set when -o delete= has a pattern for the key rdi
deleted:
    push    rbx
    push    r12
    mov     r12, rdi
    mov     rbx, [deletes]
.next:
    test    rbx, rbx                    ;CF is clear
    jz      .out
    mov     rdi, [rbx + L_VALUE]
    mov     rsi, r12
    call    glob
    mov     rbx, [rbx + L_NEXT]
    jc      .next
    stc
.out:
    pop     r12
    pop     rbx
    ret

; rename: rsi, rdx = a name -> as -s and -i change it, with a 0 after it; rdx = 0
; when it is to be left out
rename:
    push    rbx
    push    r12
    push    r13
    mov     r12, rsi
    mov     r13, rdx
    mov     rbx, [subs]
.sub:
    test    rbx, rbx
    jz      .ask
    call    substitute
    mov     rbx, [rbx + S_NEXT]
    jc      .sub
    mov     r12, sub_mem
    mov     r13, [sub_at]
    sub     r13, r12
.ask:
    test    r13, r13
    jz      .out
    cmp     byte [opt_i], 0
    je      .out
    cmp     qword [tty + LR_FD], 0
    jne     .prompt
    mov     eax, SYS_OPEN
    mov     rdi, s_tty
    mov     esi, O_RDWR
    syscall
    test    rax, rax
    js      .no_tty
    mov     [tty + LR_FD], rax
.prompt:
    mov     rsi, r12
    mov     rdx, r13
    call    .say
    mov     rsi, s_ask
    call    length
    call    .say
    mov     rdi, tty
    call    lr_next
    jc      .ended
    test    rdx, rdx
    jz      .nothing
    mov     byte [rsi + rdx], 0
    cmp     rdx, NAME_CAP / 2
    ja      too_long
    cmp     word [rsi], '.'
    je      .out
    mov     r12, rsi
.nothing:
    mov     r13, rdx
.out:
    mov     rsi, r12
    mov     rdx, r13
    pop     r13
    pop     r12
    pop     rbx
    ret
.say:
    mov     rdi, [tty + LR_FD]
    jmp     write_all
.ended:
    call    out_flush
    call    finish_queue
    finish  1
.no_tty:
    mov     rdi, s_tty
    call    warn_errno
    finish  1

too_long:
    die     1, "a new name is too long"

; substitute: do the -s rbx to the r13 bytes at r12 -> sub_mem up to [sub_at]; CF
; set when it finds nothing
substitute:
    push    r14
    push    r15
    mov     qword [sub_at], sub_mem
    xor     r14d, r14d                  ;how far it is done
    mov     r15, -1                     ;end of the last match
.next:
    mov     rdi, [rbx + S_PROG]
    mov     rsi, r12
    mov     rdx, r13
    mov     rcx, r14
    call    rx_search
    jc      .rest
    lea     rsi, [r12 + r14]
    mov     rdx, [rx_caps]
    sub     rdx, r14
    call    .add
    mov     rax, [rx_caps]
    cmp     rax, [rx_caps + 8]
    jne     .replace
    cmp     rax, r15                    ;nothing, right after a match
    je      .step
.replace:
    push    qword [rx_caps + 8]
    call    .new
    pop     r15
.step:
    mov     r14, [rx_caps + 8]
    cmp     r14, [rx_caps]
    jne     .again
    cmp     r14, r13
    jae     .rest
    test    qword [rbx + S_FLAGS], 1
    jz      .rest
    lea     rsi, [r12 + r14]
    mov     edx, 1
    call    .add
    inc     r14
.again:
    test    qword [rbx + S_FLAGS], 1
    jz      .rest
    cmp     r14, r13
    jbe     .next
.rest:
    cmp     r15, -1
    je      .nothing
    lea     rsi, [r12 + r14]
    mov     rdx, r13
    sub     rdx, r14
    call    .add
    mov     rdi, [sub_at]
    mov     byte [rdi], 0
    test    qword [rbx + S_FLAGS], 2
    jz      .done
    mov     rsi, r12
    call    err_str
    mov     rsi, s_changed
    call    err_str
    mov     rsi, sub_mem
    call    err_str
    mov     rsi, util_nl
    call    err_str
.done:
    clc
    jmp     .out
.nothing:
    stc
.out:
    pop     r15
    pop     r14
    ret
.add:                                   ;rdx bytes at rsi
    mov     rdi, [sub_at]
    lea     rax, [rdi + rdx]
    cmp     rax, sub_mem + NAME_CAP / 2
    ja      too_long
    mov     rcx, rdx
    rep     movsb
    mov     [sub_at], rdi
    ret
.new:                                   ;the replacement
    push    r14
    mov     r14, [rbx + S_NEW]
.byte:
    mov     al, [r14]
    inc     r14
    test    al, al
    jz      .replaced
    xor     ecx, ecx
    cmp     al, '&'
    je      .group
    cmp     al, 92
    jne     .literal
    mov     al, [r14]
    test    al, al
    jz      .replaced
    inc     r14
    movzx   ecx, al
    sub     ecx, '0'
    cmp     ecx, 9
    jbe     .group
.literal:
    mov     [one], al
    mov     rsi, one
    mov     edx, 1
    call    .add
    jmp     .byte
.group:
    shl     ecx, 4
    mov     rsi, [rx_caps + rcx]
    mov     rdx, [rx_caps + rcx + 8]
    test    rsi, rsi
    js      .byte
    sub     rdx, rsi
    add     rsi, r12
    call    .add
    jmp     .byte
.replaced:
    pop     r14
    ret
