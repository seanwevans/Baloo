; include/datefmt.inc -- write the time that local_time took apart as text.
;
;   date_text   rsi = format as for strftime -> [date_out] = the text, with a 0
;               after it; rdx = its length. Names are in English. A "-" or "_"
;               after the "%" leaves out the zeros in front of a number, or
;               writes spaces for them. Text over 1000 characters is cut short,
;               and what is not known stays as it is.
;
; Call local_time first. Preserves rbx, rbp and r12-r15. Needs include/util.inc
; and include/timezone.inc.

    %ifndef BALOO_DATEFMT_INC
    %define BALOO_DATEFMT_INC

    %define DATE_CAP 1000

section .bss
    date_out    resb DATE_CAP + 64
    date_time   resq 1                  ;for %s: the caller can store it here
    date_pad    resb 1

section .rodata
    df_days     db "Sunday", 0, "Monday", 0, "Tuesday", 0, "Wednesday", 0
    db "Thursday", 0, "Friday", 0, "Saturday", 0
    df_months   db "January", 0, "February", 0, "March", 0, "April", 0, "May", 0
    db "June", 0, "July", 0, "August", 0, "September", 0
    db "October", 0, "November", 0, "December", 0
    df_c        db "%a %b %e %H:%M:%S %Y", 0
    df_d        db "%m/%d/%y", 0
    df_f        db "%Y-%m-%d", 0
    df_r        db "%I:%M:%S %p", 0
    df_r24      db "%H:%M", 0
    df_t        db "%H:%M:%S", 0

section .text

; rbx = format, r12 = the end of the text
date_text:
    push    rbx
    push    r12
    mov     rbx, rsi
    mov     r12, date_out
    call    .format
    mov     byte [r12], 0
    mov     rdx, r12
    sub     rdx, date_out
    pop     r12
    pop     rbx
    ret

.next:
    mov     [r12], al
    inc     r12
.format:
    movzx   eax, byte [rbx]
    inc     rbx
    test    al, al
    jz      .done
    cmp     r12, date_out + DATE_CAP
    jae     .done
    cmp     al, '%'
    jne     .next
    mov     byte [date_pad], 0
    cmp     byte [rbx], '-'
    je      .flag
    cmp     byte [rbx], '_'
    jne     .letter
.flag:
    mov     al, [rbx]
    mov     [date_pad], al
    inc     rbx
.letter:
    movzx   eax, byte [rbx]
    test    al, al
    jz      .percent
    inc     rbx
    call    .convert
    jmp     .format
.percent:
    mov     al, '%'
    jmp     .next
.done:
    ret

.convert:
    mov     edx, 2                      ;digits
    mov     cl, '0'                     ;in front of them
    cmp     al, '%'
    je      .char
    cmp     al, 'n'
    je      .newline
    cmp     al, 't'
    je      .tab
    cmp     al, 'a'
    je      .day_short
    cmp     al, 'A'
    je      .day
    cmp     al, 'b'
    je      .month_short
    cmp     al, 'h'
    je      .month_short
    cmp     al, 'B'
    je      .month
    cmp     al, 'p'
    je      .half
    cmp     al, 'P'
    je      .half_small
    cmp     al, 'Z'
    je      .zone
    cmp     al, 'z'
    je      .offset
    mov     rsi, df_c
    cmp     al, 'c'
    je      .again
    mov     rsi, df_d
    cmp     al, 'D'
    je      .again
    cmp     al, 'x'
    je      .again
    mov     rsi, df_f
    cmp     al, 'F'
    je      .again
    mov     rsi, df_r
    cmp     al, 'r'
    je      .again
    mov     rsi, df_r24
    cmp     al, 'R'
    je      .again
    mov     rsi, df_t
    cmp     al, 'T'
    je      .again
    cmp     al, 'X'
    je      .again
    mov     r8d, eax
    mov     rax, [cv_mon]
    cmp     r8b, 'm'
    je      .number
    mov     rax, [cv_day]
    cmp     r8b, 'd'
    je      .number
    mov     rax, [cv_hour]
    cmp     r8b, 'H'
    je      .number
    mov     rax, [cv_min]
    cmp     r8b, 'M'
    je      .number
    mov     rax, [cv_sec]
    cmp     r8b, 'S'
    je      .number
    mov     cl, ' '
    mov     rax, [cv_day]
    cmp     r8b, 'e'
    je      .number
    mov     rax, [cv_hour]
    cmp     r8b, 'k'
    je      .number
    cmp     r8b, 'l'
    je      .twelve
    mov     cl, '0'
    cmp     r8b, 'I'
    je      .twelve
    mov     edx, 1
    mov     rax, [cv_year]
    cmp     r8b, 'Y'
    je      .number
    mov     rax, [date_time]
    cmp     r8b, 's'
    je      .number
    mov     rax, [cv_wday]
    cmp     r8b, 'w'
    je      .number
    cmp     r8b, 'u'
    je      .iso_day
    mov     edx, 3
    mov     rax, [cv_yday]
    inc     rax
    cmp     r8b, 'j'
    je      .number
    cmp     r8b, 'U'
    je      .week_sunday
    cmp     r8b, 'W'
    je      .week_monday
    mov     rax, [cv_year]
    cqo
    mov     edi, 100
    idiv    rdi
    cmp     r8b, 'C'
    je      .two
    xchg    rax, rdx
    cmp     r8b, 'y'
    je      .two
    mov     byte [r12], '%'             ;not known
    inc     r12
    mov     eax, r8d
