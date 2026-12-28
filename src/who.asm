; src/who.asm -- who(1): show who is logged in.
; Usage: who [-abdHlmpqrstTu] [FILE | am i]
;   -a  the same as -b -d -l -p -r -t -T -u
;   -b  the time of the last start of the system
;   -d  dead processes, with their exit status
;   -H  print a line of headings first
;   -l  lines that wait for a login
;   -m  only the user of the terminal on standard input; also "who am i"
;   -p  processes that init started
;   -q  print only the names, and how many there are
;   -r  the run level
;   -s  only name, line, time and host, which is the default
;   -t  the last change of the clock
;   -T  after the name, "+" when others can write to the terminal, "-" when
;       they cannot, and "?" when it is not known (also -w)
;   -u  how long users have been idle, in hours and minutes, with "." for less
;       than one and "old" for more than a day, and the process
;
; FILE is used instead of /run/utmp. Times are local.

    %include "include/sysdefs.inc"

    %define PROG "who"

    %include "include/util.inc"
    %include "include/slurp.inc"
    %include "include/utmp.inc"
    %include "include/timezone.inc"
    %include "include/longopts.inc"

    %define RUN_LVL 1
    %define BOOT_TIME 2
    %define NEW_TIME 3
    %define INIT_PROCESS 5
    %define LOGIN_PROCESS 6
    %define DEAD_PROCESS 8
    %define UT_PID_OFF 4
    %define UT_ID_OFF 40
    %define UT_EXIT_OFF 332             ;signal and status, 16 bits each

    %define TCGETS 0x5401
    %define DAY 86400

section .bss
    kinds       resq 1                  ;a bit for each type to show
    text_len    resq 1
    spaces      resq 1                  ;that have not been printed yet
    boot_time   resq 1
    now         resq 1
    tty         resq 1                  ;name of the terminal with -m
    seen_kind   resb 1                  ;an option that chooses what to show
    opt_H       resb 1
    opt_q       resb 1
    opt_m       resb 1
    with_state  resb 1
    with_idle   resb 1
    with_exit   resb 1
    short_form  resb 1
    text        resb 512
    state       resb 2
    idle        resb 8
    pid_text    resb 24
    path        resb 64
    info        resb 144
    termios     resb 64
    tty_name    resb 256

section .rodata
    optstring   db "abdHlmpqrstTuw", 0
    long_names  db "all", 0, "a", "boot", 0, "b", "dead", 0, "d", "heading", 0
    db "H", "login", 0, "l", "process", 0, "p", "count", 0, "q", "runlevel", 0
    db "r", "short", 0, "s", "time", 0, "t", "users", 0, "u", "mesg", 0, "T"
    db "message", 0, "T", "writable", 0, "T", 0
    m_users     db "# users=", 0
    s_empty     db 0
    s_name      db "NAME", 0
    s_line      db "LINE", 0
    s_time      db "TIME", 0
    s_idle      db "IDLE", 0
    s_pid       db "PID", 0
    s_comment   db "COMMENT", 0
    s_exit      db "EXIT", 0
    s_boot      db "system boot", 0
    s_clock     db "clock change", 0
    s_run       db "run-level ", 0
    s_last      db "last=", 0
    s_id        db "id=", 0
    s_term      db "term=", 0
    s_status    db " exit=", 0
    s_unknown   db "  ?", 0
    s_active    db "  .", 0
    s_old       db " old", 0
    s_dev       db "/dev/", 0
    s_stdin     db "/proc/self/fd/0", 0

section .text
global _start

; rbx = record, r12 = records left, r13 = number of users
_start:
    args_init
    mov     rdi, optstring
    mov     rsi, long_names
    xor     edx, edx
    mov     ecx, 1
    call    long_args
