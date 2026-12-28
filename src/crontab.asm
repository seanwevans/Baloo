; src/crontab.asm -- crontab(1): keep a table of commands, and run them.
;
; Usage: crontab [FILE | -]
;        crontab -e | -l | -r
;        crontab -n SECONDS
;   -e  edit the table with $VISUAL, $EDITOR or vi
;   -l  print it
;   -n  print the commands that the table has for the minute with this time, in
;       seconds since 1970
;   -r  remove the table
;
; A line has the minute, hour, day of the month, month and day of the week, and
; then a command for /bin/sh. Each of the five is "*", a number, a name such as
; jan or mon, a range such as 1-5, or a list of these; "/2" after "*" or a range
; takes every second one. When both days are not "*", one of them is enough.
; @hourly, @daily, @midnight, @weekly, @monthly, @yearly, @annually and @reboot
; take the place of all five. A "%" in the command is a newline, and what is
; after the first one is its input; "\%" is a "%". Lines such as NAME=value set
; variables for the commands below them.
;
; The table is kept in $HOME/.baloo_crontab. There is no daemon for it: crontab
; leaves one process in the background that runs the commands, in local time,
; until the table is removed. After a restart of the system, any call of crontab
; starts it again, and @reboot is for that. Output is mailed to the user, or to
; the variable MAILTO unless that is empty.

    %include "include/sysdefs.inc"

    %define PROG "crontab"

    %include "include/util.inc"
    %include "include/slurp.inc"
    %include "include/accounts.inc"
    %include "include/timezone.inc"
    %include "include/jobs.inc"

    %define SYS_RENAME_ID 82
    %define SYS_FORK 57
    %define SYS_WAIT4 61
    %define WNOHANG 1
    %define VARS_MAX 256
    %define LOCK_FLAGS 0x42             ;O_RDWR | O_CREAT
    %define MISSED 180                  ;seconds that it makes up for

section .bss
    path        resb HOME_CAP
    new_path    resb HOME_CAP
    lock_path   resb HOME_CAP
    out_fd      resq 1
    lock_fd     resq 1
    env         resq VARS_MAX + 8       ;of the commands
    env_count   resq 1
    var_mem     resb 4 * HOME_CAP       ;their own variables
    fields      resq 5                  ;a bit for each minute, hour, ...
    stars       resb 5                  ;those that begin with "*"
    is_reboot   resb 1
    line_no     resq 1
    edit_argv   resq 6
    job_argv    resq 4
    subject     resb 256
    wait_status resq 1
    table       resq 1
    table_len   resq 1
    answer      resb 256

section .rodata
    optstring   db "eln:r", 0
    dash        db "-", 0
    suffix      db "/.baloo_crontab", 0
    new_suffix  db "/.baloo_crontab.new", 0
    lock_suffix db "/.baloo_crontab.lock", 0
    sh_path     db "/bin/sh", 0
    sh_c        db "-c", 0
    env_shell   db "SHELL=/bin/sh", 0
    env_path    db "PATH=/usr/local/bin:/usr/bin:/bin", 0
    env_home    db "HOME=", 0
    env_logname db "LOGNAME=", 0
    env_user    db "USER=", 0
    env_mailto  db "MAILTO=", 0
    env_sh      db "SHELL=", 0
    env_mail    db "MAIL=", 0
    env_tz      db "TZ=", 0
    in_visual   db "VISUAL=", 0
    in_editor   db "EDITOR=", 0
    vi          db "vi", 0
    edit_tail   db ' "$1"', 0
    s_cron      db "Cron: ", 0
    s_line      db ": line ", 0
    s_bad       db ": ", 0
    s_field     db "this is not a valid time", 0
    s_command   db "there is no command", 0
    s_again     db "Edit the table again? [y/n] ", 0
    months      db "janfebmaraprmayjunjulaugsepoctnovdec"
    days        db "sunmontuewedthufrisat"
