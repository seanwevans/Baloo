; ---------------------------------------------------------------------------
; Listing
; ---------------------------------------------------------------------------
list_member:
    cmp     byte [opt_v], 0
    jne     .long
    mov     rsi, [m_name]
    mov     rdx, [m_name + 8]
    call    out_buf
    mov     al, 10
    jmp     out_byte
.long:
    cmp     qword [listopt], 0
    jne     list_format
    push    rbx
    push    r12
    push    r13
    call    mode_text
    call    out_buf
    mov     eax, 1                      ;links are not counted
    mov     r8d, 3
    mov     r9b, ' '
    call    out_uint_pad
    call    user_field
    mov     r12d, [meta + M_UID]
    call    .account
    call    group_field
    mov     r12d, [meta + M_GID]
    call    .account
    mov     al, ' '
    call    out_byte
    movzx   eax, byte [m_type]
    sub     eax, '3'
    cmp     eax, 1
    jbe     .device
    mov     rax, [m_size]
    mov     r8d, 8
    mov     r9b, ' '
    call    out_uint_pad
    jmp     .date
.device:
    mov     rsi, header + H_MAJOR
    mov     ecx, 8
    call    get_octal
    mov     r8d, 3
    mov     r9b, ' '
    call    out_uint_pad
    mov     al, ','
    call    out_byte
    mov     rsi, header + H_MINOR
    mov     ecx, 8
    call    get_octal
    mov     r8d, 4
    mov     r9b, ' '
    call    out_uint_pad
.date:
    mov     al, ' '
    call    out_byte
    call    out_date
    mov     al, ' '
    call    out_byte
    mov     rsi, [m_name]
    mov     rdx, [m_name + 8]
    call    out_buf
    mov     rsi, s_arrow
    cmp     byte [m_type], '2'
    je      .link
    mov     rsi, s_equal
    cmp     byte [m_type], '1'
    jne     .end
.link:
    call    out_str
    mov     rsi, [m_link]
    mov     rdx, [m_link + 8]
    call    out_buf
.end:
    mov     al, 10
    call    out_byte
    pop     r13
    pop     r12
    pop     rbx
    ret

.account:                               ;a blank and account_mem, or r12d
    call    account_text
    mov     r13, rdx
    mov     al, ' '
    call    out_byte
    mov     rsi, account_mem
    call    out_str
.pad:
    cmp     r13, 8
    jae     .out
    mov     al, ' '
    call    out_byte
    inc     r13
    jmp     .pad
.out:
    ret

; account_text: rsi, rdx = account_mem, up to rdi, or the number r12d for none
account_text:
    cmp     byte [account_mem], 0
    jne     .name
    mov     eax, r12d
    mov     rdi, account_mem
    call    to_digits
    mov     byte [rdi], 0
.name:
    mov     rsi, account_mem
    mov     rdx, rdi
    sub     rdx, rsi
    ret

; mode_text: rsi, rdx = type and mode as ls has them
mode_text:
    push    rbx
    mov     qword [mode_at], mode_mem
    movzx   eax, byte [m_type]
    sub     eax, '0'
    cmp     eax, 6
    jbe     .known
    xor     eax, eax
.known:
    mov     al, [s_types + rax]
    cmp     al, 'h'
    jne     .type
    mov     al, '-'
.type:
    call    .put_byte
    xor     ebx, ebx
.bit:
    mov     eax, [meta + M_MODE]
    mov     ecx, ebx
    shl     eax, cl
    bt      eax, 8
    mov     al, '-'
    jnc     .shown
    mov     al, [s_rwx + rbx]
.shown:
    mov     ecx, ebx                    ;s, S, t and T are in the place of x
    cmp     ecx, 2
    mov     edx, 0o4000
    je      .special
    cmp     ecx, 5
    mov     edx, 0o2000
    je      .special
    cmp     ecx, 8
    mov     edx, 0o1000
    jne     .put
.special:
    test    [meta + M_MODE], edx
    jz      .put
    cmp     al, 'x'
    mov     al, 's'
    mov     dl, 't'
    je      .lower
    mov     al, 'S'
    mov     dl, 'T'
