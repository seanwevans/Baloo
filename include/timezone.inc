; include/timezone.inc -- time zones and the calendar.
;
;   tz_init         rdi = environment: use the zone of the variable TZ, or
;                   else that of the system, or UTC if [tz_utc] is set
;   tz_load         use the zone called rdi, or that of the system if rdi is 0
;                   or empty
;   zone_at         rdi = time in seconds since 1970 -> [cur_off] = seconds
;                   east of UTC at that time, [cur_abbr] = name of the zone
;   local_time      rdi = time -> its parts in [cv_year], [cv_mon], [cv_day],
;                   [cv_hour], [cv_min], [cv_sec], [cv_wday] (0 = Sunday) and
;                   [cv_yday] (from 0); also does zone_at
;   local_epoch     the reverse, from the first six -> rax = time
;   civil_from_epoch    like local_time, but for a time that is local already
;   days_from_civil rdi, rsi, rdx = year, month, day -> rax = days since 1970
;
; local_time and local_epoch preserve rbx, rbp and r12-r15; so do the others.
; local_epoch takes the offset at the time as if it were UTC, and corrects that
; once, which is right for all but the hour that a change of the clock skips.

    %ifndef BALOO_TIMEZONE_INC
    %define BALOO_TIMEZONE_INC

    %define TZ_CAP 65536
    %define TZ_PATH_CAP 4096

section .bss
    tzbuf       resb TZ_CAP
    tzpath      resb TZ_PATH_CAP
    tz_len      resq 1
    tz_timecnt  resq 1
    tz_typecnt  resq 1
    tz_transoff resq 1
    tz_idxoff   resq 1
    tz_ttoff    resq 1
    tz_abbroff  resq 1
    tz_blocklen resq 1
    tz_wide     resq 1
    tz_rule     resq 1                  ;for times after the table, or 0
    std_name    resb 32
    dst_name    resb 32
    std_off     resq 1
    dst_off     resq 1
    rule_time   resq 1
    rule_year   resq 1
    rule_start  resq 1
    rule_dst    resq 1                  ;-1: no daylight saving time
    cur_off     resq 1
    cur_abbr    resq 1
    cv_year     resq 1
    cv_mon      resq 1
    cv_day      resq 1
    cv_hour     resq 1
    cv_min      resq 1
    cv_sec      resq 1
    cv_wday     resq 1
    cv_yday     resq 1
    tz_utc      resb 1

section .rodata
    zoneinfo    db "/usr/share/zoneinfo/", 0
    localtime_p db "/etc/localtime", 0
    utc_abbr    db "UTC", 0

section .text

tz_init:
    push    rbx
    mov     rbx, rdi
    xor     edi, edi
    cmp     byte [tz_utc], 0
    jne     .load
.next:
    mov     rdi, [rbx]
    test    rdi, rdi
    jz      .load
    add     rbx, 8
    mov     eax, [rdi]
    and     eax, 0xFFFFFF
    cmp     eax, "TZ="
    jne     .next
    add     rdi, 3
.load:
    pop     rbx
    jmp     tz_load

local_time:
    push    rdi
    call    zone_at
    pop     rdi
    add     rdi, [cur_off]
    jmp     civil_from_epoch

local_epoch:
    push    rbx
    mov     rdi, [cv_year]
    mov     rsi, [cv_mon]
    mov     rdx, [cv_day]
    call    days_from_civil
    imul    rax, rax, 24
    add     rax, [cv_hour]
    imul    rax, rax, 60
    add     rax, [cv_min]
    imul    rax, rax, 60
    add     rax, [cv_sec]
    mov     rbx, rax
    mov     rdi, rax
    call    zone_at
    mov     rdi, rbx
    sub     rdi, [cur_off]
    call    zone_at
    mov     rax, rbx
    sub     rax, [cur_off]
    pop     rbx
    ret