; first, last and names of each field
    limits      db 0, 59, 0, 23, 1, 31, 1, 12, 0, 7
    aliases     db "reboot", 0, 0
    db "hourly", 0, "0 * * * *", 0
    db "daily", 0, "0 0 * * *", 0
    db "midnight", 0, "0 0 * * *", 0
    db "weekly", 0, "0 0 * * 0", 0
    db "monthly", 0, "0 0 1 * *", 0
    db "yearly", 0, "0 0 1 1 *", 0
    db "annually", 0, "0 0 1 1 *", 0, 0

section .text
global _start

_start:
    args_init
    xor     ebx, ebx
    mov     rdi, [opt_envp]
    call    tz_init
.options:
    mov     rdi, optstring
    call    getopt
    test    al, al
    jz      .parsed
    cmp     al, '?'
    je      .usage
    test    bl, bl                      ;only one of them
    jnz     .usage
    mov     bl, al
    cmp     al, 'n'
    jne     .options
    mov     rdi, [opt_arg]
    call    parse_uint
    jc      .usage
    mov     rbp, rax
    jmp     .options
.parsed:
    mov     rdi, path
    mov     rsi, suffix
    call    home_path
    mov     rdi, new_path
    mov     rsi, new_suffix
    call    home_path
    mov     rdi, lock_path
    mov     rsi, lock_suffix
    call    home_path
    call    next_arg
    mov     r12, rax
    test    rax, rax
    jz      .noargs
    test    bl, bl
    jnz     .usage
    call    next_arg
    test    rax, rax
    jnz     .usage
.noargs:
    cmp     bl, 'l'
    je      .list
    cmp     bl, 'r'
    je      .remove
    cmp     bl, 'e'
    je      edit
    cmp     bl, 'n'
    je      .show

    test    r12, r12                    ;read all of it before changing anything
    jnz     .install
    mov     r12, dash
.install:
    mov     rdi, r12
    call    open_in
    jc      .failed
    mov     rdi, rax
    call    slurp
    mov     rax, [slurp_err]
    test    rax, rax
    js      .unreadable
    call    set_table
    call    check_table
    jc      .failed
    call    install
    jc      .new_failed
    xor     r12d, r12d                  ;this is no restart
    call    start
    finish  0
.new_failed:
    mov     r12, new_path
    jmp     .unreadable

.list:
    call    read_table
    jc      .no_table
    mov     rsi, [table]
    mov     rdx, [table_len]
    call    out_buf
    mov     r12d, 1
    call    start
    finish  0
.show:
    call    read_table
    jc      .no_table
    mov     rdi, rbp
    mov     r12d, 1
    call    run_table
    finish  0
.no_table:
    cmp     rax, -ENOENT
    je      .none
    mov     r12, path
    jmp     .unreadable
.none:
    die     1, "there is no crontab"

.remove:
    mov     r12, path
    mov     eax, SYS_UNLINK
    mov     rdi, path
    syscall
    cmp     rax, -ENOENT
    je      .done
    test    rax, rax
    js      .unreadable
.done:
    finish  0
.unreadable:
    mov     rdi, r12
    call    warn_errno
.failed:
    finish  1
.usage:
    usage   1, "crontab [FILE | - | -e | -l | -r | -n SECONDS]"

; set_table: what slurp has read is the table now
set_table:
    mov     rax, [slurp_ptr]
    mov     [table], rax
    mov     rdx, [slurp_len]
    mov     [table_len], rdx
    mov     byte [rax + rdx], 0
    ret

; read_table: read the table that is installed, or CF and rax = -errno
read_table:
    mov     rdi, path
read_file:
    push    rbx
    mov     eax, SYS_OPEN
    xor     esi, esi
    syscall
    test    rax, rax
    js      .failed
    mov     rbx, rax
    mov     rdi, rax
    call    slurp
    mov     rdi, rbx
    mov     eax, SYS_CLOSE
    syscall
    mov     rax, [slurp_err]
    test    rax, rax
    js      .failed
    call    set_table
    clc
    pop     rbx
    ret