.lower:
    cmp     ecx, 8
    jne     .put
    mov     al, dl
.put:
    call    .put_byte
    inc     ebx
    cmp     ebx, 9
    jb      .bit
    mov     rsi, mode_mem
    mov     edx, 10
    pop     rbx
    ret
.put_byte:
    mov     rdi, [mode_at]
    mov     [rdi], al
    inc     qword [mode_at]
    ret

; out_date: the time of the member as ls does it
out_date:
    mov     rdi, [m_mtime]
    call    local_time
    mov     rsi, s_recent
    mov     rax, [now]
    sub     rax, [m_mtime]
    cmp     rax, 15778476               ;half a year
    jbe     .text
    mov     rsi, s_ago
.text:
    call    date_text
    mov     rsi, date_out
    jmp     out_str

; list_format: the member as -o listopt= says. rbx = place in that, r12 = keyword in
; parentheses, or 0, r13 = its length
list_format:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    mov     rbx, [listopt]
.next:
    mov     al, [rbx]
    inc     rbx
    test    al, al
    jz      .end
    cmp     al, '%'
    je      .percent
    cmp     al, 92
    je      .escape
.char:
    call    out_byte
    jmp     .next
.escape:
    movzx   eax, byte [rbx]
    test    eax, eax
    jz      .backslash
    inc     rbx
    xor     ecx, ecx
.look:
    mov     dl, [.escapes + rcx]
    test    dl, dl
    jz      .octal
    cmp     dl, al
    je      .found
    add     ecx, 2
    jmp     .look
.found:
    mov     al, [.escapes + rcx + 1]
    jmp     .char
.octal:
    lea     edx, [rax - '0']
    cmp     edx, 7
    ja      .other
    mov     eax, edx
    mov     ecx, 2
.octal_digit:
    movzx   edx, byte [rbx]
    sub     edx, '0'
    cmp     edx, 7
    ja      .char
    lea     eax, [rdx + rax*8]
    inc     rbx
    dec     ecx
    jnz     .octal_digit
    jmp     .char
.other:
    push    rax
    mov     al, 92
    call    out_byte
    pop     rax
    jmp     .char
.backslash:
    mov     al, 92
    jmp     .char
.end:
    mov     al, 10
    call    out_byte
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

.percent:
    cmp     byte [rbx], '%'
    jne     .convert
    inc     rbx
    mov     al, '%'
    jmp     .char
.convert:
    call    clear_field
    mov     byte [stop], 0
    xor     r12d, r12d
    xor     r13d, r13d
.flags:
    mov     al, [rbx]
    mov     rcx, f_left
    cmp     al, '-'
    je      .flag
    mov     rcx, f_plus
    cmp     al, '+'
    je      .flag
    mov     rcx, f_space
    cmp     al, ' '
    je      .flag
    mov     rcx, f_alt
    cmp     al, '#'
    je      .flag
    mov     rcx, f_zero
    cmp     al, '0'
    jne     .width
.flag:
    mov     byte [rcx], 1
    inc     rbx
    jmp     .flags
.width:
    call    .number
    mov     [width], rax
    cmp     byte [rbx], '.'
    jne     .keyword
    inc     rbx
    call    .number
    mov     [prec], rax
.keyword:
    cmp     byte [rbx], '('
    jne     .conversion
    inc     rbx
    mov     r12, rbx
.inside:
    mov     al, [rbx]
    test    al, al
    jz      .bad
    inc     rbx
    cmp     al, ')'
    jne     .inside
    lea     r13, [rbx - 1]
    sub     r13, r12
.conversion:
    movzx   eax, byte [rbx]
    test    eax, eax
    jz      .bad
    inc     rbx
    mov     [conversion], al
    cmp     al, 'T'
    je      .time
    cmp     al, 'M'
    je      .mode
    cmp     al, 'D'
    je      .device
    cmp     al, 'F'
    je      .names
    cmp     al, 'L'
    je      .link
    test    r12, r12                    ;the others need a keyword
    jz      .bad
    cmp     al, 's'
    je      .string
    cmp     al, 'c'
    je      .string
    cmp     al, 'd'
    je      .signed
    cmp     al, 'i'
    je      .signed
    cmp     al, 'u'
    je      .unsigned
    cmp     al, 'o'
    je      .unsigned
    or      al, 32
    cmp     al, 'x'
    je      .unsigned
