; include/atjobs.inc -- the jobs of at and batch.
;
; A job is a file in $HOME/.baloo_at: a script for /bin/sh that begins with the
; umask, the environment and the directory of the one who made it. The name of
; the file is "a.17.1798491600.0": its queue, or "=" while it runs, its number,
; its time and MAIL_... for its output. A process waits for that time, with a
; lock on the file, and removes the file when the job is done. Without the file
; the process ends.
;
; When a job has no such process, because the system was restarted, the next
; call of at or batch starts one.
;
;   jobs_dir    make the directory, and wait for the jobs that nobody waits for
;   add_job     al = queue, rdi = time, rsi = text, rdx = length, cl = MAIL_...
;               -> a message about it, and a process that waits
;   next_job    -> CF set, or [job_name], [job_queue], [job_id], [job_time] and
;               [job_mail] of the next one. [dir_pos] = -1 starts again.
;   job_path    the path of [job_name] -> rdi
;   say_time    rdi = time, like "Mon Dec 28 21:00:00 2026", to out_str
;
; Needs what include/jobs.inc does, and include/timezone.inc and
; include/datefmt.inc.

    %define AT_GETDENTS 217
    %define AT_GETCWD 79
    %define AT_UMASK 95
    %define AT_SETPRIORITY 141
    %define AT_AFFINITY 204
    %define AT_RENAME 82
    %define AT_FSTAT 5
    %define EEXIST 17
    %define AT_NEW 0xc2                 ;O_RDWR | O_CREAT | O_EXCL
    %define DIR_CAP 65536

section .bss
    spool       resb HOME_CAP + 64      ;path of the directory, with a "/"
    spool_end   resq 1
    dir_fd      resq 1
    dir_buf     resb DIR_CAP
    dir_len     resq 1
    dir_pos     resq 1
    job_name    resq 1
    job_id      resq 1
    job_time    resq 1
    job_queue   resb 1
    job_mail    resb 1
    job_file    resb HOME_CAP + 64
    old_file    resb HOME_CAP + 64
    here_dir    resb HOME_CAP
    job_argv    resq 3
    job_subject resb 64
    load_buf    resb 64
    cpu_set     resb 1024

section .rodata
    at_spool    db "/.baloo_at", 0
    at_seq      db ".seq", 0
    at_shell    db "/bin/sh", 0
    at_load     db "/proc/loadavg", 0
    at_format   db "%a %b %e %H:%M:%S %Y", 0
    at_job      db "job ", 0
    at_at       db " at ", 0
    at_subject  db "Output from your job ", 0
    at_first    db "#!/bin/sh", 10, "umask ", 0
    at_export   db "; export ", 0
    at_cd       db "cd ", 0
    at_no_cd    db " || {", 10, 9, "echo 'cannot go to the directory of the job' >&2", 10
    db 9, "exit 1", 10, "}", 10, 0
; these belong to the terminal or the shell
    at_leave    db "TERM", 0, "DISPLAY", 0, "_", 0, "SHELLOPTS", 0, "BASHOPTS", 0
    db "BASH_VERSINFO", 0, "EUID", 0, "GROUPS", 0, "PPID", 0, "UID", 0
    db "SHLVL", 0, "PWD", 0, "OLDPWD", 0, 0

section .text

jobs_dir:
    push    rbx
    mov     rdi, spool
    mov     rsi, at_spool
    call    home_path
    mov     [spool_end], rdi
    mov     eax, SYS_MKDIR
    mov     rdi, spool
    mov     esi, 0o700
    syscall
    test    rax, rax
    jns     .made
    cmp     rax, -EEXIST
    jne     .failed
.made:
    mov     eax, SYS_OPEN
    mov     rdi, spool
    mov     esi, 0x90000                ;O_DIRECTORY | O_CLOEXEC
    syscall
    test    rax, rax
    js      .failed
    mov     [dir_fd], rax
    mov     rdi, [spool_end]
    mov     byte [rdi], '/'
    inc     qword [spool_end]
    mov     qword [dir_pos], -1
.next:
    call    next_job
    jc      .out
    cmp     byte [job_queue], '='       ;never run anything twice
    je      .next
    call    job_path
    mov     esi, 2                      ;O_RDWR
    call    lock_file
    jc      .next
    call    wait_for_job
    jmp     .next
.out:
    mov     qword [dir_pos], -1
    pop     rbx
    ret
.failed:
    mov     rdi, spool
    call    warn_errno
    finish  1

; job_path: [job_file] = the path of [job_name]
job_path:
    mov     rdi, job_file
    mov     rsi, spool
    call    .copy
    mov     rsi, [job_name]
    call    .copy
    mov     rdi, job_file
    ret
.copy:
    lodsb
    mov     [rdi], al
    test    al, al
    jz      .out
    inc     rdi
    jmp     .copy