; ---------------------------------------------------------------------------
; The zone file. It lists the instants the offset changes and a table of the
; offsets and their abbreviations; a version 2 file repeats all of it with
; 64-bit times, and that second copy is the one worth reading.
; ---------------------------------------------------------------------------
; tz_load: read the zone named by rdi, or /etc/localtime when it is null.
; A null name with -u leaves the fixed UTC fallback in place.
tz_load:
    push    rbx
    push    r12
    mov     r12, rdi
    mov     qword [tz_rule], 0
    mov     qword [tz_timecnt], 0
    mov     qword [tz_typecnt], 0
    mov     qword [tz_wide], 0
    mov     qword [tz_len], 0
    test    rdi, rdi
    jz      .localtime
    cmp     byte [rdi], 0
    je      .localtime
    mov     rsi, rdi
    cmp     byte [rsi], ':'
    jne     .build
    inc     rsi
.build:
    cmp     byte [rsi], '/'
    je      .absolute
    mov     rdi, tzpath
    xor     rcx, rcx
.prefix:
    mov     al, [zoneinfo + rcx]
    test    al, al
    jz      .name
    mov     [rdi + rcx], al
    inc     rcx
    jmp     .prefix
.name:
    mov     al, [rsi]
    test    al, al
    jz      .term
    cmp     rcx, TZ_PATH_CAP - 2
    jae     .term
    mov     [rdi + rcx], al
    inc     rcx
    inc     rsi
    jmp     .name
.term:
    mov     byte [rdi + rcx], 0
    mov     rdi, tzpath
    jmp     .open
.absolute:
    mov     rdi, rsi
    jmp     .open
.localtime:
    cmp     byte [tz_utc], 0
    jne     .out                        ;-u wants UTC, not the machine's zone
    mov     rdi, localtime_p
.open:
    mov     rax, SYS_OPEN
    mov     rsi, O_RDONLY
    xor     rdx, rdx
    syscall
    test    rax, rax
    js      .nofile
    mov     r8, rax
    xor     r9, r9
.read:
    mov     rax, SYS_READ
    mov     rdi, r8
    lea     rsi, [tzbuf + r9]
    mov     rdx, TZ_CAP
    sub     rdx, r9
    jle     .close
    push    r8
    push    r9
    syscall
    pop     r9
    pop     r8
    test    rax, rax
    jle     .close
    add     r9, rax
    jmp     .read
.close:
    mov     [tz_len], r9
    push    r9
    mov     rax, SYS_CLOSE
    mov     rdi, r8
    syscall
    pop     r9
    cmp     r9, 44
    jb      .out
    cmp     dword [tzbuf], 0x66695A54   ;"TZif"
    jne     .out
    xor     rdi, rdi
    call    tz_parse_block
    cmp     byte [tzbuf + 4], '2'
    jb      .out                        ;version 1: that block is all there is
    mov     rdi, [tz_blocklen]
    cmp     rdi, [tz_len]
    jae     .out
    mov     qword [tz_wide], 1
    call    tz_parse_block
    mov     rax, [tz_blocklen]          ;a line with the rule follows
    cmp     rax, [tz_len]
    jae     .out
    add     rax, tzbuf + 1
    mov     rdi, rax
    call    tz_read_rule
    jc      .out
    mov     [tz_rule], rdi
.out:
    pop     r12
    pop     rbx
    ret
.nofile:                                ;something like TZ=EST5EDT?
    mov     rdi, r12
    test    rdi, rdi
    jz      .out
    cmp     byte [rdi], ':'
    je      .out
    push    rdi
    call    tz_read_rule
    pop     rdi
    jc      .out
    mov     [tz_rule], rdi
    jmp     .out

; tz_read_rule: read names and offsets from the rule rdi, like
; EST5EDT,M3.2.0,M11.1.0 -> rsi = what follows them. CF set when it is not
; one. Preserves rdi.
tz_read_rule:
    push    rdi
    mov     rsi, rdi
    mov     rdi, std_name
    call    .name
    jc      .out
    call    tz_read_time
    jc      .out
    neg     rax                         ;written as what to add to get UTC
    mov     [std_off], rax
    mov     qword [rule_dst], -1
    mov     al, [rsi]
    cmp     al, 10
    jbe     .ok
    mov     rdi, dst_name
    call    .name
    jc      .out
    mov     qword [rule_dst], 0
    call    tz_read_time
    jc      .hour
    neg     rax
    jmp     .dst
.hour:
    mov     rax, [std_off]              ;an hour later
    add     rax, 3600
