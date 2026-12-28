; src/at.asm -- at(1): run commands at a later time.
;
; Supported usage
;   at [-mM] [-f FILE] [-q QUEUE] TIME [DATE] [+ NUMBER UNIT]
;   at [-mM] [-f FILE] [-q QUEUE] -t [[CC]YY]MMDDhhmm[.SS]
;   at -l [-q QUEUE] [JOB...]
;   at -r JOB...
;   at -c JOB...
;
;   -c          print the script of a job
;   -f FILE     where the commands are, in place of the standard input
;   -l          list the jobs
;   -m, -M      send mail when the job is done, even without output; or never
;   -q QUEUE    a letter; later ones run with a lower priority. Jobs in "b"
;               wait until the system has less to do.
;   -r, -d      remove jobs
;   -t TIME     as for touch
;
; TIME is like 8, 0815, 8:15, 8:15pm, noon, midnight, teatime or now, and "utc"
; can follow it. DATE is like today, tomorrow, friday, jan 24, jan 24 2027,
; 24 jan, 2027-01-24, 1/24/27 or 24.1.27. Without one it is today, or tomorrow
; when it is too late for that. A UNIT is minutes, hours, days, weeks, months or
; years; "next week" is the same as "+ 1 week".
;
; See include/atjobs.inc for how jobs wait: there is no daemon.

    %include "include/sysdefs.inc"

    %define PROG "at"

    %include "include/util.inc"
    %include "include/slurp.inc"
    %include "include/permute.inc"
    %include "include/accounts.inc"
    %include "include/timezone.inc"
    %include "include/datefmt.inc"
    %include "include/jobs.inc"
    %include "include/atjobs.inc"

section .bss
    now         resq 1
    text        resq 1                  ;of the time, in small letters
    seconds     resq 1                  ;to add at the end
    stamp       resq 1                  ;-t
    file        resq 1
    status      resq 1
    queue       resb 1
    mail        resb 1
    mode        resb 1
    is_utc      resb 1
    has_date    resb 1
    has_year    resb 1
    is_now      resb 1

section .rodata
    optstring   db "bcdf:lmMq:rt:", 0
    dash        db "-", 0
    months      db "january", 0, "february", 0, "march", 0, "april", 0, "may", 0
    db "june", 0, "july", 0, "august", 0, "september", 0, "october", 0
    db "november", 0, "december", 0, 0
    days        db "sunday", 0, "monday", 0, "tuesday", 0, "wednesday", 0
    db "thursday", 0, "friday", 0, "saturday", 0, 0
    units       db "minute", 0, "hour", 0, "day", 0, "week", 0, "month", 0
    db "year", 0, 0
    clocks      db "midnight", 0, "noon", 0, "teatime", 0, "now", 0, 0
    relative    db "today", 0, "tomorrow", 0, 0
    halves      db "am", 0, "pm", 0, 0
    zones       db "utc", 0, "gmt", 0, "zulu", 0, 0
    next_word   db "next", 0, 0
    no_job      db ": there is no job ", 0

section .text
global _start

_start:
    args_init
    mov     rdi, [opt_envp]
    call    tz_init
    mov     eax, SYS_TIME
    xor     edi, edi
    syscall
    mov     [now], rax
.options:
    mov     rdi, optstring
    call    getopt_any
    mov     rdi, [opt_arg]
    test    al, al
    jz      .parsed
    cmp     al, '?'
    je      .usage
    cmp     al, 'f'
    je      .file
    cmp     al, 'q'
    je      .queue
    cmp     al, 't'
    je      .stamp
    cmp     al, 'm'
    je      .mail
    cmp     al, 'M'
    je      .no_mail
    cmp     al, 'b'                     ;as batch
    je      .batch
    cmp     al, 'd'
    jne     .mode
    mov     al, 'r'
.mode:
    cmp     byte [mode], 0
    je      .set_mode
    cmp     [mode], al
    jne     .usage
.set_mode:
    mov     [mode], al
    jmp     .options
