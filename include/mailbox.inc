; include/mailbox.inc -- text, messages and addresses for mailx.
;
;   gb_byte     rdi = buffer, al = byte: a struct GB that grows
;   gb_buf      rdi = buffer, rsi, rdx = text
;   gb_str      rdi = buffer, rsi = string
;   gb_num      rdi = buffer, rax = number
;   gb_end      rdi = buffer -> rax = its text, with a 0 after it
;               These preserve all registers (but for the result).
;   balloc      rdi = bytes -> rax, zeroed, for what is never freed
;   str_dup     rsi = string -> rax = a copy
;   str_dupn    rsi, rdx = text -> rax = a copy
;   same_text   rdi, rsi = strings: ZF when equal but for ASCII case
;   find_text   rdi = string, rsi = part: ZF when it is in there, in any case
;   tab_find    rdi = table, rsi = name -> rax = its entry, or 0
;   tab_set     rdi = table, rsi = name, rdx = value -> CF when it is full
;   tab_del     rdi = table, rsi = name -> CF when it is not there
;   split_box   rsi, rdx = mailbox -> [msgs], [msg_count]
;   parse_msg   rbx = message with MS.start and MS.len: find its parts
;   get_header  rbx = message, rsi = name -> rax = the field on one line, or 0
;   put_msg     rbx = message, rdi = buffer, ecx = PM_...
;   next_addr   rsi = list of addresses -> rax = the next address without a name
;               and comments, rdx = that with them, or CF; rsi = after it
;   sender_of   rbx = message -> rax = address in "From:" or the envelope

    %ifndef BALOO_MAILBOX_INC
    %define BALOO_MAILBOX_INC

    struc   GB
.ptr:
    resq 1
.len:
    resq 1
.cap:
    resq 1
.size_of:
    endstruc

    struc   MS
.start:
    resq 1
.len:
    resq 1
.header:                                ;after the "From " line
    resq 1
.body:                                  ;after the empty line
    resq 1
.lines:
    resq 1
.flags:
    resq 1
.size_of:
    endstruc

    %define F_READ 1
    %define F_NEW 2
    %define F_DELETED 4
    %define F_SAVED 8
    %define F_MBOX 16
    %define F_HOLD 32
    %define F_MARK 64
    %define F_TOUCH 128                 ;goes to mbox like those that were read
    %define F_EDITED 256

    %define PM_FROM 1                   ;with the "From " line
    %define PM_FILTER 2                 ;without the fields nobody wants
    %define PM_BODY 4                   ;only the text
    %define PM_STATUS 8                 ;a new "Status:" field
    %define PM_ALL (PM_FROM | PM_STATUS)

    %define TABLE_MAX 512
    struc   TABLE
.count:
    resq 1
.entries:
    resq 2 * TABLE_MAX
.size_of:
    endstruc

    %define ARENA 0x100000

section .bss
    arena       resq 1
    arena_left  resq 1
    msgs        resq 1
    msg_count   resq 1
    ignored     resb TABLE.size_of
    retained    resb TABLE.size_of
    indent      resq 1                  ;before each line of put_msg, or 0

section .rodata
    h_status    db "status", 0
    h_from      db "from", 0
    status_text db "Status: ", 0

section .text

gb_buf:
    push    rax
    push    rcx
    push    rdx
    push    rsi
    push    rdi
    push    r8
    push    r9
    push    r10
    push    r11
    mov     r8, rdi
    mov     rax, [r8 + GB.len]
    lea     rax, [rax + rdx + 1]        ;room for a 0
    cmp     rax, [r8 + GB.cap]
    jbe     .fits
    push    rsi
    push    rdx
    push    r8
    lea     rdi, [rax*2 + 4096]
    push    rdi
    call    xalloc
    pop     rcx
    pop     r8
    mov     r9, [r8 + GB.ptr]
    mov     r10, [r8 + GB.cap]
    mov     [r8 + GB.ptr], rax
    mov     [r8 + GB.cap], rcx
    mov     rdi, rax
    mov     rsi, r9
    mov     rcx, [r8 + GB.len]
    rep     movsb
    test    r9, r9
    jz      .moved
    push    r8
    mov     eax, 11                     ;munmap
    mov     rdi, r9
    mov     rsi, r10
    syscall
    pop     r8