.dst:
    mov     [dst_off], rax
.ok:
    clc
.out:
    pop     rdi
    ret
.name:                                  ;letters, or anything in <>
    xor     ecx, ecx
    cmp     byte [rsi], '<'
    je      .quoted
.letter:
    mov     al, [rsi]
    mov     dl, al
    or      dl, 32
    sub     dl, 'a'
    cmp     dl, 25
    ja      .named
    inc     rsi
    call    .store
    jc      .bad
    jmp     .letter
.quoted:
    inc     rsi
    mov     al, [rsi]
    test    al, al
    jz      .bad
    cmp     al, '>'
    je      .closed
    call    .store
    jnc     .quoted
.bad:
    stc
    ret
.closed:
    inc     rsi
.named:
    mov     byte [rdi + rcx], 0
    cmp     ecx, 3                      ;CF set for fewer
    ret
.store:
    mov     [rdi + rcx], al
    inc     ecx
    cmp     ecx, 31
    cmc
    ret

; tz_read_time: rsi = [+-]hh[:mm[:ss]] -> rax = seconds, rsi past it. CF set,
; and rsi the same, when there is none.
tz_read_time:
    xor     r8d, r8d
    mov     al, [rsi]
    cmp     al, '-'
    sete    r8b
    je      .sign
    cmp     al, '+'
    jne     .start
.sign:
    inc     rsi
.start:
    call    tz_read_number
    jc      .out
    imul    r9, rax, 3600
    mov     r10d, 60
.part:
    cmp     byte [rsi], ':'
    jne     .done
    inc     rsi
    call    tz_read_number
    jc      .out
    imul    rax, r10
    add     r9, rax
    cmp     r10d, 1
    mov     r10d, 1
    jne     .part
.done:
    mov     rax, r9
    test    r8d, r8d
    jz      .ok
    neg     rax
.ok:
    clc
.out:
    ret

; tz_read_number: digits at rsi -> rax. CF set when there are none.
tz_read_number:
    xor     eax, eax
    movzx   ecx, byte [rsi]
    sub     ecx, '0'
    cmp     ecx, 10
    cmc
    jc      .out
.digit:
    lea     rax, [rax + rax*4]
    lea     rax, [rcx + rax*2]
    and     eax, 0xFFFFF
    inc     rsi
    movzx   ecx, byte [rsi]
    sub     ecx, '0'
    cmp     ecx, 9
    jbe     .digit
    clc
.out:
    ret

; tz_apply_rule: like zone_at, by [tz_rule]
tz_apply_rule:
    mov     [rule_time], rdi
    mov     rdi, [tz_rule]
    call    tz_read_rule
    cmp     qword [rule_dst], 0
    jne     .standard
    cmp     byte [rsi], ','
    je      .rules
    mov     rsi, .default
.rules:
    push    rsi
    mov     rdi, [rule_time]
    add     rdi, [std_off]
    call    civil_from_epoch
    mov     rax, [cv_year]
    mov     [rule_year], rax
    pop     rsi
    call    .change
    sub     rax, [std_off]
    mov     [rule_start], rax
    call    .change
    sub     rax, [dst_off]
    mov     rcx, [rule_time]
    mov     rdx, [rule_start]
    cmp     rdx, rax
    jg      .south
    cmp     rcx, rdx
    jl      .standard
    cmp     rcx, rax
    jge     .standard
.daylight:
    mov     rax, [dst_off]
    mov     [cur_off], rax
    mov     qword [cur_abbr], dst_name
    ret
.south:                                 ;the year starts in summer
    cmp     rcx, rax
    jl      .daylight
    cmp     rcx, rdx
    jge     .daylight
.standard:
    mov     rax, [std_off]
    mov     [cur_off], rax
    mov     qword [cur_abbr], std_name
    ret
.default:
    db ",M3.2.0,M11.1.0", 0

.change:                                ;rsi = ",Mm.w.d/time" -> rax = when, in
    push    rbx                         ;local time, rsi past it
    push    r12
    cmp     byte [rsi], ','
    jne     .day
    inc     rsi