.file:
    mov     [file], rdi
    jmp     .options
.stamp:
    mov     [stamp], rdi
    jmp     .options
.mail:
    mov     byte [mail], MAIL_ALWAYS
    jmp     .options
.no_mail:
    mov     byte [mail], MAIL_NEVER
    jmp     .options
.batch:
    mov     byte [queue], 'b'
    mov     byte [is_now], 1
    jmp     .options
.queue:
    mov     al, [rdi]
    mov     [queue], al
    or      al, 32
    sub     al, 'a'
    cmp     al, 25
    ja      .bad_queue
    cmp     byte [rdi + 1], 0
    je      .options
.bad_queue:
    die     1, "a queue is one letter"

.parsed:
    call    jobs_dir
    cmp     byte [mode], 'l'
    je      list
    cmp     byte [mode], 0
    jne     some_jobs

    mov     rdi, [stamp]
    test    rdi, rdi
    jnz     .touch
    call    join_words
    call    parse_when
    jmp     .known
.touch:
    call    next_arg
    test    rax, rax
    jnz     .usage
    call    parse_stamp
.known:
    mov     r12, rax
    mov     rcx, [now]                  ;the minute that has begun is good
    sub     rcx, 59
    cmp     rax, rcx
    jl      .past
    mov     rdi, [file]
    test    rdi, rdi
    jnz     .open
    mov     rdi, dash
.open:
    mov     rbx, rdi
    call    open_in
    jc      .failed
    mov     rdi, rax
    call    slurp
    mov     rax, [slurp_err]
    test    rax, rax
    js      .unreadable
    mov     rdi, r12
    mov     rsi, [slurp_ptr]
    mov     rdx, [slurp_len]
    mov     byte [rsi + rdx], 10        ;the last line may lack it
    inc     rdx
    mov     al, [queue]
    test    al, al
    jnz     .add
    mov     al, 'a'
.add:
    mov     cl, [mail]
    call    add_job
    finish  0
.past:
    die     1, "that time is over"
.unreadable:
    mov     rdi, rbx
    call    warn_errno
.failed:
    finish  1
.usage:
    usage   1, "at [-mM] [-f FILE] [-q QUEUE] TIME | -t STAMP | -l [JOB...] | -r JOB... | -c JOB..."

; list: "17<tab>Mon Dec 28 21:00:00 2026 a root", in the order of the time
list:
    call    read_ids
.next:                                  ;the earliest after r12, r13
    call    .earliest
    jc      .out
    mov     rax, [job_id]
    call    out_uint
    mov     al, 9
    call    out_byte
    mov     rdi, [job_time]
    call    time_text
    call    out_str
    mov     al, ' '
    call    out_byte
    mov     al, [job_queue]
    call    out_byte
    mov     al, ' '
    call    out_byte
    call    user_name
    mov     rsi, rax
    call    out_str
    mov     al, 10
    call    out_byte
    jmp     .next
.out:
    call    missing_ids
    mov     edi, eax
    jmp     finish_rdi

; one more pass through the directory for each line; there are few jobs
.earliest:
    mov     qword [dir_pos], -1
    xor     r14d, r14d                  ;found one
.job:
    call    next_job
    jc      .end
    call    .wanted
    jc      .job
    mov     rax, [job_time]
    mov     rcx, [job_id]
    cmp     rax, [last_time]
    ja      .after
    jb      .job
    cmp     rcx, [last_id]
    jbe     .job
.after:
    test    r14, r14
    jz      .better
    cmp     rax, rbx
    ja      .job
    jb      .better
    cmp     rcx, r15
    jae     .job
.better:
    mov     r14d, 1
    mov     rbx, rax
    mov     r15, rcx
    movzx   ebp, byte [job_queue]
    jmp     .job
.end:
    test    r14, r14
    jz      .none
    mov     [job_time], rbx
    mov     [last_time], rbx
    mov     [job_id], r15
    mov     [last_id], r15
    mov     rax, rbp
    mov     [job_queue], al
    clc
    ret