.moved:
    pop     rdx
    pop     rsi
.fits:
    mov     rdi, [r8 + GB.ptr]
    add     rdi, [r8 + GB.len]
    mov     rcx, rdx
    rep     movsb
    add     [r8 + GB.len], rdx
    pop     r11
    pop     r10
    pop     r9
    pop     r8
    pop     rdi
    pop     rsi
    pop     rdx
    pop     rcx
    pop     rax
    ret

gb_byte:
    push    rcx
    mov     rcx, [rdi + GB.len]
    inc     rcx
    cmp     rcx, [rdi + GB.cap]
    jae     .grow
    push    rdx
    mov     rdx, [rdi + GB.ptr]
    mov     [rdx + rcx - 1], al
    mov     [rdi + GB.len], rcx
    pop     rdx
    pop     rcx
    ret
.grow:
    pop     rcx
    push    rsi
    push    rdx
    push    rax
    mov     rsi, rsp
    mov     edx, 1
    call    gb_buf
    pop     rax
    pop     rdx
    pop     rsi
    ret

gb_str:
    push    rdx
    xor     edx, edx
.length:
    cmp     byte [rsi + rdx], 0
    je      .known
    inc     rdx
    jmp     .length
.known:
    call    gb_buf
    pop     rdx
    ret

gb_num:
    push    rax
    push    rcx
    push    rdx
    push    rsi
    push    rdi
    push    r8
    push    r9
    push    r10
    push    r11
    call    fmt_uint
    mov     rdi, [rsp + 32]
    call    gb_buf
    pop     r11
    pop     r10
    pop     r9
    pop     r8
    pop     rdi
    pop     rsi
    pop     rdx
    pop     rcx
    pop     rax
    ret

gb_end:
    push    rdx
    xor     eax, eax
    call    gb_byte
    dec     qword [rdi + GB.len]
    mov     rax, [rdi + GB.ptr]
    pop     rdx
    ret

balloc:
    add     rdi, 15
    and     rdi, -16
    cmp     rdi, ARENA / 4
    ja      xalloc
    cmp     rdi, [arena_left]
    jbe     .take
    push    rdi
    mov     edi, ARENA
    call    xalloc
    mov     [arena], rax
    mov     qword [arena_left], ARENA
    pop     rdi
.take:
    mov     rax, [arena]
    add     [arena], rdi
    sub     [arena_left], rdi
    ret

str_dup:
    xor     edx, edx
.length:
    cmp     byte [rsi + rdx], 0
    je      str_dupn
    inc     rdx
    jmp     .length
str_dupn:
    push    rsi
    push    rdx
    lea     rdi, [rdx + 1]
    call    balloc
    pop     rcx
    pop     rsi
    mov     rdi, rax
    rep     movsb
    ret

lower:                                  ;al
    cmp     al, 'A'
    jb      .out
    cmp     al, 'Z'
    ja      .out
    or      al, 32
.out:
    ret

same_text:
    push    rcx
    push    rsi
    push    rdi
.char:
    mov     al, [rsi]
    call    lower
    mov     cl, al
    mov     al, [rdi]
    call    lower
    cmp     al, cl
    jne     .out
    inc     rsi
    inc     rdi
    test    al, al
    jnz     .char
.out:
    pop     rdi
    pop     rsi
    pop     rcx
    ret

find_text:
    push    rdi
    push    rcx
.place:
    xor     ecx, ecx
.char:
    mov     al, [rsi + rcx]
    call    lower
    test    al, al
    jz      .out                        ;ZF is set
    mov     dl, al
    mov     al, [rdi + rcx]
    call    lower
    inc     rcx
    cmp     al, dl
    je      .char
    inc     rdi
    cmp     byte [rdi - 1], 0
    jne     .place
    or      eax, 1
.out:
    pop     rcx
    pop     rdi
    ret

tab_find:
    push    rbx
    push    r12
    lea     rbx, [rdi + TABLE.entries]
    mov     r12, [rdi + TABLE.count]