.day:
    mov     al, [rsi]
    cmp     al, 'M'
    je      .month
    cmp     al, 'J'
    jne     .zerobased
    inc     rsi
    call    tz_read_number              ;1 to 365, without February 29
    mov     rbx, rax
    push    rsi
    mov     esi, 3
    call    .first
    mov     r12, rax
    mov     esi, 1
    call    .first
    pop     rsi
    sub     r12, rax
    lea     rax, [rax + rbx - 1]
    cmp     r12, 60                     ;days to March 1 in a leap year
    jne     .hour
    cmp     rbx, 60
    jb      .hour
    inc     rax
    jmp     .hour
.zerobased:
    call    tz_read_number
    mov     rbx, rax
    push    rsi
    mov     esi, 1
    call    .first
    pop     rsi
    add     rax, rbx
    jmp     .hour
.month:
    inc     rsi
    call    tz_read_number
    mov     rbx, rax                    ;month
    inc     rsi
    call    tz_read_number
    mov     r12, rax                    ;week
    inc     rsi
    call    tz_read_number
    push    rsi
    push    rax
    mov     rsi, rbx
    call    .first
    push    rax
    lea     rsi, [rbx + 1]
    call    .first
    mov     rbx, rax                    ;end of the month
    pop     rcx                         ;its first day
    pop     rdi                         ;weekday
    lea     rax, [rcx + 7*100000 + 4]   ;1970-01-01 was a Thursday
    xor     edx, edx
    mov     r8d, 7
    div     r8
    sub     rdi, rdx
    jns     .thisweek
    add     rdi, 7
.thisweek:
    lea     rax, [rcx + rdi]
    imul    r12, 7
    lea     rax, [rax + r12 - 7]
.fifth:                                 ;week 5 is the last one
    cmp     rax, rbx
    jl      .found
    sub     rax, 7
    jmp     .fifth
.found:
    pop     rsi
.hour:
    imul    rbx, rax, 86400
    mov     eax, 7200
    cmp     byte [rsi], '/'
    jne     .sum
    inc     rsi
    call    tz_read_time
.sum:
    add     rax, rbx
    pop     r12
    pop     rbx
    ret
.first:                                 ;the first day of month rsi, up to 13
    mov     rdi, [rule_year]
    cmp     esi, 13
    jne     .inyear
    inc     rdi
    mov     esi, 1
.inyear:
    mov     edx, 1
    jmp     days_from_civil

; tz_parse_block: read the header at offset rdi and note where its tables
; live. The six counts sit at offset 20 and the data follows the 44-byte
; header; the block's total length is how the 64-bit copy is found.
tz_parse_block:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    lea     rbx, [tzbuf + rdi]
    lea     rdi, [rbx + 20]
    call    read_be32
    mov     r12, rax                    ;isutcnt
    lea     rdi, [rbx + 24]
    call    read_be32
    mov     r13, rax                    ;isstdcnt
    lea     rdi, [rbx + 28]
    call    read_be32
    mov     r14, rax                    ;leapcnt
    lea     rdi, [rbx + 32]
    call    read_be32
    mov     [tz_timecnt], rax
    mov     r15, rax
    lea     rdi, [rbx + 36]
    call    read_be32
    mov     [tz_typecnt], rax
    mov     r8, rax
    lea     rdi, [rbx + 40]
    call    read_be32
    mov     r9, rax                     ;charcnt

    lea     rdi, [rbx + 44]
    mov     [tz_transoff], rdi
    mov     rax, r15
    cmp     qword [tz_wide], 0
    je      .narrow
    shl     rax, 3
    jmp     .indices
.narrow:
    shl     rax, 2
.indices:
    add     rdi, rax
    mov     [tz_idxoff], rdi
    add     rdi, r15
    mov     [tz_ttoff], rdi
    imul    rax, r8, 6
    add     rdi, rax
    mov     [tz_abbroff], rdi
    add     rdi, r9
    mov     rax, r14
    cmp     qword [tz_wide], 0
    je      .leapnarrow
    imul    rax, rax, 12
    jmp     .leapdone
.leapnarrow:
    shl     rax, 3