.none:
    stc
    ret
.wanted:                                ;CF when the operands or -q exclude it
    mov     al, [queue]
    test    al, al
    jz      .any_queue
    cmp     al, [job_queue]
    jne     .none
.any_queue:
    cmp     qword [id_count], 0
    jne     find_id
    clc
    ret

; read_ids: the operands, which are numbers of jobs
read_ids:
    mov     rdi, [opt_argc]
    shl     rdi, 4
    call    xalloc
    mov     [ids], rax
    mov     rbx, rax
.next:
    call    next_arg
    test    rax, rax
    jz      .out
    mov     rdi, rax
    call    parse_uint
    jc      .bad
    mov     [rbx], rax
    add     rbx, 16
    inc     qword [id_count]
    jmp     .next
.bad:
    die     1, "the number of a job is needed"
.out:
    ret

; find_id: CF is set when [job_id] is not an operand
find_id:
    mov     rdx, [ids]
    mov     rcx, [id_count]
    mov     rax, [job_id]
.next:
    dec     rcx
    js      .none
    cmp     [rdx], rax
    lea     rdx, [rdx + 16]
    jne     .next
    mov     byte [rdx - 8], 1           ;it exists
    clc
    ret
.none:
    stc
    ret

; missing_ids: a message for each operand without a job -> eax = exit status
missing_ids:
    push    rbx
    push    r12
    mov     rbx, [ids]
    mov     r12, [id_count]
.next:
    dec     r12
    js      .out
    cmp     byte [rbx + 8], 0
    jne     .known
    mov     byte [status], 1
    mov     rsi, util_prog
    call    err_str
    mov     rsi, no_job
    call    err_str
    mov     rax, [rbx]
    call    fmt_uint
    mov     byte [rsi + rdx], 0
    call    err_str
    mov     rsi, util_nl
    call    err_str
.known:
    add     rbx, 16
    jmp     .next
.out:
    movzx   eax, byte [status]
    pop     r12
    pop     rbx
    ret

; some_jobs: -r and -c
some_jobs:
    call    read_ids
    cmp     qword [id_count], 0
    je      _start.usage
    mov     qword [dir_pos], -1
.job:
    call    next_job
    jc      .out
    call    find_id
    jc      .job
    call    job_path
    cmp     byte [mode], 'c'
    je      .print
    mov     eax, SYS_UNLINK
    syscall
    test    rax, rax
    jns     .job
.failed:
    mov     rdi, job_file
    call    warn_errno
    mov     byte [status], 1
    jmp     .job
.print:
    mov     eax, SYS_OPEN
    xor     esi, esi
    syscall
    test    rax, rax
    js      .failed
    mov     rbx, rax
    mov     rdi, rax
    call    slurp
    mov     rsi, [slurp_ptr]
    mov     rdx, [slurp_len]
    call    out_buf
    mov     rdi, rbx
    mov     eax, SYS_CLOSE
    syscall
    jmp     .job
.out:
    call    missing_ids
    mov     edi, eax
    jmp     finish_rdi

; join_words: [text] = the operands, with spaces, in small letters
join_words:
    push    rbx
    xor     edi, edi
    mov     rbx, [opt_argv]
.count:                                 ;the operands are among these
    mov     rsi, [rbx]
    add     rbx, 8
    test    rsi, rsi
    jz      .counted
.char:
    inc     rdi
    lodsb
    test    al, al
    jnz     .char
    jmp     .count
.counted:
    inc     rdi
    call    xalloc
    mov     [text], rax
    mov     rbx, rax
.word:
    call    next_arg
    test    rax, rax
    jz      .out
    mov     rsi, rax
.copy:
    lodsb
    test    al, al
    jz      .space
    lea     ecx, [rax - 'A']
    cmp     cl, 25
    ja      .put
    or      al, 32
.put:
    mov     [rbx], al
    inc     rbx
    jmp     .copy
.space:
    mov     byte [rbx], ' '
    inc     rbx
    jmp     .word
.out:
    pop     rbx
    ret