.next:
    dec     r12
    js      .none
    mov     rdi, [rbx]
    add     rbx, 16
    call    streq
    jne     .next
    lea     rax, [rbx - 16]
    pop     r12
    pop     rbx
    ret
.none:
    xor     eax, eax
    pop     r12
    pop     rbx
    ret

tab_set:
    push    rbx
    push    rsi
    push    rdx
    mov     rbx, rdi
    call    tab_find
    test    rax, rax
    jnz     .value
    mov     rcx, [rbx + TABLE.count]
    cmp     rcx, TABLE_MAX
    jae     .full
    inc     qword [rbx + TABLE.count]
    shl     rcx, 4
    lea     rbx, [rbx + rcx + TABLE.entries]
    mov     rsi, [rsp + 8]
    call    str_dup
    mov     [rbx], rax
    mov     rax, rbx
.value:
    pop     rdx
    mov     [rax + 8], rdx
    pop     rsi
    pop     rbx
    clc
    ret
.full:
    pop     rdx
    pop     rsi
    pop     rbx
    stc
    ret

tab_del:
    push    rdi
    call    tab_find
    pop     rdi
    test    rax, rax
    jz      .none
    dec     qword [rdi + TABLE.count]
    mov     rcx, [rdi + TABLE.count]
    shl     rcx, 4
    lea     rcx, [rdi + rcx + TABLE.entries]
.move:                                  ;keep the order
    cmp     rax, rcx
    jae     .out
    movups  xmm0, [rax + 16]
    movups  [rax], xmm0
    add     rax, 16
    jmp     .move
.none:
    stc
    ret
.out:
    clc
    ret

; at_envelope: ZF when "From " is at rsi, before rdx
at_envelope:
    lea     rax, [rsi + 5]
    cmp     rax, rdx
    ja      .no
    cmp     dword [rsi], 'From'
    jne     .out
    cmp     byte [rsi + 4], ' '
.out:
    ret
.no:
    or      eax, 1
    ret

; split_box: a message begins with "From " at the start or after an empty line.
; rbx = message, r12 = the text, r13 = its end, r14 = start of the message
split_box:
    push    rbx
    push    r12
    push    r13
    push    r14
    mov     r12, rsi
    lea     r13, [rsi + rdx]
    xor     ebx, ebx                    ;count them first
    mov     qword [msgs], 0
.pass:
    mov     rsi, r12
    xor     r14d, r14d
    mov     eax, 1                      ;the line before is empty
.line:
    cmp     rsi, r13
    jae     .last
    test    eax, eax
    jz      .inside
    mov     rdx, r13
    call    at_envelope
    jne     .inside
    call    .finish
    mov     r14, rsi
.inside:
    test    r14, r14                    ;what comes before the first one is lost
    jnz     .known
    mov     r14, rsi
.known:
    mov     rdi, rsi
    mov     rcx, r13
    sub     rcx, rsi
    mov     al, 10
    repne   scasb
    lea     rax, [rsi + 1]
    cmp     rax, rdi                    ;only a newline
    sete    al
    movzx   eax, al
    mov     rsi, rdi
    jmp     .line
.last:
    call    .finish
    cmp     qword [msgs], 0
    jne     .out
    mov     [msg_count], rbx
    lea     rdi, [rbx + 1]
    imul    rdi, rdi, MS.size_of
    call    xalloc
    mov     [msgs], rax
    mov     rbx, rax
    jmp     .pass
.out:
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret
.finish:                                ;the message from r14 to rsi
    test    r14, r14
    jz      .done
    cmp     qword [msgs], 0
    jne     .fill
    inc     rbx
.done:
    ret
.fill:
    mov     [rbx + MS.start], r14
    mov     rax, rsi
    sub     rax, r14
    mov     [rbx + MS.len], rax
    push    rsi
    call    parse_msg
    call    read_status
    pop     rsi
    add     rbx, MS.size_of
    ret

parse_msg:
    push    r12
    mov     rsi, [rbx + MS.start]
    mov     r12, rsi
    add     r12, [rbx + MS.len]
    mov     rdx, r12
    call    at_envelope
    jne     .header
    call    skip_line