.bad:
    call    finish_queue
    die     1, "wrong format for listopt"
.number:
    xor     eax, eax
.digit:
    movzx   ecx, byte [rbx]
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .numbered
    lea     rax, [rax + rax*4]
    lea     rax, [rcx + rax*2]
    inc     rbx
    cmp     rax, 1 << 20
    jbe     .digit
    jmp     .bad
.numbered:
    ret

.string:
    mov     rsi, r12
    mov     rdx, r13
    call    keyword
.text:                                  ;rsi, rdx in the field
    mov     [text], rsi
    cmp     rdx, [prec]
    cmova   rdx, [prec]
    mov     [text_len], rdx
    call    text_field
    jmp     .next
.signed:
    mov     rsi, r12
    mov     rdx, r13
    call    keyword
    call    signed_field
    jmp     .next
.unsigned:
    mov     rsi, r12
    mov     rdx, r13
    call    keyword
    call    unsigned_field
    jmp     .next
.mode:
    call    mode_text
    jmp     .text
.time:                                  ;(KEYWORD=FORMAT)
    mov     qword [time_text], .default
    test    r12, r12
    jz      .mtime
    xor     ecx, ecx
.equal:
    cmp     rcx, r13
    jae     .no_format
    cmp     byte [r12 + rcx], '='
    je      .has_format
    inc     rcx
    jmp     .equal
.has_format:
    push    rcx
    lea     rsi, [r12 + rcx + 1]
    mov     rdx, r13
    sub     rdx, rcx
    dec     rdx
    call    keep_string
    mov     [time_text], rax
    pop     r13
.no_format:
    mov     rsi, r12
    mov     rdx, r13
    call    keyword
    jmp     .local
.mtime:
    mov     rax, [m_mtime]
.local:
    mov     [date_time], rax
    mov     rdi, rax
    call    local_time
    mov     rsi, [time_text]
    call    date_text
    mov     rsi, date_out
    call    length
    jmp     .text
.device:
    movzx   eax, byte [m_type]
    sub     eax, '3'
    cmp     eax, 1
    jbe     .numbers
    mov     byte [conversion], 'u'
    test    r12, r12
    jnz     .unsigned
    mov     rsi, .blank
    mov     edx, 1
    jmp     .text
.numbers:
    mov     rsi, k_devmajor
    mov     edx, 8
    call    keyword
    mov     rdi, time_mem
    call    to_digits
    mov     byte [rdi], ','
    inc     rdi
    push    rdi
    mov     rsi, k_devminor
    mov     edx, 8
    call    keyword
    pop     rdi
    call    to_digits
    mov     rsi, time_mem
    mov     rdx, rdi
    sub     rdx, rsi
    jmp     .text
.link:
    cmp     byte [m_type], '2'
    jne     .names
    mov     rsi, [m_name]
    mov     rdx, [m_name + 8]
    call    .collect
    mov     rsi, s_arrow
    mov     edx, 4
    call    .more
    mov     rsi, [m_link]
    mov     rdx, [m_link + 8]
    call    .more
    jmp     .collected
.names:                                 ;(KEYWORD,KEYWORD) with "/" between
    mov     rsi, [m_name]
    mov     rdx, [m_name + 8]
    test    r12, r12
    jz      .text
    mov     qword [sub_at], out_name
    add     r13, r12                    ;its end
.part:
    mov     rsi, r12
.comma:
    cmp     r12, r13
    jae     .cut
    cmp     byte [r12], ','
    je      .cut
    inc     r12
    jmp     .comma
.cut:
    mov     rdx, r12
    sub     rdx, rsi
    call    keyword
    test    rdx, rdx
    jz      .joined
    cmp     qword [sub_at], out_name
    je      .no_slash
    push    rsi
    push    rdx
    mov     rsi, .slash
    mov     edx, 1
    call    .more
    pop     rdx
    pop     rsi
