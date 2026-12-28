; src/touch.asm -- touch(1): create files, and set their times.
; Usage: touch [-achm] [-r REF | -t [[CC]YY]MMDDhhmm[.SS] | -d DATE] FILE...
;   -a, -m  only the access or the modification time
;   -c      do not create files
;   -h      change a link itself instead of what it points to
;   -r      use the times of REF instead of the current time
;   -d      YYYY-MM-DD, YYYY-MM-DDThh:mm[:SS[.FRACTION]] with an optional Z, a
;           space instead of the T, or @SECONDS[.FRACTION] since 1970
;
; FILE can be "-" for standard output. Dates are in
; the local time zone, as TZ says, but for one with a Z, which is in UTC.

    %include "include/sysdefs.inc"

    %define PROG "touch"

    %include "include/util.inc"
    %include "include/permute.inc"
    %include "include/timezone.inc"

    %define UTIME_NOW 0x3FFFFFFF
    %define UTIME_OMIT 0x3FFFFFFE
    %define AT_SYMLINK_NOFOLLOW 0x100
    %define O_NONBLOCK 0x800
    %define ST_ATIME 72
    %define ST_MTIME 88

section .bss
    times_new   resq 4                  ;access and modification time
    stat_buf    resb 144
    year        resq 1
    month       resq 1
    day         resq 1
    hour        resq 1
    minute      resq 1
    second      resq 1
    fraction    resq 1
    is_utc      resb 1                  ;there is a Z
    opt_a       resb 1
    opt_c       resb 1
    opt_h       resb 1
    opt_m       resb 1
    status      resb 1

section .rodata
    optstring   db "achmd:r:t:", 0
    month_days  db 31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31

section .text
global _start

_start:
    args_init
    mov     rdi, [opt_envp]
    call    tz_init
    mov     qword [times_new + 8], UTIME_NOW
    mov     qword [times_new + 24], UTIME_NOW
.options:
    mov     rdi, optstring
    call    getopt_any
    test    al, al
    jz      .parsed
    mov     rdi, [opt_arg]
    mov     rcx, opt_a
    cmp     al, 'a'
    je      .flag
    mov     rcx, opt_c
    cmp     al, 'c'
    je      .flag
    mov     rcx, opt_h
    cmp     al, 'h'
    je      .flag
    mov     rcx, opt_m
    cmp     al, 'm'
    je      .flag
    cmp     al, 'r'
    je      .reference
    cmp     al, 't'
    je      .stamp
    cmp     al, 'd'
    jne     .usage
    call    parse_date
    jmp     .set
.stamp:
    call    parse_stamp
.set:
    jc      .baddate
    mov     [times_new], rax
    mov     [times_new + 16], rax
    mov     [times_new + 8], rdx
    mov     [times_new + 24], rdx
    jmp     .options
.flag:
    mov     byte [rcx], 1
    jmp     .options
.reference:
    mov     rbx, rdi
    mov     eax, SYS_STAT
    mov     rsi, stat_buf
    syscall
    test    rax, rax
    js      .badref
    mov     rsi, stat_buf + ST_ATIME
    mov     rdi, times_new
    mov     ecx, 4
    rep     movsq
    jmp     .options

.parsed:
    mov     al, [opt_a]
    cmp     al, [opt_m]                 ;both or neither: change both
    je      .files
    mov     ecx, 8
    test    al, al
    jz      .omit
    mov     ecx, 24
.omit:
    mov     qword [times_new + rcx], UTIME_OMIT
.files:
    call    next_arg
    test    rax, rax
    jz      .usage
.file:
    mov     rbx, rax
    xor     r10d, r10d
    cmp     word [rbx], '-'
    je      .stdout
    mov     al, [opt_c]
    or      al, [opt_h]
    jnz     .change
    mov     eax, SYS_OPEN               ;without waiting for a named pipe
    mov     rdi, rbx
    mov     esi, O_WRONLY | O_CREAT | O_NONBLOCK
    mov     edx, 0o666
    syscall
    mov     r12, rax                    ;a failure can be fine, as with a
    test    rax, rax                    ;directory; see what comes next
    js      .change
    mov     rdi, rax
    mov     eax, SYS_CLOSE
    syscall
.change:
    xor     r10d, r10d
    cmp     byte [opt_h], 0
    je      .follow
    mov     r10d, AT_SYMLINK_NOFOLLOW