.char:
    mov     [r12], al
    inc     r12
    ret
.newline:
    mov     al, 10
    jmp     .char
.tab:
    mov     al, 9
    jmp     .char
.iso_day:
    test    rax, rax
    jnz     .number
    mov     eax, 7
    jmp     .number
.twelve:
    mov     rax, [cv_hour]
    test    eax, eax
    jnz     .not_zero
    mov     eax, 12
.not_zero:
    cmp     eax, 12
    jbe     .number
    sub     eax, 12
    jmp     .number
.week_monday:
    mov     rax, [cv_wday]
    add     eax, 6
    xor     edx, edx
    mov     edi, 7
    div     edi
    mov     eax, edx
    jmp     .week
.week_sunday:
    mov     rax, [cv_wday]
.week:                                  ;(day of the year + 7 - weekday) / 7
    neg     rax
    add     rax, [cv_yday]
    add     rax, 7
    xor     edx, edx
    mov     edi, 7
    div     rdi
.two:
    mov     edx, 2

.number:                                ;rax with rdx digits, cl in front
    cmp     byte [date_pad], '_'
    jne     .pad_known
    mov     cl, ' '
.pad_known:
    test    rax, rax
    jns     .positive
    mov     byte [r12], '-'
    inc     r12
    neg     rax
.positive:
    push    rdx
    push    rcx
    call    fmt_uint
    pop     rcx
    pop     rax
    cmp     byte [date_pad], '-'
    je      .copy
.fill:
    cmp     rax, rdx
    jbe     .copy
    mov     [r12], cl
    inc     r12
    dec     rax
    jmp     .fill
.copy:                                  ;rsi, rdx
    mov     rcx, rdx
    mov     rdi, r12
    rep     movsb
    mov     r12, rdi
    ret

.again:                                 ;another format inside this one
    push    rbx
    mov     rbx, rsi
    call    .format
    pop     rbx
    ret

.day_short:
    mov     edx, 3
    jmp     .day_name
.day:
    xor     edx, edx
.day_name:
    mov     rsi, df_days
    mov     rcx, [cv_wday]
    jmp     .name
.month_short:
    mov     edx, 3
    jmp     .month_name
.month:
    xor     edx, edx
.month_name:
    mov     rsi, df_months
    mov     rcx, [cv_mon]
    dec     rcx
.name:                                  ;name rcx of the list rsi, or rdx of it
    jrcxz   .found
.skip:
    lodsb
    test    al, al
    jnz     .skip
    dec     rcx
    jmp     .name
.found:
    test    edx, edx
    jnz     .copy
.string:
    lodsb
    test    al, al
    jz      .done
    mov     [r12], al
    inc     r12
    jmp     .string
.half:
    mov     ah, 0
    jmp     .which
.half_small:
    mov     ah, 32
.which:
    mov     al, 'A'
    cmp     qword [cv_hour], 12
    jb      .morning
    mov     al, 'P'
.morning:
    or      al, ah
    mov     [r12], al
    mov     al, 'M'
    or      al, ah
    mov     [r12 + 1], al
    add     r12, 2
    ret
.zone:
    mov     rsi, [cur_abbr]
    jmp     .string
.offset:
    mov     byte [r12], '+'
    mov     rax, [cur_off]
    test    rax, rax
    jns     .east
    mov     byte [r12], '-'
    neg     rax
.east:
    inc     r12
    xor     edx, edx
    mov     ecx, 3600
    div     ecx
    push    rdx
    mov     cl, '0'
    mov     edx, 2
    call    .number
    pop     rax
    xor     edx, edx
    mov     ecx, 60
    div     ecx
    mov     cl, '0'
    mov     edx, 2
    jmp     .number

    %endif