.options:
    mov     rdi, optstring
    call    getopt
    test    al, al
    jz      .parsed
    mov     rcx, opt_H
    cmp     al, 'H'
    je      .flag
    mov     rcx, opt_q
    cmp     al, 'q'
    je      .flag
    mov     rcx, opt_m
    cmp     al, 'm'
    je      .flag
    mov     rcx, short_form
    cmp     al, 's'
    je      .flag
    mov     rcx, with_state
    cmp     al, 'T'
    je      .flag
    cmp     al, 'w'
    je      .flag
    mov     edx, 1 << BOOT_TIME
    cmp     al, 'b'
    je      .kind
    mov     edx, 1 << INIT_PROCESS
    cmp     al, 'p'
    je      .kind
    mov     edx, 1 << NEW_TIME
    cmp     al, 't'
    je      .kind
    mov     byte [with_idle], 1
    mov     edx, 1 << LOGIN_PROCESS
    cmp     al, 'l'
    je      .kind
    mov     edx, 1 << RUN_LVL
    cmp     al, 'r'
    je      .kind
    mov     edx, 1 << USER_PROCESS
    cmp     al, 'u'
    je      .kind
    mov     byte [with_exit], 1
    mov     edx, 1 << DEAD_PROCESS
    cmp     al, 'd'
    je      .kind
    mov     byte [with_state], 1
    mov     edx, 0x1EE                  ;all of these
    cmp     al, 'a'
    jne     .usage
.kind:
    or      [kinds], rdx
    mov     byte [seen_kind], 1
    jmp     .options
.flag:
    mov     byte [rcx], 1
    jmp     .options
.parsed:
    cmp     byte [seen_kind], 0
    jne     .shown
    mov     qword [kinds], 1 << USER_PROCESS
    mov     byte [short_form], 1
.shown:
    cmp     byte [with_exit], 0
    je      .operands
    mov     byte [short_form], 0
.operands:
    call    next_arg
    mov     rbx, rax
    call    next_arg
    test    rax, rax
    jz      .file
    mov     byte [opt_m], 1             ;"am i" or any other two words
    xor     ebx, ebx
    call    next_arg
    test    rax, rax
    jnz     .usage
.file:
    mov     rdi, rbx
    call    utmp_load
    jc      .failed
    mov     r12, rax
    mov     rbx, [slurp_ptr]
    xor     r13d, r13d
    cmp     byte [opt_q], 0
    jne     .next
    mov     rdi, [opt_envp]
    call    tz_init
    mov     eax, SYS_TIME
    xor     edi, edi
    syscall
    mov     [now], rax
    cmp     byte [opt_H], 0
    je      .terminal
    call    headings
.terminal:
    cmp     byte [opt_m], 0
    je      .next
    call    find_tty
    jc      .done
.next:
    dec     r12
    js      .done
    mov     r14, rbx
    add     rbx, UTMP_SIZE
    movzx   ecx, word [r14 + UT_TYPE_OFF]
    cmp     ecx, DEAD_PROCESS
    ja      .next
    cmp     ecx, BOOT_TIME
    jne     .kinds
    mov     eax, [r14 + UT_TV_OFF]
    mov     [boot_time], rax
.kinds:
    cmp     byte [opt_q], 0
    jne     .names
    cmp     byte [opt_m], 0
    je      .wanted
    call    on_tty
    jne     .next
.wanted:
    bt      [kinds], rcx
    jnc     .next
    call    [handlers + rcx*8]
    jmp     .next
.names:
    cmp     ecx, USER_PROCESS
    jne     .next
    cmp     byte [r14 + UT_USER_OFF], 0
    je      .next
    inc     r13
    cmp     r13, 1
    je      .name
    mov     al, ' '
    call    out_byte
.name:
    lea     rsi, [r14 + UT_USER_OFF]
    mov     edx, UT_NAMESIZE
    xor     r8d, r8d
    call    out_field
    jmp     .next
.done:
    cmp     byte [opt_q], 0
    je      .finish
    mov     al, 10
    call    out_byte
    mov     rsi, m_users
    call    out_str
    mov     rax, r13
    call    out_uint
    mov     al, 10
    call    out_byte
.finish:
    finish  0
.failed:
    finish  1