.failed:
    pop     rbx
    stc
    ret

; write_new: the table goes to new_path; CF and rax = -errno
write_new:
    mov     eax, SYS_OPEN
    mov     rdi, new_path
    mov     esi, O_WRONLY | O_CREAT | O_TRUNC
    mov     edx, 0o600
    syscall
    test    rax, rax
    js      .failed
    mov     [out_fd], rax
    mov     rdi, rax
    mov     rsi, [table]
    mov     rdx, [table_len]
    call    write_all
    jc      remove_new
    mov     eax, SYS_CLOSE
    mov     rdi, [out_fd]
    syscall
    test    rax, rax
    js      remove_new
    clc
    ret
.failed:
    stc
    ret

; install: the same, and then it replaces the old one
install:
    call    write_new
    jc      remove_new.out
    mov     eax, SYS_RENAME_ID
    mov     rdi, new_path
    mov     rsi, path
    syscall
    test    rax, rax
    js      remove_new
    ret
remove_new:
    push    rax
    mov     eax, SYS_UNLINK
    mov     rdi, new_path
    syscall
    pop     rax
    stc
.out:
    ret

; edit: -e
edit:
    call    read_table
    jnc     .have
    cmp     rax, -ENOENT
    jne     _start.no_table
.have:
    call    write_new                   ;of nothing, when there is no table
    jc      _start.new_failed
.again:
    call    run_editor
    test    eax, eax
    jnz     .editor_failed
    mov     rdi, new_path
    call    read_file
    jc      _start.new_failed
    call    check_table
    jc      .ask
    call    install
    jc      _start.new_failed
    xor     r12d, r12d
    call    start
    finish  0
.ask:
    mov     rsi, s_again
    call    err_str
    xor     eax, eax                    ;SYS_READ
    xor     edi, edi
    mov     rsi, answer
    mov     edx, 256
    syscall
    test    rax, rax
    jle     .give_up
    mov     al, [answer]
    or      al, 32
    cmp     al, 'y'
    je      .again
.give_up:
    call    remove_new
    finish  1
.editor_failed:
    call    remove_new
    die     1, "the editor failed; the table is as it was"

; run_editor: sh -c 'EDITOR "$1"' crontab FILE -> eax = its status
run_editor:
    push    rbx
    mov     rdi, in_visual
    call    .variable
    jnz     .found
    mov     rdi, in_editor
    call    .variable
    jnz     .found
    mov     rax, vi
.found:
    mov     rbx, rax
    mov     rdi, rax
    xor     ecx, ecx
.length:
    inc     ecx
    cmp     byte [rdi + rcx - 1], 0
    jne     .length
    lea     rdi, [rcx + 16]
    call    xalloc
    mov     [edit_argv + 16], rax
    mov     rdi, rax
    mov     rsi, rbx
    call    copy
    mov     rsi, edit_tail
    call    copy
    mov     qword [edit_argv], sh_path
    mov     qword [edit_argv + 8], sh_c
    mov     qword [edit_argv + 24], util_prog
    mov     qword [edit_argv + 32], new_path
    mov     eax, SYS_FORK
    syscall
    test    rax, rax
    jz      .child
    js      .out
    mov     rbx, rax
.wait:
    mov     rdi, rbx
    mov     rsi, wait_status
    xor     edx, edx
    xor     r10d, r10d
    mov     eax, SYS_WAIT4
    syscall
    cmp     rax, -EINTR
    je      .wait
    mov     eax, [wait_status]
.out:
    pop     rbx
    ret
.child:
    mov     rdi, edit_argv
    jmp     exec_or_die
.variable:                              ;ZF when it is unset or empty
    mov     rsi, [opt_envp]
    call    __find_env
    test    rax, rax
    jz      .none
    cmp     byte [rax], 0
.none:
    ret

; copy: the string rsi to rdi, which is at its end after that
copy:
    lodsb
    mov     [rdi], al
    test    al, al
    jz      .out
    inc     rdi
    jmp     copy
.out:
    ret