.leapdone:
    add     rdi, rax
    add     rdi, r13
    add     rdi, r12
    mov     rax, rdi
    sub     rax, tzbuf
    mov     [tz_blocklen], rax
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; ---------------------------------------------------------------------------
; zone_at: the offset and abbreviation in force at the instant in rdi.
; ---------------------------------------------------------------------------
zone_at:
    push    rbx
    push    r12
    push    r13
    mov     r12, rdi
    mov     qword [cur_off], 0
    mov     qword [cur_abbr], utc_abbr
    cmp     qword [tz_rule], 0
    je      .table
    mov     rdi, [tz_timecnt]
    dec     rdi
    js      .rule
    call    tz_transition
    cmp     r12, rax
    jl      .table
.rule:
    mov     rdi, r12
    call    tz_apply_rule
    jmp     .out
.table:
    cmp     qword [tz_typecnt], 0
    je      .out
    cmp     qword [tz_timecnt], 0
    je      .firsttype
    xor     rbx, rbx
    mov     r13, -1
.scan:
    cmp     rbx, [tz_timecnt]
    jge     .found
    mov     rdi, rbx
    call    tz_transition
    cmp     rax, r12
    jg      .found
    mov     r13, rbx
    inc     rbx
    jmp     .scan
.found:
    cmp     r13, 0
    jl      .firsttype                  ;before the first recorded change
    mov     rax, [tz_idxoff]
    add     rax, r13
    movzx   edi, byte [rax]
    call    tz_use_type
    jmp     .out
.firsttype:
    xor     rdi, rdi
    call    tz_use_type
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret

; tz_transition: the rdi'th transition time, four or eight bytes wide.
tz_transition:
    cmp     qword [tz_wide], 0
    jne     .wide
    mov     rax, [tz_transoff]
    lea     rdi, [rax + rdi * 4]
    call    read_be32
    movsxd  rax, eax
    ret
.wide:
    mov     rax, [tz_transoff]
    lea     rdi, [rax + rdi * 8]
    jmp     read_be64

; tz_use_type: take the offset and abbreviation of type rdi.
tz_use_type:
    push    rbx
    mov     rax, [tz_ttoff]
    imul    rcx, rdi, 6
    add     rax, rcx
    mov     rbx, rax
    mov     rdi, rax
    call    read_be32
    movsxd  rax, eax
    mov     [cur_off], rax
    movzx   eax, byte [rbx + 5]         ;index into the abbreviation strings
    mov     rcx, [tz_abbroff]
    add     rcx, rax
    mov     [cur_abbr], rcx
    pop     rbx
    ret

read_be32:
    xor     rax, rax
    movzx   edx, byte [rdi]
    shl     rdx, 24
    or      rax, rdx
    movzx   edx, byte [rdi + 1]
    shl     rdx, 16
    or      rax, rdx
    movzx   edx, byte [rdi + 2]
    shl     rdx, 8
    or      rax, rdx
    movzx   edx, byte [rdi + 3]
    or      rax, rdx
    ret

read_be64:
    xor     rax, rax
    xor     rcx, rcx
.byte:
    cmp     rcx, 8
    jae     .out
    shl     rax, 8
    movzx   edx, byte [rdi + rcx]
    or      rax, rdx
    inc     rcx
    jmp     .byte
.out:
    ret

; ---------------------------------------------------------------------------
; The civil calendar, counted from a March-based era so the leap day falls at
; the end of a year and needs no special case.
; ---------------------------------------------------------------------------
; civil_from_epoch: split the wall clock in rdi into the cv_* fields.
civil_from_epoch:
    push    rbx
    mov     rax, rdi
    mov     rcx, 86400
    cqo
    idiv    rcx
    mov     rbx, rax                    ;days
    test    rdx, rdx
    jns     .time
    dec     rbx                         ;floor, not truncate
    add     rdx, rcx
.time:
    mov     rax, rdx
    xor     rdx, rdx
    mov     rcx, 60
    div     rcx
    mov     [cv_sec], rdx
    xor     rdx, rdx
    div     rcx
    mov     [cv_min], rdx
    mov     [cv_hour], rax

    mov     rax, rbx                    ;1970-01-01 was a Thursday
    add     rax, 4
    mov     rcx, 7
    cqo
    idiv    rcx
    test    rdx, rdx
    jns     .wday
    add     rdx, rcx
