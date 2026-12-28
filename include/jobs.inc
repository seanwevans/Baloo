; include/jobs.inc -- commands that run later: what at, batch and crontab share.
;
;   home_path   rdi = buffer of HOME_CAP bytes, rsi = what to put after $HOME
;               -> rdi = the end of the path; exits when there is no HOME
;   lock_file   rdi = path, esi = flags for open -> rax = descriptor, with a
;               lock that children inherit. CF set when that cannot be done;
;               then rax = -errno, which is -EAGAIN when someone has the lock.
;   detach      rax = descriptor to keep -> go on in a new process, which does
;               not belong to the terminal, with CF clear, and in the old one,
;               where the descriptor is closed, with CF set
;   run_mailed  rdi = arguments, rsi = environment, rdx = descriptor of its
;               standard input or 0 for none, rcx = subject, r8 = recipient,
;               r9 = MAIL_... : run a program, wait for it, and mail what it
;               prints
;   sleep_until rdi = time in seconds since 1970. Returns after a minute at
;               the latest, as the clock can change; CF set when it is not yet
;               that time.
;   user_name   -> rax = $LOGNAME, or the name of the user from /etc/passwd
;
; No daemon belongs to this: whoever has something to run later leaves a
; process behind that waits for it. The mail goes to mailx. When that does not
; work, the text is added to $HOME/.baloo_output instead.
;
; Preserves rbx, rbp and r12-r15. Needs include/util.inc, include/slurp.inc and
; include/accounts.inc.

    %ifndef BALOO_JOBS_INC
    %define BALOO_JOBS_INC

    %define HOME_CAP 4096
    %define MAIL_OUTPUT 0               ;when there is any
    %define MAIL_NEVER 1
    %define MAIL_ALWAYS 2

    %define JB_DUP2 33
    %define JB_NANOSLEEP 35
    %define JB_FORK 57
    %define JB_WAIT4 61
    %define JB_FLOCK 73
    %define JB_LSEEK 8
    %define JB_SETSID 112
    %define JB_MEMFD 319
    %define JB_LOCK_EX_NB 6
    %define JB_CLOEXEC 0x80000
    %define JB_APPEND 0x441             ;O_WRONLY | O_CREAT | O_APPEND

section .bss
    jb_path     resb HOME_CAP
    jb_time     resq 2
    jb_argv     resq 6
    jb_subject  resq 1
    jb_to       resq 1
    jb_when     resq 1
    jb_status   resq 1

section .rodata
    jb_home     db "HOME=", 0
    jb_logname  db "LOGNAME=", 0
    jb_null     db "/dev/null", 0
    jb_mailx    db "mailx", 0
    jb_s        db "-s", 0
    jb_output   db "/.baloo_output", 0
    jb_name     db "output", 0
    jb_nobody   db "user", 0
    jb_head     db "Subject: ", 0

section .text

home_path:
    push    rbx
    push    r12
    mov     rbx, rdi
    mov     r12, rsi
    mov     rdi, jb_home
    mov     rsi, [opt_envp]
    call    __find_env
    test    rax, rax
    jz      .none
    cmp     byte [rax], 0
    je      .none
    mov     rsi, rax
    lea     rcx, [rbx + HOME_CAP - 64]
    mov     rdi, rbx
.copy:
    lodsb
    test    al, al
    jz      .suffix
    stosb
    cmp     rdi, rcx
    jb      .copy
    die     1, "HOME is too long"
.none:
    die     1, "HOME is not set"
.suffix:
    mov     rsi, r12
.append:
    lodsb
    mov     [rdi], al
    test    al, al
    jz      .out
    inc     rdi
    jmp     .append
.out:
    pop     r12
    pop     rbx
    ret

lock_file:
    push    rbx
    mov     eax, SYS_OPEN
    mov     edx, 0o600
    syscall
    test    rax, rax
    js      .failed
    mov     rbx, rax
    mov     rdi, rax
    mov     esi, JB_LOCK_EX_NB
    mov     eax, JB_FLOCK
    syscall
    test    rax, rax
    js      .locked
    mov     rax, rbx
    pop     rbx
    clc
    ret
.locked:
    push    rax
    mov     rdi, rbx
    mov     eax, SYS_CLOSE
    syscall
    pop     rax
.failed:
    pop     rbx
    stc
    ret

detach:
    push    rbx
    mov     rbx, rax
    call    out_flush
    mov     eax, JB_FORK
    syscall
    test    rax, rax
    js      .failed
    jz      .child
    mov     rdi, rax                    ;it ends at once
    xor     esi, esi
    xor     edx, edx
    xor     r10d, r10d
    mov     eax, JB_WAIT4
    syscall
    mov     rdi, rbx
    mov     eax, SYS_CLOSE
    syscall
    pop     rbx
    stc
    ret
.failed:
    die     1, "cannot make a process"
.child:
    mov     eax, JB_SETSID
    syscall
    mov     eax, JB_FORK                ;no child of the shell
    syscall
    test    rax, rax
    jz      .grandchild
    xor     edi, edi
    mov     eax, SYS_EXIT
    syscall
.grandchild:
    mov     eax, SYS_OPEN
    mov     rdi, jb_null
    mov     esi, 2                      ;O_RDWR
    syscall
    push    rax
    xor     esi, esi
.standard:
    mov     rdi, [rsp]
    mov     eax, JB_DUP2
    push    rsi
    syscall
    pop     rsi
    inc     esi
    cmp     esi, 3
    jb      .standard
    pop     rax