; check_table: a message for each line that is wrong -> CF when there was one
check_table:
    push    rbx
    push    r12
    mov     rbx, [table]
    mov     qword [line_no], 0
    xor     r12d, r12d
.line:
    call    parse_line
    jc      .end
    test    rdx, rdx
    jz      .line
    inc     r12
    push    rdx
    mov     rsi, util_prog
    call    err_str
    mov     rsi, s_line
    call    err_str
    mov     rax, [line_no]
    call    fmt_uint
    mov     byte [rsi + rdx], 0
    call    err_str
    mov     rsi, s_bad
    call    err_str
    pop     rsi
    call    err_str
    mov     rsi, util_nl
    call    err_str
    jmp     .line
.end:
    cmp     r12, 1                      ;CF when there was none
    cmc
    pop     r12
    pop     rbx
    ret

; parse_line: the next line at rbx that is not empty or a comment, or CF at the
; end. rbx goes on to the line after it.
;   rax = 0: [fields] has the times, rsi, rcx = command
;   rax = 1: rsi, rcx = a variable, with its value after the "="
;   rdx = what is wrong, or 0
parse_line:
    push    r12
    push    r13
    push    r14
    push    r15
.next:
    mov     r14, [table]
    add     r14, [table_len]
    cmp     rbx, r14
    jae     .end
    inc     qword [line_no]
    mov     r12, rbx                    ;the line is from r12 to r13
    mov     rdi, rbx
    mov     rcx, r14
    sub     rcx, rbx
    mov     al, 10
    repne   scasb
    mov     rbx, rdi
    mov     r13, rdi
    jne     .last
    dec     r13
.last:
    call    .blanks
    cmp     r12, r13
    jae     .next
    cmp     byte [r12], '#'
    je      .next

    mov     rdi, r12                    ;NAME = value
    movzx   eax, byte [rdi]
    or      eax, 32
    cmp     al, '_' | 32
    je      .name
    sub     eax, 'a'
    cmp     eax, 25
    ja      .entry
.name:
    inc     rdi
    cmp     rdi, r13
    jae     .entry
    movzx   eax, byte [rdi]
    cmp     al, '_'
    je      .name
    cmp     al, '='
    je      .variable
    cmp     al, ' '
    je      .name_end
    cmp     al, 9
    je      .name_end
    lea     ecx, [rax - '0']
    cmp     ecx, 9
    jbe     .name
    or      eax, 32
    sub     eax, 'a'
    cmp     eax, 25
    jbe     .name
    jmp     .entry
.name_end:
    mov     rdx, rdi
.name_blank:
    inc     rdx
    cmp     rdx, r13
    jae     .entry
    cmp     byte [rdx], ' '
    je      .name_blank
    cmp     byte [rdx], 9
    je      .name_blank
    cmp     byte [rdx], '='
    jne     .entry
    mov     r15, rdx
    jmp     .value
.variable:
    mov     r15, rdi
.value:                                 ;put the name, "=" and value together
    push    rdi
    lea     rdi, [r13 + 2]
    sub     rdi, r12
    call    xalloc
    pop     rcx
    mov     r14, rax
    mov     rdi, rax
    mov     rsi, r12
    sub     rcx, r12
    rep     movsb
    mov     al, '='
    stosb
    lea     r12, [r15 + 1]
    call    .blanks
.trim:
    cmp     r13, r12
    jbe     .trimmed
    cmp     byte [r13 - 1], ' '
    je      .shorter
    cmp     byte [r13 - 1], 9
    jne     .trimmed
.shorter:
    dec     r13
    jmp     .trim
.trimmed:
    lea     rax, [r12 + 2]              ;quotes around it go away
    cmp     r13, rax
    jb      .move
    mov     al, [r12]
    cmp     al, [r13 - 1]
    jne     .move
    cmp     al, '"'
    je      .unquote
    cmp     al, "'"
    jne     .move
.unquote:
    inc     r12
    dec     r13