.out:
    ret

next_job:
    cmp     qword [dir_pos], -1
    jne     .entry
    mov     eax, JB_LSEEK
    mov     rdi, [dir_fd]
    xor     esi, esi
    xor     edx, edx
    syscall
.read:
    mov     eax, AT_GETDENTS
    mov     rdi, [dir_fd]
    mov     rsi, dir_buf
    mov     edx, DIR_CAP
    syscall
    mov     qword [dir_pos], 0
    mov     [dir_len], rax
    test    rax, rax
    jle     .end
.entry:
    mov     rcx, [dir_pos]
    cmp     rcx, [dir_len]
    jge     .read
    lea     rdi, [dir_buf + rcx]
    movzx   eax, word [rdi + 16]
    add     [dir_pos], rax
    add     rdi, 19
    mov     [job_name], rdi
    mov     al, [rdi]                   ;Q.ID.TIME.MAIL
    mov     [job_queue], al
    cmp     al, '.'
    je      .entry
    cmp     byte [rdi + 1], '.'
    jne     .entry
    add     rdi, 2
    call    .number
    jc      .entry
    mov     [job_id], rax
    call    .number
    jc      .entry
    mov     [job_time], rax
    mov     al, [rdi]
    sub     al, '0'
    cmp     al, 2
    ja      .entry
    mov     [job_mail], al
    cmp     byte [rdi + 1], 0
    jne     .entry
    clc
    ret
.end:
    mov     qword [dir_pos], -1
    stc
    ret
.number:                                ;and the "." after it
    xor     eax, eax
    xor     edx, edx
.digit:
    movzx   ecx, byte [rdi]
    inc     rdi
    cmp     cl, '.'
    je      .dot
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .bad
    imul    rax, rax, 10
    add     rax, rcx
    inc     edx
    cmp     edx, 17
    jbe     .digit
.bad:
    stc
    ret
.dot:
    cmp     edx, 1
    ret

; add_job: rbx = text, r12 = its length, r13 = time, r14 = file, rbp = the end
; of the header in memory
add_job:
    push    rbx
    push    rbp
    push    r12
    push    r13
    push    r14
    mov     r13, rdi
    mov     rbx, rsi
    mov     r12, rdx
    push    rax
    push    rcx
    call    new_id                      ;this looks at the other jobs
    mov     [job_id], rax
    pop     rcx
    pop     rax
    mov     [job_queue], al
    mov     [job_mail], cl
    mov     [job_time], r13
    mov     rdi, job_file
    mov     al, [job_queue]
    call    job_file_name
    mov     eax, SYS_OPEN
    mov     rdi, job_file
    mov     esi, AT_NEW
    mov     edx, 0o600
    syscall
    test    rax, rax
    js      .failed
    mov     r14, rax
    mov     rdi, rax                    ;before anyone else sees it
    mov     esi, JB_LOCK_EX_NB
    mov     eax, JB_FLOCK
    syscall
    call    job_header
    mov     rdi, r14
    mov     rsi, rax
    call    write_all
    jc      .unwritten
    mov     rdi, r14
    mov     rsi, rbx
    mov     rdx, r12
    call    write_all
    jc      .unwritten

    mov     rsi, at_job
    call    err_str
    mov     rax, [job_id]
    call    fmt_uint
    mov     byte [rsi + rdx], 0
    call    err_str
    mov     rsi, at_at
    call    err_str
    mov     rdi, r13
    call    time_text
    call    err_str
    mov     rsi, util_nl
    call    err_str
    mov     rax, r14
    call    wait_for_job
    pop     r14
    pop     r13
    pop     r12
    pop     rbp
    pop     rbx
    ret
.unwritten:
    push    rax
    mov     eax, SYS_UNLINK
    mov     rdi, job_file
    syscall
    pop     rax
.failed:
    mov     rdi, job_file
    call    warn_errno
    finish  1

; job_file_name: rdi = where to write the path of a job, al = its queue
job_file_name:
    push    rax
    mov     rsi, spool
    call    job_path.copy
    pop     rax
    stosb
    mov     rax, [job_id]
    call    .number
    mov     rax, [job_time]
    call    .number
    mov     al, '.'
    stosb
    mov     al, [job_mail]
    add     al, '0'
    stosb
    mov     byte [rdi], 0
    ret
.number:
    mov     byte [rdi], '.'
    inc     rdi
    push    rdi
    call    fmt_uint
    pop     rdi
    mov     rcx, rdx
    rep     movsb
    ret