; The rest reads the text at rbx.

skip_blank:
    cmp     byte [rbx], ' '
    je      .more
    cmp     byte [rbx], 9
    je      .more
    ret
.more:
    inc     rbx
    jmp     skip_blank

; number: -> rax, ecx = its digits, 0 when there is none
number:
    call    skip_blank
    xor     eax, eax
    xor     ecx, ecx
.digit:
    movzx   edx, byte [rbx]
    sub     edx, '0'
    cmp     edx, 9
    ja      .out
    lea     rax, [rax + rax*4]
    lea     rax, [rdx + rax*2]
    inc     rbx
    inc     ecx
    cmp     ecx, 10
    jb      .digit
    jmp     garbled
.out:
    test    ecx, ecx
    ret

; name: rdi = list of names -> rax = which one is next, or CF. Three letters of
; a longer name are enough.
name:
    call    skip_blank
    xor     eax, eax
.next:
    cmp     byte [rdi], 0
    je      .none
    xor     ecx, ecx
.char:
    mov     dl, [rdi + rcx]
    test    dl, dl
    jz      .found
    cmp     dl, [rbx + rcx]
    jne     .part
    inc     ecx
    jmp     .char
.part:
    cmp     ecx, 3
    jae     .short
.other:
    mov     dl, [rdi]
    inc     rdi
    test    dl, dl
    jnz     .other
    inc     eax
    jmp     .next
.short:
    mov     ecx, 3
.found:
    add     rbx, rcx
    clc
    ret
.none:
    stc
    ret

garbled:
    die     1, "that is not a time"

; parse_when: [text] -> rax = the time
parse_when:
    push    rbx
    mov     rbx, [text]
    mov     rdi, [now]
    call    local_time
    cmp     byte [is_now], 0            ;-b
    jne     .end
    call    skip_blank
    cmp     byte [rbx], 0
    je      _start.usage
    call    clock_time
    jc      .date                       ;a date alone means at this time
.zone:
    mov     rdi, zones
    call    name
    jc      .date
    call    to_utc
.date:
    call    parse_date
    call    tomorrow
    call    increments
    call    skip_blank
.end:
    cmp     byte [rbx], 0
    jne     garbled
    call    epoch
    add     rax, [seconds]
    pop     rbx
    ret

; to_utc: the zone of the time is UTC, and the date is that of UTC
to_utc:
    mov     byte [is_utc], 1
    push    qword [cv_hour]
    push    qword [cv_min]
    mov     rdi, [now]
    call    civil_from_epoch
    pop     qword [cv_min]
    pop     qword [cv_hour]
    mov     qword [cv_sec], 0
    ret

; clock_time: the time of day, or CF when there is none
clock_time:
    mov     rdi, clocks
    call    name
    jc      .digits
    cmp     eax, 3
    je      .now
    mov     ecx, 12                     ;noon
    cmp     eax, 1
    je      .hour
    mov     ecx, 16                     ;teatime
    ja      .hour
    xor     ecx, ecx
.hour:
    mov     [cv_hour], rcx
    xor     ecx, ecx
    jmp     .minute
.now:
    mov     byte [is_now], 1
    clc
    ret
.digits:
    mov     r8, rbx
    call    number
    jz      .none
    cmp     ecx, 4
    ja      garbled
    cmp     ecx, 2
    jbe     .short
    xor     edx, edx                    ;0815
    mov     r9d, 100
    div     r9d
    mov     [cv_hour], rax
    mov     rcx, rdx
    cmp     byte [rbx], '-'             ;2027-01-24
    je      .back
    jmp     .set
.short:
    cmp     byte [rbx], '/'             ;a date
    je      .back
    cmp     byte [rbx], '.'
    je      .back
    mov     [cv_hour], rax
    call    skip_blank
    xor     ecx, ecx
    cmp     byte [rbx], ':'
    jne     .set
    inc     rbx
    call    number
    cmp     ecx, 2
    jne     garbled
    mov     rcx, rax