.move:
    mov     rsi, r12
    mov     rcx, r13
    sub     rcx, r12
    rep     movsb
    mov     rsi, r14
    mov     rcx, rdi
    sub     rcx, r14
    mov     eax, 1
    xor     edx, edx
    jmp     .good

.entry:
    mov     byte [is_reboot], 0
    cmp     byte [r12], '@'
    je      .alias
    mov     rdi, r12
    mov     rsi, r13
    call    parse_fields
    jc      .bad_field
    mov     r12, rdi
.command:
    call    .blanks
    mov     rsi, r12
    mov     rcx, r13
    sub     rcx, r12
    jbe     .no_command
    xor     eax, eax
    xor     edx, edx
.good:
    clc
    jmp     .out
.no_command:
    mov     rdx, s_command
    jmp     .bad
.bad_field:
    mov     rdx, s_field
.bad:
    xor     eax, eax
    clc
    jmp     .out
.end:
    stc
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    ret

.blanks:                                ;r12 goes past them
    cmp     r12, r13
    jae     .blank_end
    cmp     byte [r12], ' '
    je      .blank
    cmp     byte [r12], 9
    jne     .blank_end
.blank:
    inc     r12
    jmp     .blanks
.blank_end:
    ret

.alias:
    inc     r12
    mov     rdi, aliases
.try:
    cmp     byte [rdi], 0
    je      .bad_field
    mov     rsi, r12
.same:
    mov     al, [rdi]
    inc     rdi
    test    al, al
    jz      .alias_end
    cmp     rsi, r13
    jae     .skip
    cmp     al, [rsi]
    lea     rsi, [rsi + 1]
    je      .same
.skip:                                  ;the rest of the name and its fields
    mov     ecx, 2
.string:
    mov     al, [rdi]
    inc     rdi
    test    al, al
    jnz     .string
    dec     ecx
    jnz     .string
    jmp     .try
.alias_end:
    cmp     rsi, r13
    jae     .no_command
    cmp     byte [rsi], ' '
    je      .alias_found
    cmp     byte [rsi], 9
    je      .alias_found
    mov     ecx, 1
    jmp     .string
.alias_found:
    mov     r12, rsi
    mov     byte [is_reboot], 1
    cmp     byte [rdi], 0
    je      .command
    mov     byte [is_reboot], 0
    lea     rsi, [rdi + 9]              ;all are that long
    call    parse_fields
    jmp     .command

; parse_fields: rdi, up to rsi -> [fields], [stars], rdi = after them; or CF
parse_fields:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    mov     r13, rsi
    xor     ebx, ebx
.field:
    xor     r12d, r12d                  ;its bits
    mov     byte [stars + rbx], 0
.gap:
    cmp     rdi, r13
    jae     .bad
    cmp     byte [rdi], ' '
    je      .blank
    cmp     byte [rdi], 9
    jne     .item
.blank:
    inc     rdi
    jmp     .gap
.item:
    movzx   r14d, byte [limits + rbx*2]
    movzx   r15d, byte [limits + rbx*2 + 1]
    cmp     rdi, r13
    jae     .bad
    xor     r8d, r8d                    ;a "/" can follow
    cmp     byte [rdi], '*'
    jne     .number
    inc     rdi
    cmp     ebx, 4                      ;7 is Sunday once more
    jne     .star
    dec     r15d
.star:
    test    r12, r12
    jnz     .step
    mov     byte [stars + rbx], 1
    jmp     .step
.number:
    call    .value
    jc      .bad
    mov     r14, rax
    cmp     rdi, r13
    jae     .single
    cmp     byte [rdi], '-'
    jne     .single
    inc     rdi
    call    .value
    jc      .bad
    mov     r15, rax
    cmp     r14, r15
    ja      .bad
    jmp     .step
.single:
    mov     r8d, 1
.step:
    mov     ecx, 1
    cmp     rdi, r13
    jae     .fill
    cmp     byte [rdi], '/'
    jne     .fill
    inc     rdi                         ;"5/10" is "5-59/10"
    xor     r8d, r8d
    call    .digits
    jc      .bad
    test    eax, eax
    jz      .bad
    mov     ecx, eax
    jmp     .fill