.header:
    mov     [rbx + MS.header], rsi
.field:
    cmp     rsi, r12
    jae     .body
    cmp     byte [rsi], 10
    je      .empty
    call    skip_line
    jmp     .field
.empty:
    inc     rsi
.body:
    mov     [rbx + MS.body], rsi
    mov     rsi, [rbx + MS.start]
    xor     ecx, ecx
.count:
    cmp     rsi, r12
    jae     .counted
    call    skip_line
    inc     rcx
    jmp     .count
.counted:
    mov     [rbx + MS.lines], rcx
    pop     r12
    ret

; skip_line: rsi goes to the next line, or to r12
skip_line:
    cmp     rsi, r12
    jae     .out
    inc     rsi
    cmp     byte [rsi - 1], 10
    jne     skip_line
.out:
    ret

read_status:
    mov     rsi, h_status
    call    get_header
    mov     ecx, F_NEW
    test    rax, rax
    jz      .set
.char:
    mov     dl, [rax]
    inc     rax
    test    dl, dl
    jz      .set
    cmp     dl, 'R'
    jne     .old
    or      ecx, F_READ
.old:
    cmp     dl, 'O'
    jne     .char
    and     ecx, ~F_NEW
    jmp     .char
.set:
    mov     [rbx + MS.flags], rcx
    ret

; is_field: ZF when the line at rsi is the field rdi, and then rdx is behind the
; colon
is_field:
    xor     ecx, ecx
.char:
    mov     dl, [rdi + rcx]
    mov     al, [rsi + rcx]
    call    lower
    test    dl, dl
    jz      .colon
    cmp     al, dl
    jne     .out
    inc     rcx
    jmp     .char
.colon:
    lea     rdx, [rsi + rcx + 1]
    cmp     al, ':'
.out:
    ret

get_header:
    push    r12
    push    r13
    push    r14
    sub     rsp, 32
    mov     r13, rsi
    mov     r12, [rbx + MS.body]
    mov     rsi, [rbx + MS.header]
.field:
    cmp     rsi, r12
    jae     .none
    mov     rdi, r13
    call    is_field
    je      .found
    call    skip_line
    jmp     .field
.none:
    xor     eax, eax
    jmp     .out
.found:
    pxor    xmm0, xmm0
    movups  [rsp], xmm0
    movups  [rsp + 16], xmm0
    mov     rdi, rsp
    mov     rsi, rdx
.blank:                                 ;those at the start of a line go away
    cmp     rsi, r12
    jae     .end
    mov     al, [rsi]
    cmp     al, ' '
    je      .skip
    cmp     al, 9
    jne     .char
.skip:
    inc     rsi
    jmp     .blank
.char:
    cmp     rsi, r12
    jae     .end
    lodsb
    cmp     al, 10
    je      .newline
    cmp     al, 13
    je      .char
    call    gb_byte
    jmp     .char
.newline:                               ;does it go on?
    cmp     rsi, r12
    jae     .end
    mov     al, [rsi]
    cmp     al, ' '
    je      .more
    cmp     al, 9
    jne     .end
.more:
    mov     al, ' '
    call    gb_byte
    jmp     .blank
.end:
    call    gb_end
    mov     rsi, rax
    call    str_dup
    mov     r14, rax
    mov     eax, 11                     ;munmap
    mov     rdi, [rsp + GB.ptr]
    mov     rsi, [rsp + GB.cap]
    syscall
    mov     rax, r14
.out:
    add     rsp, 32
    pop     r14
    pop     r13
    pop     r12
    ret

; put_msg: r12 = end, r13 = buffer, r14 = PM_..., r15 = 1 when there was a status
put_msg:
    push    r12
    push    r13
    push    r14
    push    r15
    mov     r13, rdi
    mov     r14d, ecx
    xor     r15d, r15d
    test    r14d, PM_BODY
    jnz     .text
    test    r14d, PM_FROM
    jz      .fields
    mov     rsi, [rbx + MS.start]
    mov     r12, [rbx + MS.header]
    cmp     rsi, r12
    jae     .fields
    call    .line
.fields:
    mov     r12, [rbx + MS.body]
    mov     rsi, [rbx + MS.header]