.no_slash:
    call    .more
.joined:
    inc     r12
    cmp     r12, r13
    jb      .part
.collected:
    mov     rsi, out_name
    mov     rdx, [sub_at]
    sub     rdx, rsi
    jmp     .text
.collect:
    mov     qword [sub_at], out_name
.more:                                  ;as much as there is room for
    mov     rdi, [sub_at]
    mov     rcx, out_name + NAME_CAP
    sub     rcx, rdi
    cmp     rcx, rdx
    cmova   rcx, rdx
    rep     movsb
    mov     [sub_at], rdi
    ret
section .rodata
.escapes:
    db      "a", 7, "b", 8, "f", 12, "n", 10, "r", 13, "t", 9, "v", 11, 92, 92, 0
.default:
    db      "%b %e %H:%M %Y", 0
.blank:
    db      " "
.slash:
    db      "/"
section .text

; keyword: what the rdx bytes at rsi stand for -> rsi, rdx as text and rax as a
; number
keyword:
    push    rbx
    push    r12
    push    r13
    mov     r12, rsi
    mov     r13, rdx
    mov     rbx, .table
.entry:
    mov     rdi, [rbx]
    test    rdi, rdi
    jz      .unknown
    mov     rsi, rdi
    call    length
    cmp     rdx, r13
    jne     .other
    mov     rdi, r12
    mov     rcx, rdx
    repe    cmpsb
    je      .found
.other:
    add     rbx, 16
    jmp     .entry
.found:
    call    [rbx + 8]
    jmp     .out
.unknown:
    xor     eax, eax
    xor     edx, edx
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret
.path:
    mov     rsi, [m_name]
    mov     rdx, [m_name + 8]
    xor     eax, eax
    ret
.linkpath:
    mov     rsi, [m_link]
    mov     rdx, [m_link + 8]
    xor     eax, eax
    ret
.size:
    mov     rax, [m_size]
    jmp     .decimal
.uid:
    mov     eax, [meta + M_UID]
    jmp     .decimal
.gid:
    mov     eax, [meta + M_GID]
    jmp     .decimal
.uname:
    call    user_field
    mov     r12d, [meta + M_UID]
    call    account_text
    mov     rax, r12
    ret
.gname:
    call    group_field
    mov     r12d, [meta + M_GID]
    call    account_text
    mov     rax, r12
    ret
.mtime:
    mov     rax, [m_mtime]
    jmp     .decimal
.atime:
    mov     rax, [m_mtime]              ;only pax has it
    test    dword [x_have], X_ATIME
    cmovnz  rax, [x_atime]
    jmp     .decimal
.mode:
    mov     eax, [meta + M_MODE]
    jmp     .decimal
.typeflag:
    mov     rsi, m_type
    mov     edx, 1
    movzx   eax, byte [m_type]
    ret
.devmajor:
    mov     rsi, header + H_MAJOR
    jmp     .octal
.devminor:
    mov     rsi, header + H_MINOR
    jmp     .octal
.chksum:
    mov     rsi, header + H_SUM
.octal:
    mov     ecx, 8
    call    get_octal
.decimal:
    push    rax
    mov     rdi, key_mem
    test    rax, rax
    jns     .positive
    mov     byte [rdi], '-'
    inc     rdi
    neg     rax
.positive:
    call    to_digits
    pop     rax
    mov     rsi, key_mem
    mov     rdx, rdi
    sub     rdx, rsi
    ret
section .rodata
    align   8
.table:
    dq      k_path, .path, k_name, .path, k_link, .linkpath, k_linkname, .linkpath
    dq      k_size, .size, k_uid, .uid, k_gid, .gid, k_uname, .uname, k_gname, .gname
    dq      k_mtime, .mtime, k_atime, .atime, k_mode, .mode, k_typeflag, .typeflag
    dq      k_devmajor, .devmajor, k_devminor, .devminor, k_chksum, .chksum, 0
section .text

; for include/numformat.inc, of which only the parts for whole numbers and text are
; used here
put_out:
    jmp     out_byte
integer:
    xor     eax, eax
bad_number:
partly:
too_large:
    ret
