; src/mailx.asm
;
; mailx - compose and deliver a mail message (send mode).
;
; Supported usage
;   mailx [-s SUBJECT] [-f MAILBOX] recipient...
;
; The message body is read from standard input. An RFC 5322 message is
; composed (To, Subject, and a Date header) and appended, in mbox format
; with a "From " envelope line, to a mailbox file: the -f MAILBOX when
; given, else the $MAIL mailbox, else /var/mail/<user>. This performs a
; local mbox delivery rather than handing the message to a mail transfer
; agent.
;
; A line of the body that starts with "From " would begin another message, so
; it gets a ">" in front, and so does one that has some of those already. The
; mailbox is locked with flock(2) while it changes, and gets its old size back
; when the message cannot be written completely.
;
; Interactive reading of a mailbox, the tilde escapes, Cc/Bcc, MIME, and
; handing off to an MTA are out of scope.

    %include "include/sysdefs.inc"

    %define PROG "mailx"

    %include "include/util.inc"
    %include "include/permute.inc"
    %include "include/lines.inc"

    %define SYS_FLOCK 73
    %define LOCK_EX 2
    %define SEEK_END 2
    %define MSG_CAP 65536

section .bss
    reader      resb LR_SIZE
    date_scr    resb 32

    as_days     resq 1
    as_hour     resq 1
    as_min      resq 1
    as_sec      resq 1
    as_year     resq 1
    as_mon      resq 1
    as_day      resq 1

    subject     resq 1
    mailbox     resq 1
    sender      resq 1
    box_fd      resq 1
    old_size    resq 1
    msg_len     resq 1
    msg_mem     resb MSG_CAP

section .data
    s_from      db "From ", 0
    s_to        db "To: ", 0
    s_subject   db "Subject: ", 0
    logname_pre db "LOGNAME=", 0
    user_pre    db "USER=", 0
    mail_pre    db "MAIL=", 0
    var_mail    db "/var/mail/", 0
    default_user db "user", 0
    optstring   db "f:s:", 0
    wday_names  db "SunMonTueWedThuFriSat"
    mon_names   db "JanFebMarAprMayJunJulAugSepOctNovDec"

section .text
global _start

_start:
    args_init
.options:
    mov     rdi, optstring
    call    getopt_any
    test    al, al
    jz      .parsed
    cmp     al, '?'
    je      .usage
    mov     rdx, [opt_arg]
    cmp     al, 's'
    je      .subject
    mov     [mailbox], rdx
    jmp     .options
.subject:
    mov     [subject], rdx
    jmp     .options
.parsed:
    call    next_arg
    mov     r12, rax                    ;the first recipient
    test    rax, rax
    jz      .norcpt

; sender = $LOGNAME or $USER or "user"
    mov     rdi, logname_pre
    call    variable
    jnz     .have_sender
    mov     rdi, user_pre
    call    variable
    jnz     .have_sender
    mov     rax, default_user
.have_sender:
    mov     [sender], rax

; the mailbox
    cmp     qword [mailbox], 0
    jne     .open
    mov     rdi, mail_pre
    call    variable
    jnz     .have_box
    mov     rdi, [sender]               ;/var/mail/<sender>
    call    length
    lea     rdi, [rax + 16]
    call    xalloc
    mov     rdi, rax
    mov     rsi, var_mail
    call    copy
    mov     rsi, [sender]
    call    copy
.have_box:
    mov     [mailbox], rax
.open:
    mov     eax, SYS_OPEN
    mov     rdi, [mailbox]
    mov     esi, O_WRONLY | O_CREAT | O_APPEND
    mov     edx, 0o600
    syscall
    test    rax, rax
    js      .boxfail
    mov     [box_fd], rax
.lock:
    mov     eax, SYS_FLOCK
    mov     rdi, [box_fd]
    mov     esi, LOCK_EX
    syscall
    cmp     rax, -EINTR
    je      .lock
    mov     eax, SYS_LSEEK              ;fails for what is not a file
    mov     rdi, [box_fd]
    xor     esi, esi
    mov     edx, SEEK_END
    syscall
    mov     [old_size], rax

    mov     rsi, s_from                 ;envelope: "From SENDER DATE"
    call    msg_str
    mov     rsi, [sender]
    call    msg_str
    mov     al, ' '
    call    msg_byte
    mov     eax, SYS_TIME
    xor     edi, edi
    syscall
    mov     rdi, rax
    push    r12
    call    format_asctime
    pop     r12
    mov     rsi, date_scr
    mov     edx, 24
    call    msg_buf
    mov     al, 10
    call    msg_byte

    mov     rsi, s_to
    call    msg_str
.recipient:
    mov     rsi, r12
    call    msg_str
    call    next_arg
    mov     r12, rax
    test    rax, rax
    jz      .to_done
    mov     al, ' '
    call    msg_byte
    jmp     .recipient
.to_done:
    mov     al, 10
    call    msg_byte
    cmp     qword [subject], 0
    je      .no_subject
    mov     rsi, s_subject
    call    msg_str
    mov     rsi, [subject]
    call    msg_str
    mov     al, 10
    call    msg_byte