.follow:
    mov     eax, SYS_UTIMENSAT
    mov     edi, AT_FDCWD
    mov     rsi, rbx
    mov     rdx, times_new
    syscall
    test    rax, rax
    jns     .next
    cmp     rax, -ENOENT
    jne     .failed
    mov     cl, [opt_c]
    or      cl, [opt_h]
    cmovz   rax, r12                    ;why it was not created
    cmp     byte [opt_c], 0
    jne     .next
    jmp     .failed
.stdout:
    mov     eax, SYS_UTIMENSAT
    mov     edi, STDOUT_FILENO
    xor     esi, esi
    mov     rdx, times_new
    syscall
    test    rax, rax
    jns     .next
.failed:
    mov     rdi, rbx
    call    warn_errno
    mov     byte [status], 1
.next:
    call    next_arg
    test    rax, rax
    jnz     .file
    movzx   edi, byte [status]
    jmp     finish_rdi
.badref:
    mov     rdi, rbx
    call    warn_errno
    finish  1
.baddate:
    die     1, "invalid date"
.usage:
    usage   1, "touch [-achm] [-r REF | -t STAMP | -d DATE] FILE..."

; take: ecx digits at rsi -> rax, rsi past them. CF set when there are fewer.
take:
    xor     eax, eax
.digit:
    movzx   edx, byte [rsi]
    sub     edx, '0'
    cmp     edx, 9
    ja      .bad
    lea     rax, [rax + rax*4]
    lea     rax, [rdx + rax*2]
    inc     rsi
    dec     ecx
    jnz     .digit
    clc
    ret
.bad:
    stc
    ret

; parse_stamp: rdi = [[CC]YY]MMDDhhmm[.SS] -> rax, rdx = time. CF when invalid.
parse_stamp:
    mov     rsi, rdi
    xor     r8d, r8d                    ;digits
.count:
    movzx   eax, byte [rsi + r8]
    sub     eax, '0'
    cmp     eax, 9
    ja      .counted
    inc     r8d
    cmp     r8d, 12
    jbe     .count
.bad:
    stc
    ret
.counted:
    cmp     r8d, 12
    je      .century
    cmp     r8d, 10
    je      .short
    cmp     r8d, 8
    jne     .bad
    push    rsi
    call    this_year
    pop     rsi
    jmp     .year
.short:
    mov     ecx, 2
    call    take
    add     eax, 1900                   ;69 to 99, else 20xx
    cmp     eax, 1969
    jae     .year
    add     eax, 100
    jmp     .year
.century:
    mov     ecx, 4
    call    take
.year:
    mov     [year], rax
    mov     ecx, 2
    call    take
    mov     [month], rax
    mov     ecx, 2
    call    take
    mov     [day], rax
    mov     ecx, 2
    call    take
    mov     [hour], rax
    mov     ecx, 2
    call    take
    mov     [minute], rax
    mov     al, [rsi]
    test    al, al
    jz      to_epoch
    cmp     al, '.'
    jne     .bad
    inc     rsi
    mov     ecx, 2
    call    take
    jc      .bad
    mov     [second], rax
    cmp     byte [rsi], 0
    jne     .bad
    jmp     to_epoch

; parse_date: the same for a -d argument
parse_date:
    mov     rsi, rdi
    cmp     byte [rsi], '@'
    je      .epoch
    mov     ecx, 4
    call    take
    jc      .bad
    mov     [year], rax
    lodsb
    cmp     al, '-'
    jne     .bad
    mov     ecx, 2
    call    take
    jc      .bad
    mov     [month], rax
    lodsb
    cmp     al, '-'
    jne     .bad
    mov     ecx, 2
    call    take
    jc      .bad
    mov     [day], rax
    lodsb
    test    al, al
    jz      to_epoch
    cmp     al, 'T'
    je      .time
    cmp     al, ' '
    jne     .bad
.time:
    mov     ecx, 2
    call    take
    jc      .bad
    mov     [hour], rax
    lodsb
    cmp     al, ':'
    jne     .bad
    mov     ecx, 2
    call    take
    jc      .bad
    mov     [minute], rax
    cmp     byte [rsi], ':'
    jne     .zone
    inc     rsi
    mov     ecx, 2
    call    take
    jc      .bad
    mov     [second], rax
    call    .fraction
    jc      .bad
