; src/uptime.asm -- uptime(1): how long the system is up, and how busy.
; Usage: uptime [-ps]
;   -p  only how long, in words
;   -s  the time it was started
;
; Without options: the time, how long it is up, how many users are logged in,
; and the load averages over 1, 5 and 15 minutes. Times are local, as TZ says.

    %include "include/sysdefs.inc"

    %define PROG "uptime"

    %include "include/util.inc"
    %include "include/slurp.inc"
    %include "include/utmp.inc"
    %include "include/timezone.inc"
    %include "include/datefmt.inc"

    %define SI_UPTIME 0
    %define SI_LOADS 8

section .bss
    info        resb 128                ;struct sysinfo
    some        resb 1                  ;1 when a unit is written already

section .rodata
    optstring   db "ps", 0
    s_clock     db " %H:%M:%S ", 0
    s_started   db "%Y-%m-%d %H:%M:%S", 0
    s_up        db "up ", 0
    s_day       db " day", 0
    s_min       db " min", 0
    s_user      db " user", 0
    s_load      db ",  load average: ", 0
    s_comma     db ", ", 0
    align   8
    units       dq 315360000, 1 << 62, s_decade, 31536000, 10, s_year
    dq 604800, 52, s_week, 86400, 7, s_day, 3600, 24, s_hour, 60, 60, s_minute
    dq 0
    s_decade    db " decade", 0
    s_year      db " year", 0
    s_week      db " week", 0
    s_hour      db " hour", 0
    s_minute    db " minute", 0

section .text
global _start

; r12 = option, r13 = seconds it is up, r14 = now
_start:
    args_init
    xor     r12d, r12d
.option:
    mov     rdi, optstring
    call    getopt
    test    al, al
    jz      .parsed
    cmp     al, '?'
    je      .usage
    mov     r12b, al
    jmp     .option
.parsed:
    call    next_arg
    test    rax, rax
    jnz     .usage
    mov     rdi, [opt_envp]
    call    tz_init
    mov     eax, SYS_SYSINFO
    mov     rdi, info
    syscall
    mov     r13, [info + SI_UPTIME]
    mov     eax, SYS_TIME
    xor     edi, edi
    syscall
    mov     r14, rax
    cmp     r12b, 'p'
    je      .words
    mov     rsi, s_clock
    cmp     r12b, 's'
    jne     .time
    sub     rax, r13
    mov     rsi, s_started
.time:
    push    rsi
    mov     rdi, rax
    call    local_time
    pop     rsi
    call    date_text
    mov     rsi, date_out
    call    out_str
    cmp     r12b, 's'
    je      .end

    mov     rsi, s_up
    call    out_str
    mov     rax, r13
    xor     edx, edx
    mov     ecx, 86400
    div     rcx
    mov     rbx, rdx
    test    rax, rax
    jz      .hours
    mov     rsi, s_day
    call    amount
    mov     rsi, s_comma
    call    out_str
.hours:
    mov     eax, ebx
    xor     edx, edx
    mov     ecx, 60
    div     ecx
    xor     edx, edx
    div     ecx
    mov     ebx, edx                    ;minutes
    test    eax, eax
    jz      .minutes
    mov     r8d, 2
    mov     r9b, ' '
    call    out_uint_pad
    mov     al, ':'
    call    out_byte
    mov     eax, ebx
    mov     r8d, 2
    mov     r9b, '0'
    call    out_uint_pad
    jmp     .users
.minutes:
    mov     eax, ebx
    call    out_uint
    mov     rsi, s_min
    call    out_str
.users:
    mov     rsi, s_comma
    call    out_str
    mov     al, ' '
    call    out_byte
    call    count_users
    mov     rsi, s_user
    call    amount
    mov     rsi, s_load
    call    out_str
    xor     ebx, ebx
.load:
    mov     rax, [info + SI_LOADS + rbx*8]
    imul    rax, rax, 100               ;in 65536ths, to the nearest 100th
    add     rax, 32768
    shr     rax, 16
    xor     edx, edx
    mov     ecx, 100
    div     rcx
    push    rdx
    call    out_uint
    mov     al, '.'
    call    out_byte
    pop     rax
    mov     r8d, 2
    mov     r9b, '0'
    call    out_uint_pad
    inc     ebx
    cmp     ebx, 3
    je      .end
    mov     rsi, s_comma
    call    out_str
    jmp     .load

.words:
    mov     rsi, s_up
    call    out_str
    mov     rbx, units
.unit:
    mov     rcx, [rbx]
    test    rcx, rcx
    jz      .last
    mov     rax, r13
    xor     edx, edx
    div     rcx
    xor     edx, edx
    div     qword [rbx + 8]
    mov     r12, rdx
    test    rdx, rdx
    jz      .next
    cmp     byte [some], 0
    je      .first
    mov     rsi, s_comma
    call    out_str
.first:
    mov     byte [some], 1
    mov     rax, r12
    mov     rsi, [rbx + 16]
    call    amount
.next:
    add     rbx, 24
    jmp     .unit
.last:
    cmp     byte [some], 0
    jne     .end
    xor     eax, eax
    mov     rsi, s_minute
    call    amount
.end:
    mov     al, 10
    call    out_byte
    finish  0
.usage:
    usage   1, "uptime [-ps]"

; amount: the number rax and the word rsi, with an s unless it is 1
amount:
    push    rbx
    push    rsi
    mov     rbx, rax
    call    out_uint
    pop     rsi
    call    out_str
    cmp     rbx, 1
    pop     rbx
    je      .out
    mov     al, 's'
    jmp     out_byte
.out:
    ret

; count_users: rax = how many are logged in; none when there is no such file
count_users:
    push    rbx
    push    r12
    xor     ebx, ebx
    xor     edi, edi
    call    utmp_load
    jc      .out
    mov     r12, rax
    mov     rsi, [slurp_ptr]
.record:
    dec     r12
    js      .out
    cmp     word [rsi + UT_TYPE_OFF], USER_PROCESS
    jne     .next
    cmp     byte [rsi + UT_USER_OFF], 0
    je      .next
    inc     ebx
.next:
    add     rsi, UTMP_SIZE
    jmp     .record
.out:
    mov     eax, ebx
    pop     r12
    pop     rbx
    ret