.field:
    cmp     rsi, r12
    jae     .fields_end                 ;there is no empty line
    cmp     byte [rsi], 10
    je      .fields_end
    mov     rdi, h_status
    call    is_field
    jne     .other
    test    r14d, PM_STATUS
    jz      .other
    test    r15d, r15d
    jnz     .drop
    mov     r15d, 1
    test    r14d, PM_FILTER
    jz      .new_status
    call    wanted_field
    jc      .drop
.new_status:
    push    rsi
    call    .status
    pop     rsi
    jmp     .drop
.other:
    test    r14d, PM_FILTER
    jz      .keep
    call    wanted_field
    jc      .drop
.keep:
    call    .line
    jmp     .more
.drop:
    call    skip_line
.more:                                  ;the lines that belong to it, too
    cmp     rsi, r12
    jae     .fields_end
    cmp     byte [rsi], ' '
    je      .again
    cmp     byte [rsi], 9
    jne     .field
.again:
    test    r14d, PM_FILTER
    jz      .keep
    test    eax, eax                    ;.line leaves 1
    jnz     .keep
    jmp     .drop
.fields_end:
    push    rsi
    test    r14d, PM_STATUS
    jz      .no_status
    test    r15d, r15d
    jnz     .no_status
    test    r14d, PM_FILTER
    jz      .add_status
    mov     rsi, status_text
    call    wanted_field
    jc      .no_status
.add_status:
    call    .status
.no_status:
    pop     rsi
    cmp     rsi, r12
    jae     .text
    call    .line
.text:
    mov     rsi, [rbx + MS.body]
    mov     r12, [rbx + MS.start]
    add     r12, [rbx + MS.len]
.body:
    cmp     rsi, r12
    jae     .out
    call    .line
    jmp     .body
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    ret

.line:                                  ;one line at rsi, with the indent
    mov     rdi, r13
    push    rsi
    mov     rsi, [indent]
    test    rsi, rsi
    jz      .plain
    call    gb_str
.plain:
    mov     rsi, [rsp]
    call    skip_line
    mov     rdx, rsi
    xchg    rsi, [rsp]
    sub     rdx, rsi
    call    gb_buf
    pop     rsi
    mov     eax, 1
    ret

.status:                                ;"Status: RO"
    mov     rcx, [rbx + MS.flags]
    mov     eax, ecx
    and     eax, F_READ | F_NEW
    cmp     eax, F_NEW
    je      .none
    mov     rdi, r13
    mov     rsi, [indent]
    test    rsi, rsi
    jz      .name
    call    gb_str
.name:
    mov     rsi, status_text
    call    gb_str
    test    ecx, F_READ
    jz      .old
    mov     al, 'R'
    call    gb_byte
.old:
    test    ecx, F_NEW
    jnz     .end
    mov     al, 'O'
    call    gb_byte
.end:
    mov     al, 10
    call    gb_byte
.none:
    xor     eax, eax
    ret

; wanted_field: CF when the field at rsi is not to be shown; eax = 0 then
wanted_field:
    push    rsi
    sub     rsp, 128
    mov     rdi, rsp
    lea     rcx, [rsp + 127]
.char:
    lodsb
    call    lower
    cmp     al, ':'
    je      .named
    cmp     al, 10
    je      .named
    stosb
    cmp     rdi, rcx
    jb      .char
.named:
    mov     byte [rdi], 0
    mov     rsi, rsp
    mov     rdi, retained
    cmp     qword [retained + TABLE.count], 0
    jne     .retained
    mov     rdi, ignored
    call    tab_find
    cmp     rax, 1                      ;CF when it is not there
    cmc
    jmp     .out
.retained:
    call    tab_find
    cmp     rax, 1
.out:
    mov     eax, 0
    lea     rsp, [rsp + 128]
    pop     rsi
    ret

; next_addr: rbx = where the address begins, r12 = the address, r13 = in <>,
; r14 = depth of comments
next_addr:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
.skip:
    mov     al, [rsi]
    test    al, al
    jz      .none
    inc     rsi
    cmp     al, ','
    je      .skip
    cmp     al, ' '
    je      .skip
    cmp     al, 9
    je      .skip
    cmp     al, 10
    je      .skip
    lea     rbx, [rsi - 1]
    mov     rdi, rbx
    xor     edx, edx