.fill:
    test    r8d, r8d
    jz      .set
    mov     r15, r14
.set:
    cmp     r14, r15
    ja      .filled
    bts     r12, r14
    add     r14, rcx
    jmp     .set
.filled:
    cmp     rdi, r13
    jae     .end_field
    mov     al, [rdi]
    cmp     al, ','
    je      .comma
    cmp     al, ' '
    je      .end_field
    cmp     al, 9
    je      .end_field
.bad:
    stc
    jmp     .out
.comma:
    inc     rdi
    jmp     .item
.end_field:
    cmp     ebx, 4
    jne     .store
    mov     rax, r12                    ;7 is 0
    shr     rax, 7
    or      r12, rax
.store:
    mov     [fields + rbx*8], r12
    inc     ebx
    cmp     ebx, 5
    jb      .field
    clc
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

.value:                                 ;a number or name in the limits -> rax
    cmp     rdi, r13
    jae     .no
    movzx   eax, byte [rdi]
    sub     eax, '0'
    cmp     eax, 9
    ja      .name
    call    .digits
    jc      .no
    movzx   edx, byte [limits + rbx*2]
    cmp     eax, edx
    jb      .no
    movzx   edx, byte [limits + rbx*2 + 1]
    cmp     edx, eax                    ;CF when it is too large
    ret
.name:
    mov     rsi, months
    mov     edx, 12
    cmp     ebx, 3
    je      .names
    mov     rsi, days
    mov     edx, 7
    cmp     ebx, 4
    jne     .no
.names:
    lea     rax, [rdi + 3]
    cmp     rax, r13
    ja      .no
    movzx   eax, word [rdi]
    movzx   r9d, byte [rdi + 2]
    shl     r9d, 16
    or      eax, r9d
    or      eax, 0x202020
    xor     r9d, r9d
.look:
    mov     r10d, [rsi]
    and     r10d, 0xffffff
    cmp     eax, r10d
    je      .named
    add     rsi, 3
    inc     r9d
    cmp     r9d, edx
    jb      .look
.no:
    stc
    ret
.named:
    add     rdi, 3
    mov     eax, r9d
    cmp     ebx, 3
    jne     .known
    inc     eax
.known:
    clc
    ret
.digits:
    xor     eax, eax
    xor     edx, edx
.digit:
    cmp     rdi, r13
    jae     .number_end
    movzx   r9d, byte [rdi]
    sub     r9d, '0'
    cmp     r9d, 9
    ja      .number_end
    lea     eax, [rax + rax*4]
    lea     eax, [r9 + rax*2]
    inc     rdi
    inc     edx
    cmp     edx, 4
    jbe     .digit
    jmp     .no
.number_end:
    cmp     edx, 1                      ;CF when there is none
    ret

; is_due: ZF is clear when [fields] fit the time that local_time took apart
is_due:
    mov     rax, [cv_min]
    bt      [fields], rax
    jnc     .no
    mov     rax, [cv_hour]
    bt      [fields + 8], rax
    jnc     .no
    mov     rax, [cv_mon]
    bt      [fields + 24], rax
    jnc     .no
    mov     rax, [cv_day]
    bt      [fields + 16], rax
    setc    cl
    mov     rax, [cv_wday]
    bt      [fields + 32], rax
    setc    al
    cmp     byte [stars + 2], 0         ;both must fit when one is "*"
    jne     .both
    cmp     byte [stars + 4], 0
    jne     .both
    or      al, cl
    ret
.both:
    and     al, cl
    ret
.no:
    xor     eax, eax
    ret

; run_table: the commands for the time rdi, or those of @reboot when it is 0.
; With r12 = 1 they are only printed.
run_table:
    push    rbx
    push    r13
    push    r14
    mov     r13, rdi
    call    local_time
    call    first_vars
    mov     rbx, [table]