.wday:
    mov     [cv_wday], rdx

    mov     rax, rbx
    add     rax, 719468
    mov     rcx, 146097
    cqo
    idiv    rcx
    mov     r8, rax                     ;era
    test    rdx, rdx
    jns     .doe
    dec     r8
    add     rdx, rcx
.doe:
    mov     r9, rdx                     ;day of era
    mov     rax, r9
    xor     rdx, rdx
    mov     rcx, 1460
    div     rcx
    mov     r10, rax
    mov     rax, r9
    xor     rdx, rdx
    mov     rcx, 36524
    div     rcx
    mov     r11, rax
    mov     rax, r9
    xor     rdx, rdx
    mov     rcx, 146096
    div     rcx
    mov     rcx, rax
    mov     rax, r9
    sub     rax, r10
    add     rax, r11
    sub     rax, rcx
    xor     rdx, rdx
    mov     rcx, 365
    div     rcx
    mov     r10, rax                    ;year of era
    mov     rax, r10
    imul    rax, rax, 365
    mov     r11, rax
    mov     rax, r10
    shr     rax, 2
    add     r11, rax
    mov     rax, r10
    xor     rdx, rdx
    mov     rcx, 100
    div     rcx
    sub     r11, rax
    mov     rax, r9
    sub     rax, r11                    ;day of year, counted from March
    mov     r11, rax
    imul    rax, rax, 5
    add     rax, 2
    xor     rdx, rdx
    mov     rcx, 153
    div     rcx
    mov     rcx, rax                    ;month position
    imul    rax, rax, 153
    add     rax, 2
    xor     rdx, rdx
    push    rcx
    mov     rcx, 5
    div     rcx
    pop     rcx
    mov     rdx, r11
    sub     rdx, rax
    inc     rdx
    mov     [cv_day], rdx
    mov     rax, rcx
    cmp     rax, 10
    jb      .early
    sub     rax, 9
    jmp     .month
.early:
    add     rax, 3
.month:
    mov     [cv_mon], rax
    mov     rdx, r8
    imul    rdx, rdx, 400
    add     rdx, r10
    cmp     rax, 2
    ja      .year
    inc     rdx                         ;January and February belong to the next
.year:
    mov     [cv_year], rdx

; the day of the year, from the first of January
    mov     rdi, [cv_year]
    mov     rsi, 1
    mov     rdx, 1
    call    days_from_civil
    mov     rcx, rax
    mov     rax, rbx
    sub     rax, rcx
    mov     [cv_yday], rax
    pop     rbx
    ret

; days_from_civil: the day number for the year in rdi, month rsi, day rdx.
days_from_civil:
    push    rbx
    mov     r11, rdx                    ;day of month
    mov     rax, rdi
    cmp     rsi, 2
    ja      .keep
    dec     rax                         ;March starts the year here
.keep:
    mov     r8, rax
    mov     rcx, 400
    cqo
    idiv    rcx
    mov     r9, rax                     ;era
    test    rdx, rdx
    jns     .yoe
    dec     r9
.yoe:
    mov     rax, r9
    imul    rax, rax, 400
    mov     r10, r8
    sub     r10, rax                    ;year of era
    mov     rax, rsi
    cmp     rax, 2
    jbe     .early
    sub     rax, 3
    jmp     .doy
.early:
    add     rax, 9
.doy:
    imul    rax, rax, 153
    add     rax, 2
    xor     rdx, rdx
    mov     rcx, 5
    div     rcx
    add     rax, r11
    dec     rax                         ;day of year
    mov     rbx, rax
    mov     rax, r10
    imul    rax, rax, 365
    mov     rcx, r10
    shr     rcx, 2
    add     rax, rcx
    push    rax
    mov     rax, r10
    xor     rdx, rdx
    mov     rcx, 100
    div     rcx
    mov     rcx, rax
    pop     rax
    sub     rax, rcx
    add     rax, rbx                    ;day of era
    mov     rcx, r9
    imul    rcx, rcx, 146097
    add     rax, rcx
    sub     rax, 719468
    pop     rbx
    ret

    %endif