.usage:
    usage   1, "who [-abdHlmpqrstTu] [FILE | am i]"

section .rodata
    align 8
handlers:
    dq user, run_level, boot, clock, user, init, login, user, dead

section .text

; find_tty: [tty] = the name in /dev of standard input. CF set if there is none
find_tty:
    mov     eax, SYS_IOCTL
    xor     edi, edi
    mov     esi, TCGETS
    mov     rdx, termios
    syscall
    test    rax, rax
    js      .none
    mov     eax, SYS_READLINK
    mov     rdi, s_stdin
    mov     rsi, tty_name
    mov     edx, 255
    syscall
    cmp     rax, 5
    jle     .none
    cmp     dword [tty_name], "/dev"
    jne     .none
    mov     qword [tty], tty_name + 5
    clc
    ret
.none:
    stc
    ret

; on_tty: ZF set when the line of the record r14 is [tty]. Preserves rcx.
on_tty:
    mov     rdi, [tty]
    lea     rsi, [r14 + UT_LINE_OFF]
    mov     edx, UT_LINESIZE
.byte:
    mov     al, [rdi]
    cmp     al, [rsi]
    jne     .out
    test    al, al
    jz      .out
    inc     rdi
    inc     rsi
    dec     edx
    jnz     .byte
    cmp     byte [rdi], 0
.out:
    ret

; ---------------------------------------------------------------------------
; Fields. Spaces wait in [spaces], so that none are left at the end of a line.
; ---------------------------------------------------------------------------
put:
    cmp     al, ' '
    jne     .print
    inc     qword [spaces]
    ret
.print:
    push    rax
.space:
    dec     qword [spaces]
    js      .rest
    mov     al, ' '
    call    out_byte
    jmp     .space
.rest:
    mov     qword [spaces], 0
    pop     rax
    jmp     out_byte

; field: a space and the text rsi, of rdx bytes at most, in r8 columns
field:
    mov     al, ' '
    push    rsi
    push    rdx
    push    r8
    call    put
    pop     r8
    pop     rdx
    pop     rsi
first_field:
    push    rbx
    push    rbp
    push    r15
    mov     rbx, rsi
    lea     rbp, [rsi + rdx]
    mov     r15, r8
.byte:
    cmp     rbx, rbp
    jae     .pad
    mov     al, [rbx]
    test    al, al
    jz      .pad
    inc     rbx
    cmp     al, 127
    je      .control
    cmp     al, ' '
    jae     .print
.control:
    mov     al, '?'
.print:
    call    put
    dec     r15
    jmp     .byte
.pad:
    test    r15, r15
    jle     .out
    add     [spaces], r15
.out:
    pop     r15
    pop     rbp
    pop     rbx
    ret

end_line:
    mov     qword [spaces], 0
    mov     al, 10
    jmp     out_byte

; pid_field: the text rsi at the right of 11 columns, if there is such a field
pid_field:
    cmp     byte [short_form], 0
    jne     .out
    mov     edx, -1
.length:
    inc     edx
    cmp     byte [rsi + rdx], 0
    jne     .length
    mov     eax, 10
    sub     eax, edx
    jle     .print
    add     [spaces], rax
.print:
    xor     r8d, r8d
    jmp     field
.out:
    ret

; idle_field: the text rsi, if there is such a field
idle_field:
    cmp     byte [with_idle], 0
    je      pid_field.out
    cmp     byte [short_form], 0
    jne     pid_field.out
    mov     edx, 8
    mov     r8d, 6
    jmp     field

headings:
    mov     rsi, s_name
    mov     r8d, 8
    mov     edx, 8
    call    first_field
    call    .no_state
    mov     rsi, s_line
    mov     r8d, 12
    call    .field
    mov     rsi, s_time
    mov     r8d, 16
    call    .field
    mov     rsi, s_idle
    call    idle_field
    mov     rsi, s_pid
    call    pid_field
    mov     rsi, s_comment
    mov     r8d, 8
    call    .field
    cmp     byte [with_exit], 0
    je      .end
    mov     rsi, s_exit
    xor     r8d, r8d
    call    .field