.set:
    push    rcx
    mov     rdi, halves
    call    name
    pop     rcx
    jc      .minute
    mov     rdx, [cv_hour]
    lea     r8, [rdx - 1]
    cmp     r8, 11
    ja      garbled
    cmp     edx, 12                     ;12am is midnight
    jne     .half
    xor     edx, edx
.half:
    test    eax, eax
    jz      .morning
    add     edx, 12
.morning:
    mov     [cv_hour], rdx
.minute:
    cmp     qword [cv_hour], 23
    ja      garbled
    cmp     rcx, 59
    ja      garbled
    mov     [cv_min], rcx
    mov     qword [cv_sec], 0
    clc
    ret
.back:
    mov     rbx, r8
    mov     rdi, [now]
    call    local_time
.none:
    stc
    ret

; parse_date: a date, if there is one
parse_date:
    mov     rdi, relative
    call    name
    jc      .weekday
    add     [cv_day], rax
    jmp     .dated
.weekday:
    mov     rdi, days
    call    name
    jc      .month
    sub     rax, [cv_wday]
    jns     .ahead
    add     rax, 7
.ahead:
    add     [cv_day], rax
    test    rax, rax
    jnz     .dated
    call    epoch                       ;is it over for today?
    cmp     rax, [now]
    jge     .dated
    add     qword [cv_day], 7
    jmp     .dated
.month:
    mov     rdi, months
    call    name
    jc      .number
    inc     eax
    mov     [cv_mon], rax
    call    number
    jz      garbled
    mov     [cv_day], rax
.maybe_year:
    call    skip_blank
    cmp     byte [rbx], ','
    jne     .year
    inc     rbx
.year:
    call    number
    jz      .no_year
    call    set_year
    jmp     .check
.no_year:
    call    valid_date
    call    epoch                       ;this year or the next
    cmp     rax, [now]
    jge     .dated
    inc     qword [cv_year]
    jmp     .check
.number:
    cmp     byte [rbx], '+'
    je      .none
    call    number
    jz      .none
    cmp     byte [rbx], '-'
    je      .iso
    cmp     byte [rbx], '/'
    je      .american
    cmp     byte [rbx], '.'
    je      .european
    mov     [cv_day], rax               ;24 jan
    mov     rdi, months
    call    name
    jc      garbled
    inc     eax
    mov     [cv_mon], rax
    jmp     .maybe_year
.iso:
    call    set_year
    inc     rbx
    call    number
    jz      garbled
    mov     [cv_mon], rax
    cmp     byte [rbx], '-'
    jne     garbled
    inc     rbx
    call    number
    jz      garbled
    mov     [cv_day], rax
    jmp     .check
.american:
    mov     [cv_mon], rax
    inc     rbx
    call    number
    jz      garbled
    mov     [cv_day], rax
    mov     al, '/'
    jmp     .last
.european:
    mov     [cv_day], rax
    inc     rbx
    call    number
    jz      garbled
    mov     [cv_mon], rax
    mov     al, '.'
.last:
    cmp     [rbx], al
    jne     .no_year
    inc     rbx
    call    number
    jz      garbled
    call    set_year
.check:
    call    valid_date
.dated:
    mov     byte [has_date], 1
.none:
    ret

; set_year: rax with ecx digits
set_year:
    cmp     ecx, 4
    je      .set
    cmp     ecx, 2
    jne     garbled
    add     rax, 2000
.set:
    mov     [cv_year], rax
    ret

; valid_date: or exit, when there is no such day
valid_date:
    mov     rax, [cv_mon]
    dec     rax
    cmp     rax, 11
    ja      garbled
    mov     rdi, [cv_year]
    lea     rsi, [rax + 2]
    mov     edx, 1
    cmp     rsi, 13
    jne     .next_month
    inc     rdi
    mov     esi, 1
.next_month:
    call    days_from_civil
    push    rax
    mov     rdi, [cv_year]
    mov     rsi, [cv_mon]
    mov     edx, 1
    call    days_from_civil
    pop     rcx
    sub     rcx, rax                    ;days of the month
    mov     rax, [cv_day]
    dec     rax
    cmp     rax, rcx
    jae     garbled
    ret