.no_subject:
    mov     al, 10
    call    msg_byte

    xor     ebx, ebx                    ;1 once there is a line
.body:
    mov     rdi, reader
    call    lr_next
    jc      .end
    mov     ebx, 1
    mov     r12, rsi
    mov     r13, rdx
    call    is_from
    jne     .line
    mov     al, '>'
    call    msg_byte
.line:
    mov     rsi, r12
    mov     rdx, r13
    call    msg_buf
    mov     al, 10
    call    msg_byte
    jmp     .body
.end:
    mov     rax, [reader + LR_ERR]
    test    rax, rax
    js      .readfail
    test    ebx, ebx
    jnz     .separate
    mov     al, 10
    call    msg_byte
.separate:                              ;an empty line goes between messages
    mov     al, 10
    call    msg_byte
    call    msg_flush
    mov     eax, SYS_CLOSE
    mov     rdi, [box_fd]
    syscall
    test    rax, rax
    js      .boxfail
    finish  0
.readfail:
    push    rax
    call    msg_undo
    pop     rax
    xor     edi, edi
    call    warn_errno
    finish  1
.boxfail:
    mov     rdi, [mailbox]
    call    warn_errno
    finish  1
.norcpt:
    die     1, "no recipients specified"
.usage:
    usage   1, "mailx [-s SUBJECT] [-f MAILBOX] RECIPIENT..."

; variable: rax = the variable rdi, ZF set when it is not there or empty
variable:
    mov     rsi, [opt_envp]
    call    __find_env
    test    rax, rax
    jz      .out
    cmp     byte [rax], 0
.out:
    ret

length:
    xor     eax, eax
.char:
    cmp     byte [rdi + rax], 0
    je      .out
    inc     rax
    jmp     .char
.out:
    ret

; copy: the string rsi to rdi, which is left at its end
copy:
    mov     cl, [rsi]
    mov     [rdi], cl
    test    cl, cl
    jz      .out
    inc     rsi
    inc     rdi
    jmp     copy
.out:
    ret

; is_from: ZF set when the line rsi, rdx starts with "From ", or that after ">"
is_from:
    test    rdx, rdx
    jz      .no
    cmp     byte [rsi], '>'
    jne     .word
    inc     rsi
    dec     rdx
    jmp     is_from
.word:
    cmp     rdx, 5
    jb      .no
    cmp     dword [rsi], 'From'
    jne     .out
    cmp     byte [rsi + 4], ' '
.out:
    ret
.no:
    or      eax, 1
    ret

; msg_str, msg_buf, msg_byte: add the string rsi, the rdx bytes at rsi, or al to
; the message. A newline inside a string would make up a header, so it becomes
; a space.
msg_str:
    push    rbx
    mov     rbx, rsi
.char:
    mov     al, [rbx]
    inc     rbx
    test    al, al
    jz      .out
    cmp     al, 10
    jne     .put
    mov     al, ' '
.put:
    call    msg_byte
    jmp     .char
.out:
    pop     rbx
    ret

msg_buf:
    push    rbx
    push    r12
    mov     rbx, rsi
    mov     r12, rdx
.char:
    test    r12, r12
    jz      .out
    mov     al, [rbx]
    inc     rbx
    dec     r12
    call    msg_byte
    jmp     .char
.out:
    pop     r12
    pop     rbx
    ret

msg_byte:
    mov     rcx, [msg_len]
    mov     [msg_mem + rcx], al
    inc     rcx
    mov     [msg_len], rcx
    cmp     rcx, MSG_CAP
    jae     msg_flush
    ret

msg_flush:
    mov     rdi, [box_fd]
    mov     rsi, msg_mem
    mov     rdx, [msg_len]
    mov     qword [msg_len], 0
    call    write_all
    jc      .fail
    ret
.fail:
    push    rax
    call    msg_undo
    pop     rax
    jmp     _start.boxfail

; msg_undo: take what there is of the message out of the mailbox
msg_undo:
    mov     rsi, [old_size]
    test    rsi, rsi
    js      .out
    mov     eax, SYS_FTRUNCATE
    mov     rdi, [box_fd]
    syscall
.out:
    ret