.line:
    call    parse_line
    jc      .out
    test    rdx, rdx
    jnz     .line
    test    eax, eax
    jnz     .variable
    push    rsi
    push    rcx
    cmp     byte [is_reboot], 0
    jne     .reboot
    test    r13, r13
    jz      .skip
    call    is_due
    jz      .skip
    jmp     .run
.reboot:
    test    r13, r13
    jnz     .skip
.run:
    pop     rdx
    pop     rsi
    test    r12, r12
    jnz     .print
    mov     eax, SYS_FORK
    push    rsi
    push    rdx
    syscall
    pop     rdx
    pop     rsi
    test    rax, rax
    jnz     .line
    call    run_command
    xor     edi, edi
    mov     eax, SYS_EXIT
    syscall
.print:
    call    out_buf
    mov     al, 10
    call    out_byte
    jmp     .line
.skip:
    pop     rcx
    pop     rsi
    jmp     .line
.variable:
    call    set_var
    jmp     .line
.out:
    pop     r14
    pop     r13
    pop     rbx
    ret

; first_vars: the variables that all commands have
first_vars:
    push    rbx
    push    r12
    mov     qword [env], env_shell
    mov     qword [env + 8], env_path
    mov     qword [env_count], 2
    call    user_name
    mov     r12, rax
    mov     rbx, var_mem
    mov     rsi, env_logname
    call    .join
    mov     rsi, env_user
    call    .join
    mov     rdi, env_home
    call    .inherit
    mov     rdi, env_mail
    call    .inherit
    mov     rdi, env_tz
    call    .inherit
    pop     r12
    pop     rbx
    ret
.join:                                  ;NAME= and the user
    mov     rdi, rbx
    push    rbx
    call    copy
    mov     rsi, r12
    call    copy
    lea     rbx, [rdi + 1]
    pop     rax
.add:
    mov     rcx, [env_count]
    mov     [env + rcx*8], rax
    mov     qword [env + rcx*8 + 8], 0
    inc     qword [env_count]
.none:
    ret
.inherit:
    push    rdi
    mov     rsi, [opt_envp]
    call    __find_env
    pop     rdi
    test    rax, rax
    jz      .none
.back:                                  ;to its name
    dec     rax
    cmp     byte [rax - 1], 0
    jne     .back
    jmp     .add

; set_var: rsi = NAME=value for the commands below
set_var:
    push    r13
    mov     r13, rsi
    xor     edx, edx                    ;in place of an old one?
.next:
    cmp     rdx, [env_count]
    jae     .new
    mov     rdi, [env + rdx*8]
    xor     ecx, ecx
.char:
    mov     al, [r13 + rcx]
    cmp     al, [rdi + rcx]
    jne     .other
    inc     rcx
    cmp     al, '='
    jne     .char
    mov     [env + rdx*8], r13
    jmp     .out
.other:
    inc     rdx
    jmp     .next
.new:
    cmp     rdx, VARS_MAX
    jae     .out
    mov     [env + rdx*8], r13
    mov     qword [env + rdx*8 + 8], 0
    inc     qword [env_count]
.out:
    pop     r13
    ret

; run_command: rsi, rdx = command, with its input after a "%"
run_command:
    push    rbx
    push    r12
    push    r13
    mov     rbx, rsi
    mov     r12, rdx
    lea     rdi, [rdx + 2]
    call    xalloc
    mov     r13, rax
    mov     rsi, rbx
    mov     rdi, rax
    lea     rcx, [rbx + r12]
    xor     r12d, r12d                  ;where the input begins
.char:
    cmp     rsi, rcx
    jae     .end
    lodsb
    cmp     al, '\'
    je      .escape
    cmp     al, '%'
    je      .percent
.put:
    stosb
    jmp     .char
.escape:
    cmp     rsi, rcx
    jae     .put
    cmp     byte [rsi], '%'
    jne     .put
    movsb
    jmp     .char
.percent:
    mov     al, 10
    test    r12, r12
    jnz     .put
    xor     al, al                      ;the command ends here
    stosb
    mov     r12, rdi
    jmp     .char