.length:
    cmp     byte [rdi + rdx], 0
    lea     rdx, [rdx + 1]
    jne     .length
    push    rdx
    lea     rdi, [rdx + 1]
    call    balloc
    pop     rdx
    mov     r12, rax
    mov     rdi, rax
    mov     rsi, rbx
    xor     r13d, r13d
    xor     r14d, r14d
    xor     r15d, r15d                  ;after "<...>"
.char:
    mov     al, [rsi]
    test    al, al
    jz      .end
    inc     rsi
    cmp     al, '('
    je      .open
    cmp     al, ')'
    je      .close
    test    r14d, r14d
    jnz     .char
    cmp     al, '"'
    je      .quoted
    cmp     al, '<'
    je      .angle
    cmp     al, '>'
    je      .angle_end
    test    r13d, r13d
    jnz     .put
    cmp     al, ','
    je      .comma
    cmp     al, ' '
    je      .space
    cmp     al, 9
    je      .space
    cmp     al, 10
    je      .space
    test    r15d, r15d
    jnz     .char
.put:
    stosb
    jmp     .char
.open:
    inc     r14d
    jmp     .char
.close:
    sub     r14d, 1
    adc     r14d, 0
    jmp     .char
.angle:
    mov     rdi, r12
    mov     r13d, 1
    jmp     .char
.angle_end:
    xor     r13d, r13d
    mov     r15d, 1
    jmp     .char
.quoted:                                ;a name, or a part of the address
    test    r15d, r15d
    jnz     .in_quotes
    stosb
.in_quotes:
    mov     al, [rsi]
    test    al, al
    jz      .end
    inc     rsi
    test    r15d, r15d
    jnz     .unput
    stosb
.unput:
    cmp     al, '\'
    jne     .quote_end
    cmp     byte [rsi], 0
    je      .end
    movsb
    jmp     .in_quotes
.quote_end:
    cmp     al, '"'
    jne     .in_quotes
    jmp     .char
; A space ends "bob carl", but not "Bob C <bob>", "bob (Bob)" or "bob at x"
.space:
    push    rsi
.look:
    mov     al, [rsi]
    inc     rsi
    test    al, al
    jz      .single
    cmp     al, ','
    je      .single
    cmp     al, '<'
    je      .name
    jmp     .look
.name:
    pop     rsi
    test    r15d, r15d
    jnz     .char
    mov     al, ' '
    stosb
    jmp     .char
.single:
    pop     rsi
.blanks:
    mov     al, [rsi]
    inc     rsi
    cmp     al, ' '
    je      .blanks
    cmp     al, 9
    je      .blanks
    dec     rsi
    cmp     al, '('
    je      .char
    test    al, al
    jz      .end
    jmp     .ended
.comma:
    dec     rsi
.ended:
.end:
    mov     byte [rdi], 0
    push    rsi
    mov     rdx, rsi
.trim:
    cmp     rdx, rbx
    jbe     .trimmed
    cmp     byte [rdx - 1], ' '
    ja      .trimmed
    dec     rdx
    jmp     .trim
.trimmed:
    sub     rdx, rbx
    mov     rsi, rbx
    call    str_dupn
    mov     rdx, rax
    pop     rsi
    mov     rax, r12
    clc
    jmp     .out
.none:
    stc
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

sender_of:
    mov     rsi, h_from
    call    get_header
    test    rax, rax
    jz      envelope_of
    mov     rsi, rax
    call    next_addr
    jc      envelope_of
    ret
envelope_of:
    mov     rsi, [rbx + MS.start]
    mov     rcx, [rbx + MS.header]
    mov     rdx, rcx
    call    at_envelope
    mov     edx, 0
    jne     .none
    add     rsi, 5
.char:
    lea     rax, [rsi + rdx]
    cmp     rax, rcx
    jae     .none
    cmp     byte [rax], ' '
    jbe     .none
    inc     rdx
    jmp     .char
.none:
    jmp     str_dupn

    %endif