; new_id: rax = the number after the last one, which is in the file .seq
new_id:
    push    rbx
    push    r12
    mov     rdi, [spool_end]
    mov     rsi, at_seq
    call    job_path.copy
    mov     eax, SYS_OPEN
    mov     rdi, spool
    mov     esi, 0x42                   ;O_RDWR | O_CREAT
    mov     edx, 0o600
    syscall
    test    rax, rax
    js      jobs_dir.failed
    mov     rbx, rax
    mov     rdi, rax
    mov     esi, 2                      ;LOCK_EX, and wait
    mov     eax, JB_FLOCK
    syscall
    xor     eax, eax                    ;SYS_READ
    mov     rdi, rbx
    mov     rsi, load_buf
    mov     edx, 17
    syscall
    xor     r12d, r12d
    test    rax, rax
    jle     .known
    mov     byte [load_buf + rax], 0
    mov     rsi, load_buf
.digit:
    movzx   ecx, byte [rsi]
    inc     rsi
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .known
    imul    r12, r12, 10
    add     r12, rcx
    jmp     .digit
.known:
    mov     qword [dir_pos], -1         ;when the file was lost
.job:
    call    next_job
    jc      .last
    cmp     r12, [job_id]
    cmovb   r12, [job_id]
    jmp     .job
.last:
    inc     r12
    mov     eax, JB_LSEEK
    mov     rdi, rbx
    xor     esi, esi
    xor     edx, edx
    syscall
    mov     rax, r12
    call    fmt_uint
    mov     rdi, rbx
    call    write_all
    mov     rdi, rbx
    mov     eax, SYS_CLOSE
    syscall
    mov     rax, [spool_end]
    mov     byte [rax], 0
    mov     rax, r12
    pop     r12
    pop     rbx
    ret

; job_header: rax, rdx = what a job begins with
job_header:
    push    rbx
    push    r12
    push    r13
    xor     edi, edi                    ;how much room do the variables need?
    mov     rbx, [opt_envp]
.size:
    mov     rsi, [rbx]
    add     rbx, 8
    test    rsi, rsi
    jz      .sized
.char:
    add     rdi, 4                      ;a quote becomes four characters
    lodsb
    test    al, al
    jnz     .char
    add     rdi, 32
    jmp     .size
.sized:
    lea     rdi, [rdi*2 + 5*HOME_CAP]   ;the names are there twice
    call    xalloc
    mov     r12, rax
    mov     rdi, rax
    mov     rsi, at_first
    call    job_path.copy
    push    rdi
    mov     eax, AT_UMASK
    xor     edi, edi
    syscall
    mov     rbx, rax
    mov     edi, eax
    mov     eax, AT_UMASK
    syscall
    pop     rdi
    mov     ecx, 9
.octal:
    mov     eax, ebx
    shr     eax, cl
    and     al, 7
    add     al, '0'
    stosb
    sub     ecx, 3
    jns     .octal
    mov     al, 10
    stosb

    mov     rbx, [opt_envp]
.variable:
    mov     r13, [rbx]
    add     rbx, 8
    test    r13, r13
    jz      .directory
    call    can_export
    jc      .variable
    mov     rsi, r13
.name:
    lodsb
    stosb
    cmp     al, '='
    jne     .name
    call    .quoted
    push    rsi
    mov     rsi, at_export
    call    job_path.copy
    pop     rsi
    mov     rsi, r13
.again:
    lodsb
    cmp     al, '='
    je      .exported
    stosb
    jmp     .again
.exported:
    mov     al, 10
    stosb
    jmp     .variable

.directory:
    push    rdi
    mov     eax, AT_GETCWD
    mov     rdi, here_dir
    mov     esi, HOME_CAP
    syscall
    pop     rdi
    test    rax, rax
    jle     .out                        ;it stays where it is
    mov     rsi, at_cd
    call    job_path.copy
    mov     rsi, here_dir
    call    .quoted
    mov     rsi, at_no_cd
    call    job_path.copy
.out:
    mov     rax, r12
    mov     rdx, rdi
    sub     rdx, r12
    pop     r13
    pop     r12
    pop     rbx
    ret

.quoted:                                ;the string rsi, in quotes
    mov     al, "'"
    stosb
.value:
    lodsb
    test    al, al
    jz      .quote
    stosb
    cmp     al, "'"
    jne     .value
    mov     eax, "\''"                  ;one inside becomes '\''
    stosb
    shr     eax, 8
    stosb
    shr     eax, 8
    stosb
    jmp     .value
.quote:
    mov     al, "'"
    stosb
    ret

; can_export: CF is set for r13 = "NAME=value" that a shell cannot have, or that
; is not for the job
can_export:
    push    rdi
    mov     rsi, r13
    xor     ecx, ecx
.char:
    movzx   eax, byte [rsi + rcx]
    cmp     al, '='
    je      .end
    cmp     al, '_'
    je      .next
    lea     edx, [rax - '0']
    cmp     edx, 9
    jbe     .digit
    or      eax, 32
    sub     eax, 'a'
    cmp     eax, 25
    ja      .no