.end:
    mov     byte [rdi], 0
    xor     ebx, ebx
    test    r12, r12
    jz      .argv
    mov     byte [rdi], 10
    inc     rdi
    push    rdi
    mov     eax, JB_MEMFD
    mov     rdi, jb_name
    xor     esi, esi
    syscall
    pop     rdx
    test    rax, rax
    js      .argv
    mov     rbx, rax
    mov     rdi, rax
    mov     rsi, r12
    sub     rdx, r12
    call    write_all
    mov     eax, JB_LSEEK
    mov     rdi, rbx
    xor     esi, esi
    xor     edx, edx
    syscall

.argv:
    mov     rdi, env_sh
    call    .variable
    test    rax, rax
    jnz     .shell
    mov     rax, sh_path
.shell:
    mov     [job_argv], rax
    mov     qword [job_argv + 8], sh_c
    mov     [job_argv + 16], r13
    mov     rdi, subject                ;"Cron: " and a part of the command
    mov     rsi, s_cron
    call    copy
    mov     rsi, r13
.subject:
    lodsb
    test    al, al
    jz      .named
    stosb
    cmp     rdi, subject + 200
    jb      .subject
.named:
    mov     byte [rdi], 0
    mov     rdi, env_mailto
    call    .variable
    mov     r8, rax
    mov     r9d, MAIL_OUTPUT
    test    rax, rax
    jz      .to_user
    cmp     byte [rax], 0
    jne     .run
    mov     r9d, MAIL_NEVER
    jmp     .run
.to_user:
    push    r9
    call    user_name
    pop     r9
    mov     r8, rax
.run:
    mov     rdi, job_argv
    mov     rsi, env
    mov     rdx, rbx
    mov     rcx, subject
    call    run_mailed
    pop     r13
    pop     r12
    pop     rbx
    ret
.variable:
    mov     rsi, env
    jmp     __find_env

; start: a process for the table, unless there is one. r12 = 1 when the table
; was there before, so that the system may have been restarted.
start:
    push    rbx
    push    r13
    mov     rdi, lock_path
    mov     esi, LOCK_FLAGS
    call    lock_file
    jc      .out                        ;there is one
    mov     [lock_fd], rax
    call    detach
    jc      .out
    test    r12, r12
    jz      .begin
    xor     r12d, r12d
    xor     edi, edi
    call    run_table                   ;@reboot
.begin:
    xor     r12d, r12d
    mov     eax, SYS_TIME
    xor     edi, edi
    syscall
    xor     edx, edx
    mov     ecx, 60
    div     rcx
    imul    r13, rax, 60                ;the last minute that is done
.minute:
    add     r13, 60
.sleep:
    mov     rdi, r13
    call    sleep_until
    jc      .sleep
.reap:                                  ;the minutes that are done
    mov     rdi, -1
    mov     rsi, wait_status
    mov     edx, WNOHANG
    xor     r10d, r10d
    mov     eax, SYS_WAIT4
    syscall
    test    rax, rax
    jg      .reap
    call    read_table
    jc      .end
    mov     eax, SYS_TIME
    xor     edi, edi
    syscall
    mov     rcx, rax
    sub     rcx, r13
    cmp     rcx, MISSED                 ;after a pause, do not run it all
    jle     .run
    xor     edx, edx
    mov     ecx, 60
    div     rcx
    imul    r13, rax, 60
.run:
    mov     eax, SYS_FORK               ;what it needs is free after it
    syscall
    test    rax, rax
    jnz     .minute
    mov     rdi, r13
    call    run_table
.children:
    mov     rdi, -1
    xor     esi, esi
    xor     edx, edx
    xor     r10d, r10d
    mov     eax, SYS_WAIT4
    syscall
    test    rax, rax
    jg      .children
.end:
    xor     edi, edi
    mov     eax, SYS_EXIT
    syscall
.out:
    pop     r13
    pop     rbx
    ret
