; include/accounts.inc -- look users and groups up in /etc/passwd, /etc/group.
;
;   uid_name    edi = uid  -> rsi = name, rdx = length; CF set when unknown
;   gid_name    edi = gid  -> the same for groups
;   name_uid    rdi = name -> rax = uid, rdx = primary gid; CF set when unknown
;   name_gid    rdi = name -> rax = gid; CF set when unknown
;   user_id     like name_uid, but an unknown all-digit name is taken as a uid
;   group_id    like name_gid, likewise
;
; Each file is read whole on first use. Needs include/util.inc.

    %ifndef BALOO_ACCOUNTS_INC
    %define BALOO_ACCOUNTS_INC

section .rodata
    acct_passwd     db "/etc/passwd", 0
    acct_group      db "/etc/group", 0

section .bss
    acct_pw     resq 2                  ;address and length once loaded
    acct_gr     resq 2

section .text

uid_name:
    mov     rsi, acct_pw
    mov     rcx, acct_passwd
    jmp     acct_by_id
gid_name:
    mov     rsi, acct_gr
    mov     rcx, acct_group
acct_by_id:
    push    rbx
    push    r12
    push    r13
    mov     r13d, edi
    call    acct_load                   ;r12 = cursor, rbx = end
.line:
    cmp     r12, rbx
    jae     .none
    mov     rdi, r12
    call    acct_fields                 ;r8 = name length, r9 = id
    jc      .next
    cmp     r9, r13
    jne     .next
    mov     rsi, r12
    mov     rdx, r8
    clc
    jmp     acct_out
.next:
    call    acct_skip
    jmp     .line
.none:
    stc
acct_out:
    pop     r13
    pop     r12
    pop     rbx
    ret

name_uid:
    mov     rsi, acct_pw
    mov     rcx, acct_passwd
    jmp     acct_by_name
name_gid:
    mov     rsi, acct_gr
    mov     rcx, acct_group
acct_by_name:
    push    rbx
    push    r12
    push    r13
    mov     r13, rdi
    call    acct_load
.line:
    cmp     r12, rbx
    jae     acct_by_id.none
    mov     rdi, r12
    call    acct_fields
    jc      .next
    xor     ecx, ecx
.cmp:
    cmp     rcx, r8
    je      .end
    mov     al, [r13 + rcx]
    cmp     al, [r12 + rcx]
    jne     .next
    inc     rcx
    jmp     .cmp
.end:
    cmp     byte [r13 + rcx], 0
    jne     .next
    mov     rax, r9
    mov     rdx, r10
    clc
    jmp     acct_out
.next:
    call    acct_skip
    jmp     .line

user_id:
    push    rdi
    call    name_uid
    jmp     acct_or_number
group_id:
    push    rdi
    call    name_gid
acct_or_number:
    pop     rdi
    jnc     .out
    call    parse_uint
    jc      .out
    mov     rdx, rax
    mov     ecx, 0xfffffffe             ;-1 means "leave alone" to chown(2)
    cmp     rcx, rax                    ;CF when the id does not fit
.out:
    ret

; acct_load: rsi = slot, rcx = path -> r12 = start, rbx = end
acct_load:
    mov     r12, [rsi]
    mov     rbx, [rsi + 8]
    test    r12, r12
    jnz     .have
    push    rsi
    mov     eax, SYS_OPEN
    mov     rdi, rcx
    xor     esi, esi
    xor     edx, edx
    syscall
    pop     rsi
    test    rax, rax
    js      .have                       ;no file: r12 = rbx = 0, nothing matches
    push    qword [slurp_ptr]           ;leave the caller's slurp buffer alone
    push    qword [slurp_cap]
    push    qword [slurp_len]
    push    qword [slurp_err]
    push    rsi
    push    rax
    mov     qword [slurp_ptr], 0
    mov     rdi, rax
    call    slurp
    mov     r12, rax
    mov     rbx, rdx
    pop     rdi
    mov     eax, SYS_CLOSE
    syscall
    pop     rsi
    mov     [rsi], r12
    mov     [rsi + 8], rbx
    pop     qword [slurp_err]
    pop     qword [slurp_len]
    pop     qword [slurp_cap]
    pop     qword [slurp_ptr]
.have:
    add     rbx, r12
    ret

; acct_fields: rdi = "name:password:id:gid:..." line ending before rbx ->
; r8 = name length, r9 = id, r10 = the number after it. CF set when malformed.
acct_fields:
    mov     rsi, rdi
    call    .colon
    jc      .bad
    mov     r8, rdi
    sub     r8, rsi
    dec     r8
    jz      .bad
    call    .colon
    jc      .bad
    cmp     byte [rdi], '0'
    jb      .bad
    cmp     byte [rdi], '9'
    ja      .bad
    call    .number
    mov     r9, rax
    inc     rdi
    call    .number
    mov     r10, rax
    clc
    ret
.bad:
    stc
    ret
.colon:                                 ;advance rdi past the next ':'
    cmp     rdi, rbx
    jae     .bad
    mov     al, [rdi]
    inc     rdi
    cmp     al, 10
    je      .bad
    cmp     al, ':'
    jne     .colon
    clc
    ret
.number:
    xor     eax, eax
.digit:
    cmp     rdi, rbx
    jae     .done
    movzx   ecx, byte [rdi]
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .done
    lea     rax, [rax + rax*4]
    lea     rax, [rcx + rax*2]
    inc     rdi
    jmp     .digit
.done:
    ret

acct_skip:                              ;r12 -> start of the next line
    cmp     r12, rbx
    jae     .out
    mov     al, [r12]
    inc     r12
    cmp     al, 10
    jne     acct_skip
.out:
    ret

    %endif