.end:
    jmp     end_line
.field:
    mov     edx, 16
    jmp     field
.no_state:
    cmp     byte [with_state], 0
    je      pid_field.out
    add     qword [spaces], 2
    ret

; begin: name rsi, state [state], line rdi of rdx bytes, and the time
begin:
    push    rdx
    push    rdi
    mov     edx, UT_NAMESIZE
    mov     r8d, 8
    call    first_field
    cmp     byte [with_state], 0
    je      .line
    mov     rsi, state
    mov     edx, 1
    mov     r8d, 1
    call    field
.line:
    pop     rsi
    pop     rdx
    mov     r8d, 12
    call    field
    mov     al, ' '
    call    put
    mov     al, 0                       ;print the spaces, as out_uint_pad
    call    .flush                      ;does not know about them
    mov     edi, [r14 + UT_TV_OFF]
    call    local_time
    mov     rax, [cv_year]
    mov     r8d, 4
    call    .number
    mov     al, '-'
    call    out_byte
    mov     rax, [cv_mon]
    call    .two
    mov     al, '-'
    call    out_byte
    mov     rax, [cv_day]
    call    .two
    mov     al, ' '
    call    out_byte
    mov     rax, [cv_hour]
    call    .two
    mov     al, ':'
    call    out_byte
    mov     rax, [cv_min]
.two:
    mov     r8d, 2
.number:
    mov     r9b, '0'
    jmp     out_uint_pad
.flush:
    dec     qword [spaces]
    js      .flushed
    mov     al, ' '
    call    out_byte
    jmp     .flush
.flushed:
    mov     qword [spaces], 0
    ret

; pid_of: rsi = the process of the record as text
pid_of:
    mov     eax, [r14 + UT_PID_OFF]
    mov     rsi, pid_text + 23
    mov     ecx, 10
.digit:
    xor     edx, edx
    div     ecx
    add     dl, '0'
    dec     rsi
    mov     [rsi], dl
    test    eax, eax
    jnz     .digit
    ret

; text_str, text_num, text_bytes: append to [text] the string rsi, the number
; eax, or the rdx bytes at rsi up to a NUL
text_str:
    mov     edx, 512
text_bytes:
    mov     rdi, [text_len]
    add     rdi, text
.byte:
    dec     rdx
    js      .out
    lodsb
    test    al, al
    jz      .out
    stosb
    jmp     .byte
.out:
    mov     byte [rdi], 0
    sub     rdi, text
    mov     [text_len], rdi
    ret
text_num:
    mov     rsi, pid_text + 23
    mov     ecx, 10
    call    pid_of.digit
    jmp     text_str
text_byte:
    mov     rdi, [text_len]
    mov     [text + rdi], ax            ;al, and ah = 0
    inc     qword [text_len]
    ret

; end: [text] as the comment, and the end of the line
end:
    mov     rsi, text
    mov     edx, 512
    mov     r8d, 8
    call    field
    jmp     end_line

user:
    cmp     word [r14 + UT_TYPE_OFF], USER_PROCESS
    jne     .out
    cmp     byte [r14 + UT_USER_OFF], 0
    je      .out
    call    look_at_line
    lea     rsi, [r14 + UT_USER_OFF]
    lea     rdi, [r14 + UT_LINE_OFF]
    mov     edx, UT_LINESIZE
    call    begin
    mov     rsi, idle
    call    idle_field
    call    pid_of
    call    pid_field
    mov     qword [text_len], 0
    mov     byte [text], 0
    cmp     byte [r14 + UT_HOST_OFF], 0
    je      .end
    mov     eax, '('
    call    text_byte
    lea     rsi, [r14 + UT_HOST_OFF]
    mov     edx, UT_HOSTSIZE
    call    text_bytes
    mov     eax, ')'
    call    text_byte
.end:
    jmp     end
.out:
    ret