;------------------------------------------------------------------
; format_asctime - render unix time rdi into date_scr as the 24-byte
; asctime "Www Mmm _D HH:MM:SS YYYY".
;------------------------------------------------------------------
format_asctime:
    push    rbx                         ;the caller keeps its buffer cursor here
    mov     rax, rdi
    xor     rdx, rdx
    mov     rcx, 86400
    div     rcx
    mov     [as_days], rax
    mov     rax, rdx
    xor     rdx, rdx
    mov     rcx, 3600
    div     rcx
    mov     [as_hour], rax
    mov     rax, rdx
    xor     rdx, rdx
    mov     rcx, 60
    div     rcx
    mov     [as_min], rax
    mov     [as_sec], rdx

    mov     r8, [as_days]               ;civil date from days
    mov     rax, r8
    add     rax, 719468
    xor     rdx, rdx
    mov     rcx, 146097
    div     rcx
    mov     r11, rax                    ;era
    mov     rsi, rdx                    ;doe
    mov     rax, rsi
    xor     rdx, rdx
    mov     rcx, 1460
    div     rcx
    mov     rbx, rax
    mov     rax, rsi
    xor     rdx, rdx
    mov     rcx, 36524
    div     rcx
    mov     r9, rsi
    sub     r9, rbx
    add     r9, rax
    mov     rax, rsi
    xor     rdx, rdx
    mov     rcx, 146096
    div     rcx
    sub     r9, rax
    mov     rax, r9
    xor     rdx, rdx
    mov     rcx, 365
    div     rcx
    mov     r10, rax                    ;yoe
    mov     rax, r11
    imul    rax, rax, 400
    add     rax, r10
    mov     r14, rax                    ;year (pre-adjust)
    mov     rax, r10
    imul    rax, rax, 365
    mov     rbx, rax
    mov     rax, r10
    xor     rdx, rdx
    mov     rcx, 4
    div     rcx
    add     rbx, rax
    mov     rax, r10
    xor     rdx, rdx
    mov     rcx, 100
    div     rcx
    sub     rbx, rax
    mov     rax, rsi
    sub     rax, rbx                    ;doy
    mov     r15, rax
    imul    rax, rax, 5
    add     rax, 2
    xor     rdx, rdx
    mov     rcx, 153
    div     rcx
    mov     rbx, rax                    ;mp
    mov     rax, rbx
    imul    rax, rax, 153
    add     rax, 2
    xor     rdx, rdx
    mov     rcx, 5
    div     rcx
    mov     rcx, r15
    sub     rcx, rax
    inc     rcx
    mov     [as_day], rcx               ;day
    mov     rax, rbx
    cmp     rax, 10
    jb      .m_lt
    sub     rax, 9
    jmp     .m_done
.m_lt:
    add     rax, 3
.m_done:
    mov     [as_mon], rax               ;month 1..12
    cmp     rax, 2
    ja      .no_inc
    inc     r14
.no_inc:
    mov     [as_year], r14

; weekday = (days + 4) % 7
    mov     rax, [as_days]
    add     rax, 4
    xor     rdx, rdx
    mov     rcx, 7
    div     rcx                         ;rdx = weekday

; format into date_scr
    mov     rdi, date_scr
    imul    rax, rdx, 3                 ;weekday name
    mov     rsi, wday_names
    add     rsi, rax
    mov     al, [rsi]
    mov     [rdi], al
    mov     al, [rsi + 1]
    mov     [rdi + 1], al
    mov     al, [rsi + 2]
    mov     [rdi + 2], al
    mov     byte [rdi + 3], ' '

    mov     rax, [as_mon]               ;month name (month-1)*3
    dec     rax
    imul    rax, rax, 3
    mov     rsi, mon_names
    add     rsi, rax
    mov     al, [rsi]
    mov     [rdi + 4], al
    mov     al, [rsi + 1]
    mov     [rdi + 5], al
    mov     al, [rsi + 2]
    mov     [rdi + 6], al
    mov     byte [rdi + 7], ' '

    mov     rax, [as_day]               ;space-padded day at 8..9
    mov     rcx, 10
    xor     rdx, rdx
    div     rcx
    test    al, al
    jnz     .day_tens
    mov     byte [rdi + 8], ' '
    jmp     .day_ones
.day_tens:
    add     al, '0'
    mov     [rdi + 8], al
.day_ones:
    add     dl, '0'
    mov     [rdi + 9], dl
    mov     byte [rdi + 10], ' '

    mov     rax, [as_hour]
    lea     rdi, [date_scr + 11]
    call    put2
    mov     byte [date_scr + 13], 58    ;colon
    mov     rax, [as_min]
    lea     rdi, [date_scr + 14]
    call    put2
    mov     byte [date_scr + 16], 58    ;colon
    mov     rax, [as_sec]
    lea     rdi, [date_scr + 17]
    call    put2
    mov     byte [date_scr + 19], ' '

    mov     rax, [as_year]
    lea     rdi, [date_scr + 20]
    call    put4
    pop     rbx
    ret

;------------------------------------------------------------------
; put2 - two zero-padded decimal digits of rax at rdi.
; put4 - four zero-padded decimal digits of rax at rdi.
;------------------------------------------------------------------
put2:
    xor     rdx, rdx
    mov     rcx, 10
    div     rcx
    add     al, '0'
    mov     [rdi], al
    add     dl, '0'
    mov     [rdi + 1], dl
    ret

put4:
    xor     rdx, rdx
    mov     rcx, 1000
    div     rcx
    add     al, '0'
    mov     [rdi], al
    mov     rax, rdx
    xor     rdx, rdx
    mov     rcx, 100
    div     rcx
    add     al, '0'
    mov     [rdi + 1], al
    mov     rax, rdx
    xor     rdx, rdx
    mov     rcx, 10
    div     rcx
    add     al, '0'
    mov     [rdi + 2], al
    add     dl, '0'
    mov     [rdi + 3], dl
    ret