.next:
    inc     rcx
    jmp     .char
.digit:
    test    rcx, rcx
    jnz     .next
.no:
    pop     rdi
    stc
    ret
.end:
    test    rcx, rcx
    jz      .no
    mov     rdi, at_leave
.listed:
    cmp     byte [rdi], 0
    je      .yes
    xor     edx, edx
.compare:
    mov     al, [rdi + rdx]
    test    al, al
    jz      .whole
    cmp     al, [rsi + rdx]
    jne     .other
    inc     rdx
    jmp     .compare
.whole:
    cmp     rdx, rcx
    je      .no
.other:
    mov     al, [rdi]
    inc     rdi
    test    al, al
    jnz     .other
    jmp     .listed
.yes:
    pop     rdi
    clc
    ret

; wait_for_job: rax = the file of the current job, with its lock. A new process
; waits for it and runs it; this one goes on.
wait_for_job:
    push    rbx
    mov     rbx, rax
    call    detach
    jc      .out
.sleep:
    mov     rdi, [job_time]
    call    sleep_until
    jc      .look
    cmp     byte [job_queue], 'b'       ;batch waits until there is less to do
    jne     .run
    call    is_busy
    jnc     .run
    mov     eax, SYS_TIME
    xor     edi, edi
    syscall
    lea     rdi, [rax + 60]
    call    sleep_until
.look:
    call    .exists
    jnz     .sleep
    jmp     .end
.out:
    pop     rbx
    ret

.exists:                                ;ZF is set when it was removed
    mov     eax, AT_FSTAT
    mov     rdi, rbx
    mov     rsi, dir_buf
    syscall
    cmp     qword [dir_buf + 16], 0     ;st_nlink
    ret

.run:
    call    .exists
    jz      .end
    mov     rdi, old_file               ;show that it runs now
    mov     al, [job_queue]
    call    job_file_name
    mov     rdi, job_file
    mov     al, '='
    call    job_file_name
    mov     eax, AT_RENAME
    mov     rdi, old_file
    mov     rsi, job_file
    syscall
    test    rax, rax
    js      .end
    movzx   edx, byte [job_queue]       ;a higher letter is less important
    or      edx, 32
    sub     edx, 'a'
    add     edx, edx
    jz      .nice
    mov     eax, AT_SETPRIORITY
    xor     edi, edi
    xor     esi, esi
    syscall
.nice:
    mov     rdi, job_subject
    mov     rsi, at_subject
    call    job_path.copy
    push    rdi
    mov     rax, [job_id]
    call    fmt_uint
    pop     rdi
    mov     rcx, rdx
    rep     movsb
    mov     byte [rdi], 0
    mov     qword [job_argv], at_shell
    mov     qword [job_argv + 8], job_file
    call    user_name
    mov     r8, rax
    mov     rdi, job_argv
    mov     rsi, [opt_envp]
    xor     edx, edx
    mov     rcx, job_subject
    movzx   r9d, byte [job_mail]
    call    run_mailed
    mov     eax, SYS_UNLINK
    mov     rdi, job_file
    syscall
.end:
    xor     edi, edi
    mov     eax, SYS_EXIT
    syscall

; is_busy: CF is set when more processes want to run than there are processors,
; or 1.5 when there is only one
is_busy:
    mov     eax, AT_AFFINITY
    xor     edi, edi
    mov     esi, 1024
    mov     rdx, cpu_set
    syscall
    xor     r8d, r8d
    mov     ecx, 127
.count:
    popcnt  rax, [cpu_set + rcx*8]
    add     r8, rax
    dec     ecx
    jns     .count
    imul    r8, r8, 100
    cmp     r8, 150
    jae     .limit
    mov     r8d, 150
.limit:
    push    r8
    mov     rdi, at_load
    mov     eax, SYS_OPEN
    xor     esi, esi
    syscall
    test    rax, rax
    js      .free
    push    rax
    mov     rdi, rax
    mov     rsi, load_buf
    mov     edx, 63
    xor     eax, eax
    syscall
    pop     rdi
    mov     eax, SYS_CLOSE
    syscall
    mov     rsi, load_buf               ;"0.42 ..."
    xor     eax, eax
.digit:
    movzx   ecx, byte [rsi]
    inc     rsi
    cmp     cl, '.'
    je      .digit
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .known
    lea     eax, [rax + rax*4]
    lea     eax, [rcx + rax*2]
    jmp     .digit
.known:
    pop     r8
    cmp     r8, rax                     ;CF when the load is higher
    ret
.free:
    pop     r8
    clc
    ret

; time_text: rdi = time -> rsi = text
time_text:
    call    local_time
    mov     rsi, at_format
    call    date_text
    mov     rsi, date_out
    ret