.close:                                 ;what else the caller had open
    cmp     rsi, rbx
    je      .closed
    mov     rdi, rsi
    push    rsi
    mov     eax, SYS_CLOSE
    syscall
    pop     rsi
.closed:
    inc     esi
    cmp     esi, 1024
    jb      .close
    pop     rbx
    clc
    ret

sleep_until:
    push    rbx
    mov     rbx, rdi
    mov     eax, SYS_TIME
    xor     edi, edi
    syscall
    sub     rbx, rax
    jle     .now
    mov     eax, 60
    cmp     rbx, rax
    cmova   rbx, rax
    mov     [jb_time], rbx
    mov     qword [jb_time + 8], 0
    mov     eax, JB_NANOSLEEP
    mov     rdi, jb_time
    xor     esi, esi
    syscall
    pop     rbx
    stc
    ret
.now:
    pop     rbx
    clc
    ret

user_name:
    mov     rdi, jb_logname
    mov     rsi, [opt_envp]
    call    __find_env
    test    rax, rax
    jz      .system
    cmp     byte [rax], 0
    jne     .out
.system:
    mov     eax, SYS_GETUID
    syscall
    mov     edi, eax
    call    uid_name
    mov     rax, jb_nobody
    jc      .out
    push    rsi                         ;it needs a 0 after it
    push    rdx
    lea     rdi, [rdx + 1]
    call    xalloc
    pop     rcx
    pop     rsi
    mov     rdi, rax
    rep     movsb
.out:
    ret

; rbx = arguments, rbp = environment, r12 = input, r13 = the output, r14 = the
; process, r15 = MAIL_...
run_mailed:
    push    rbx
    push    rbp
    push    r12
    push    r13
    push    r14
    push    r15
    mov     rbx, rdi
    mov     rbp, rsi
    mov     r12, rdx
    mov     r15, r9
    mov     [jb_subject], rcx
    mov     [jb_to], r8
    mov     eax, JB_MEMFD
    mov     rdi, jb_name
    xor     esi, esi
    syscall
    mov     r13, rax                    ;without it, the output is lost
    mov     eax, JB_FORK
    syscall
    test    rax, rax
    js      .out
    jz      .run
    mov     r14, rax
    call    .wait
    cmp     r15, MAIL_NEVER
    je      .close
    xor     esi, esi
    mov     edx, 2                      ;how long is it?
    call    .seek
    test    rax, rax
    js      .out
    jnz     .mail
    cmp     r15, MAIL_ALWAYS
    jne     .close
.mail:
    call    .rewind
    mov     eax, JB_FORK
    syscall
    test    rax, rax
    js      .close
    jz      .mailx
    mov     r14, rax
    call    .wait
    cmp     dword [jb_status], 0
    je      .close
    call    .keep
.close:
    mov     rdi, r13
    mov     eax, SYS_CLOSE
    syscall
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbp
    pop     rbx
    ret

.run:
    mov     rdi, r12
    xor     esi, esi
    call    .dup
    mov     rdi, r13
    mov     esi, 1
    call    .dup
    mov     rdi, r13
    mov     esi, 2
    call    .dup
    call    .close_all
    mov     [opt_envp], rbp
    mov     rdi, rbx
    jmp     exec_or_die

.mailx:
    mov     rdi, r13
    xor     esi, esi
    call    .dup
    call    .close_all
    mov     qword [jb_argv], jb_mailx
    mov     qword [jb_argv + 8], jb_s
    mov     rax, [jb_subject]
    mov     [jb_argv + 16], rax
    mov     rax, [jb_to]
    mov     [jb_argv + 24], rax
    mov     rdi, jb_argv
    jmp     exec_or_die

.dup:
    cmp     rdi, rsi
    je      .same
    mov     eax, JB_DUP2
    syscall
.same:
    ret
.close_all:                             ;the lock is not for them
    mov     r14d, 3
.each:
    mov     edi, r14d
    mov     eax, SYS_CLOSE
    syscall
    inc     r14d
    cmp     r14d, 1024
    jb      .each
    ret
.wait:
    mov     rdi, r14
    mov     rsi, jb_status
    xor     edx, edx
    xor     r10d, r10d
    mov     eax, JB_WAIT4
    syscall
    cmp     rax, -EINTR
    je      .wait
    ret
.rewind:
    xor     esi, esi
    xor     edx, edx
.seek:
    mov     rdi, r13
    mov     eax, JB_LSEEK
    syscall
    ret

.keep:                                  ;add the output to a file
    call    .rewind
    mov     rdi, jb_path
    mov     rsi, jb_output
    call    home_path
    mov     eax, SYS_OPEN
    mov     rdi, jb_path
    mov     esi, JB_APPEND
    mov     edx, 0o600
    syscall
    test    rax, rax
    js      .same
    mov     r14, rax
    mov     rsi, jb_head
    call    .line
    mov     rsi, [jb_subject]
    call    .line
    mov     rsi, util_nl
    call    .line
.block:
    xor     eax, eax                    ;SYS_READ
    mov     rdi, r13
    mov     rsi, jb_path
    mov     edx, HOME_CAP
    syscall
    test    rax, rax
    jle     .kept
    mov     rdx, rax
    mov     rdi, r14
    mov     rsi, jb_path
    call    write_all
    jmp     .block
.kept:
    mov     rdi, r14
    mov     eax, SYS_CLOSE
    syscall
    ret
.line:
    xor     edx, edx
.length:
    cmp     byte [rsi + rdx], 0
    je      .write
    inc     rdx
    jmp     .length
.write:
    mov     rdi, r14
    jmp     write_all

    %endif