; increments: "+ 2 days" or "next week", as often as there are some
increments:
    call    skip_blank
    mov     al, [rbx]
    cmp     al, '+'
    je      .plus
    mov     rdi, next_word
    call    name
    jc      .out
    mov     eax, 1
    jmp     .unit
.plus:
    inc     rbx
    call    number
    jz      garbled
.unit:
    push    rax
    mov     rdi, units
    call    name
    pop     rdx
    jc      garbled
    cmp     byte [rbx], 's'
    jne     .one
    inc     rbx
.one:
    cmp     eax, 1
    jb      .minutes
    je      .hours
    cmp     eax, 3
    jb      .days
    je      .weeks
    cmp     eax, 4
    je      .months
    add     [cv_year], rdx
    jmp     increments
.months:
    mov     rax, [cv_mon]
    lea     rax, [rax + rdx - 1]
    xor     edx, edx
    mov     ecx, 12
    div     rcx
    add     [cv_year], rax
    inc     rdx
    mov     [cv_mon], rdx
    jmp     increments
.weeks:
    imul    rdx, rdx, 7
.days:
    add     [cv_day], rdx
    jmp     increments
.hours:
    imul    rdx, rdx, 60
.minutes:
    imul    rdx, rdx, 60
    add     [seconds], rdx
    jmp     increments
.out:
    ret

; epoch: rax = the time that the parts mean, which stay as they are
epoch:
    cmp     byte [is_utc], 0
    jne     .utc
    jmp     local_epoch
.utc:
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
    ret

; tomorrow: without a date it is tomorrow, when the time is over for today
tomorrow:
    cmp     byte [is_now], 0
    jne     .out
    cmp     byte [has_date], 0
    jne     .out
    call    epoch
    cmp     rax, [now]
    jg      .out
    inc     qword [cv_day]
.out:
    ret

; parse_stamp: rdi = "[[CC]YY]MMDDhhmm[.SS]" -> rax = the time
parse_stamp:
    push    rbx
    mov     rbx, rdi
    mov     rdi, [now]
    call    local_time
    mov     qword [cv_sec], 0
    xor     ecx, ecx
.digits:
    movzx   eax, byte [rbx + rcx]
    sub     eax, '0'
    cmp     eax, 9
    ja      .counted
    inc     ecx
    jmp     .digits
.counted:
    cmp     ecx, 8
    je      .parts
    cmp     ecx, 10
    je      .short_year
    cmp     ecx, 12
    jne     garbled
    call    .two
    imul    r8, rax, 100
    call    .two
    add     rax, r8
    jmp     .year
.short_year:
    call    .two
    add     eax, 1900
    cmp     eax, 1969
    jae     .year
    add     eax, 100
.year:
    mov     [cv_year], rax
.parts:
    call    .two
    mov     [cv_mon], rax
    call    .two
    mov     [cv_day], rax
    call    .two
    cmp     eax, 23
    ja      garbled
    mov     [cv_hour], rax
    call    .two
    cmp     eax, 59
    ja      garbled
    mov     [cv_min], rax
    cmp     byte [rbx], 0
    je      .done
    cmp     byte [rbx], '.'
    jne     garbled
    inc     rbx
    call    .two
    cmp     eax, 60
    ja      garbled
    mov     [cv_sec], rax
    cmp     byte [rbx], 0
    jne     garbled
.done:
    call    valid_date
    pop     rbx
    jmp     epoch
.two:
    movzx   eax, byte [rbx]
    movzx   edx, byte [rbx + 1]
    sub     eax, '0'
    sub     edx, '0'
    cmp     edx, 9
    ja      garbled
    imul    eax, eax, 10
    add     eax, edx
    add     rbx, 2
    ret

section .bss
    ids         resq 1                  ;numbers of jobs, each with a flag
    id_count    resq 1
    last_time   resq 1
    last_id     resq 1