.zone:
    lodsb
    test    al, al
    jz      to_epoch
    cmp     al, 'Z'
    jne     .bad
    mov     byte [is_utc], 1
    cmp     byte [rsi], 0
    je      to_epoch
.bad:
    stc
    ret
.epoch:
    inc     rsi
    xor     r9d, r9d
    cmp     byte [rsi], '-'
    jne     .seconds
    inc     r9d
    inc     rsi
.seconds:
    xor     r8d, r8d
    mov     rdi, rsi
.digit:
    movzx   edx, byte [rsi]
    sub     edx, '0'
    cmp     edx, 9
    ja      .counted
    imul    r8, 10
    jo      .bad
    add     r8, rdx
    js      .bad
    inc     rsi
    jmp     .digit
.counted:
    cmp     rsi, rdi
    je      .bad
    call    .fraction
    jc      .bad
    cmp     byte [rsi], 0
    jne     .bad
    mov     rax, r8
    mov     rdx, [fraction]
    test    r9d, r9d
    jz      .ok
    neg     rax
    test    rdx, rdx                    ;nanoseconds count upwards
    jz      .ok
    dec     rax
    neg     rdx
    add     rdx, 1000000000
.ok:
    clc
    ret
.fraction:                              ;an optional ".123" at rsi
    mov     qword [fraction], 0
    mov     al, [rsi]
    cmp     al, '.'
    je      .point
    cmp     al, ','
    je      .point
    clc
    ret
.point:
    inc     rsi
    mov     rdi, rsi
    xor     eax, eax
    mov     ecx, 100000000
.place:
    movzx   edx, byte [rsi]
    sub     edx, '0'
    cmp     edx, 9
    ja      .placed
    imul    rdx, rcx
    add     [fraction], rdx
    mov     eax, ecx
    xor     edx, edx
    mov     ecx, 10
    div     ecx
    mov     ecx, eax
    inc     rsi
    jmp     .place
.placed:
    cmp     rdi, rsi                    ;CF set when there were digits
    cmc
    ret

; to_epoch: [year] and so on -> rax, rdx = time. CF set when there is no such
; time.
to_epoch:
    mov     rcx, [month]
    dec     rcx
    cmp     rcx, 12
    jae     .bad
    movzx   eax, byte [month_days + rcx]
    mov     rdx, [day]
    test    rdx, rdx
    jz      .bad
    cmp     rdx, rax
    ja      .bad
    cmp     rdx, 29
    jne     .time
    cmp     ecx, 1
    jne     .time
    mov     rax, [year]                 ;a leap year?
    test    al, 3
    jnz     .bad
    xor     edx, edx
    mov     ecx, 100
    div     rcx
    test    edx, edx
    jnz     .time
    test    al, 3
    jnz     .bad
.time:
    cmp     qword [hour], 23
    ja      .bad
    cmp     qword [minute], 59
    ja      .bad
    cmp     qword [second], 60          ;a leap second
    ja      .bad
; days since 0000-03-01, with years that start in March so that the leap day
; comes last
    mov     r8, [year]
    mov     rax, [month]
    sub     rax, 3
    jns     .march
    add     rax, 12
    dec     r8
.march:
    imul    rax, 153
    add     rax, 2
    xor     edx, edx
    mov     ecx, 5
    div     rcx
    add     rax, [day]
    mov     r9, rax                     ;day of the year, from 1
    imul    rax, r8, 365
    add     r9, rax
    mov     rax, r8
    sar     rax, 2
    add     r9, rax
    mov     rax, r8
    cqo
    mov     ecx, 100
    idiv    rcx
    test    rdx, rdx
    jns     .hundreds
    dec     rax
.hundreds:
    sub     r9, rax
    sar     rax, 2
    lea     rax, [r9 + rax - 719469]
    imul    rax, 24
    add     rax, [hour]
    imul    rax, 60
    add     rax, [minute]
    imul    rax, 60
    add     rax, [second]
    cmp     byte [is_utc], 0
    jne     .exact
    mov     rdi, rax
    call    civil_from_epoch            ;so that 60 seconds are right too
    call    local_epoch
.exact:
    mov     byte [is_utc], 0
    mov     rdx, [fraction]
    clc
    ret
.bad:
    stc
    ret

; this_year: rax = the current year
this_year:
    mov     eax, SYS_TIME
    xor     edi, edi
    syscall
    mov     rdi, rax
    call    local_time
    mov     rax, [cv_year]
    ret