; look_at_line: [state] and [idle] from the terminal of the record
look_at_line:
    mov     byte [state], '?'
    mov     rsi, s_unknown
    call    .set
    mov     rdi, path
    lea     rsi, [r14 + UT_LINE_OFF]
    cmp     byte [rsi], '/'
    je      .name
    mov     rsi, s_dev
    mov     ecx, 5
    rep     movsb
    lea     rsi, [r14 + UT_LINE_OFF]
.name:
    mov     ecx, UT_LINESIZE
    rep     movsb
    mov     byte [rdi], 0
    mov     eax, SYS_STAT
    mov     rdi, path
    mov     rsi, info
    syscall
    test    rax, rax
    js      .out
    mov     byte [state], '+'
    test    byte [info + 24], 0o20      ;the group is that of write(1)
    jnz     .idle
    mov     byte [state], '-'
.idle:
    mov     rsi, s_old
    mov     rcx, [info + 72]            ;time of the last access
    test    rcx, rcx
    jz      .out
    cmp     rcx, [boot_time]
    jle     .set
    mov     rax, [now]
    sub     rax, rcx
    js      .set
    cmp     rax, DAY
    jge     .set
    mov     rsi, s_active
    cmp     rax, 60
    jl      .set
    xor     edx, edx
    mov     ecx, 60
    div     rcx
    xor     edx, edx
    div     rcx
    mov     rdi, idle
    call    .two
    mov     al, ':'
    stosb
    mov     eax, edx
    call    .two
    mov     byte [rdi], 0
.out:
    ret
.two:
    mov     cl, 10
    div     cl                          ;ax is below 256 * 10
    add     ax, "00"
    stosw
    ret
.set:
    mov     rdi, idle
.byte:
    lodsb
    stosb
    test    al, al
    jnz     .byte
    ret

; event: a line that has only a text, rdi, and a time
event:
    mov     byte [state], ' '
    mov     rsi, s_empty
    mov     edx, 32
    call    begin
    mov     rsi, s_empty
    call    idle_field
    mov     rsi, s_empty
    jmp     pid_field

boot:
    mov     rdi, s_boot
    jmp     clock.event
clock:
    mov     rdi, s_clock
.event:
    call    event
    jmp     end_line

run_level:
    mov     qword [text_len], 0
    mov     rsi, s_run
    call    text_str
    movzx   eax, byte [r14 + UT_PID_OFF]
    call    text_byte
    mov     rdi, text
    call    event
    mov     qword [text_len], 0
    mov     byte [text], 0
    cmp     byte [r14 + UT_PID_OFF + 1], 0
    je      .end
    mov     rsi, s_last
    call    text_str
    movzx   eax, byte [r14 + UT_PID_OFF + 1]
    mov     ecx, 'S'
    cmp     al, 'N'                     ;there was none before
    cmove   eax, ecx
    call    text_byte
.end:
    jmp     end

init:
    mov     rsi, s_empty
    call    process
    jmp     end
login:
    lea     rsi, [r14 + UT_USER_OFF]
    call    process
    jmp     end
dead:
    mov     rsi, s_empty
    call    process
    mov     rsi, text
    mov     edx, 512
    mov     r8d, 8
    call    field
    mov     qword [text_len], 0
    mov     rsi, s_term
    call    text_str
    movzx   eax, word [r14 + UT_EXIT_OFF]
    call    text_num
    mov     rsi, s_status
    call    text_str
    movzx   eax, word [r14 + UT_EXIT_OFF + 2]
    call    text_num
    jmp     end

; process: a line up to the process, and [text] = its id
process:
    mov     byte [state], ' '
    lea     rdi, [r14 + UT_LINE_OFF]
    mov     edx, UT_LINESIZE
    call    begin
    mov     rsi, s_empty
    call    idle_field
    call    pid_of
    call    pid_field
    mov     qword [text_len], 0
    mov     rsi, s_id
    call    text_str
    lea     rsi, [r14 + UT_ID_OFF]
    mov     edx, 4
    jmp     text_bytes
