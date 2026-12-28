; src/lp.asm -- lp(1): send files to a printer.
;
; Usage: lp [-cmsw] [-d PRINTER] [-n COPIES] [-o OPTION] [-t TITLE] [FILE...]
;   -c  copy the files; that always happens, so they can change at once
;   -d  the printer: a device in /dev, such as lp0, or a path. Otherwise it is
;       $LPDEST, $PRINTER, /dev/usb/lp0 or /dev/lp0.
;   -m  send mail when it is printed
;   -n  how often to print it
;   -o  "banner" for a first page with the title, the user and the time, and
;       "nobanner" for none, as without it
;   -s  do not print the name of the request
;   -t  title for the banner and the mail, in place of the first file
;   -w  write to this terminal when it is printed, or send mail without one
; "-", or no operand, is standard input.
;
; Each request is a file in $HOME/.baloo_lp, and a process in the background
; that waits until it has the printer for itself. Requests of all users wait
; for each other, as each locks the device. To cancel one, remove its file. A
; request without a process, after a restart of the system, gets one when lp is
; called again. The data goes to the device as it is.

    %include "include/sysdefs.inc"

    %define PROG "lp"

    %include "include/util.inc"
    %include "include/slurp.inc"
    %include "include/permute.inc"
    %include "include/accounts.inc"
    %include "include/timezone.inc"
    %include "include/datefmt.inc"
    %include "include/jobs.inc"

    %define SYS_FSTAT 5
    %define SYS_ACCESS 21
    %define SYS_GETDENTS64 217
    %define SYS_READLINK 89
    %define SYS_IOCTL_ID 16
    %define TCGETS 0x5401
    %define LOCK_EX 2
    %define EEXIST 17
    %define EBUSY 16
    %define W_OK 2
    %define NEW_FILE 0xc2               ;O_RDWR | O_CREAT | O_EXCL
    %define DEVICE_FLAGS 0x501          ;O_WRONLY | O_APPEND | O_NOCTTY
    %define COPIES_MAX 9999
    %define BUFFER_SIZE 65536

    struc   REQUEST                     ;a file begins with this
.magic:
    resq 1
.copies:
    resq 1
.banner:
    resb 1
.mail:
    resb 1
.notify:
    resb 6
.time:
    resq 1
.title:
    resb 256
.terminal:
    resb 256
.device:
    resb HOME_CAP
.size_of:
    endstruc

    %define MAGIC 0x31706c6f6f6c6162    ;"baloolp1"

section .bss
    request     resb REQUEST.size_of
    spool       resb HOME_CAP + 64
    spool_end   resq 1
    buffer      resb BUFFER_SIZE
    entries     resb BUFFER_SIZE
    entries_len resq 1
    seq_text    resb 32
    termios     resb 64
    fd_path     resb 32
    message     resb 1024
    argv_echo   resq 4
    files       resq 1
    file_count  resq 1
    silent      resb 1

section .rodata
    optstring   db "cd:mn:o:st:w", 0
    dash        db "-", 0
    devices     db "/dev/usb/lp0", 0, "/dev/lp0", 0, 0
    dev_dir     db "/dev/", 0
    lpdest      db "LPDEST=", 0
    printer     db "PRINTER=", 0
    spool_dir   db "/.baloo_lp", 0
    seq_name    db ".seq", 0
    banner      db "banner", 0
    nobanner    db "nobanner", 0
    proc_fd     db "/proc/self/fd/", 0
    s_id        db "request id is ", 0
    s_files     db " file(s))", 10, 0
    s_stdin     db "(stdin)", 0
    s_echo      db "printf", 0
    s_format    db "%s\n", 0
    s_done      db " is printed: ", 0
    s_failed    db " could not be printed: ", 0
    s_request   db "Request ", 0
    s_banner1   db 10, 10, 10, "    Title:  ", 0
    s_banner2   db 10, 10, "    User:   ", 0
    s_banner3   db 10, 10, "    Date:   ", 0
    date_format db "%a %b %e %H:%M:%S %Y", 10, 12, 0

section .text
global _start

_start:
    args_init
    mov     rdi, [opt_envp]
    call    tz_init
    mov     qword [request + REQUEST.copies], 1
    xor     ebx, ebx                    ;printer
    xor     r12d, r12d                  ;title
.options:
    mov     rdi, optstring
    call    getopt_any
    mov     rdi, [opt_arg]
    test    al, al
    jz      .parsed
    cmp     al, 'c'
    je      .options
    cmp     al, 'd'
    je      .to
    cmp     al, 'm'
    je      .mail
    cmp     al, 'n'
    je      .copies
    cmp     al, 'o'
    je      .option
    cmp     al, 's'
    je      .silent
    cmp     al, 't'
    je      .title
    cmp     al, 'w'
    jne     .usage
    mov     byte [request + REQUEST.notify], 1
    jmp     .options
.to:
    mov     rbx, rdi
    jmp     .options
.mail:
    mov     byte [request + REQUEST.mail], 1
    jmp     .options
.silent:
    mov     byte [silent], 1
    jmp     .options
.title:
    mov     r12, rdi
    jmp     .options
.copies:
    call    parse_uint
    jc      .bad_copies
    mov     [request + REQUEST.copies], rax
    dec     rax
    cmp     rax, COPIES_MAX
    jb      .options
.bad_copies:
    die     1, "the number of copies is 1 to 9999"
.option:
    mov     rsi, banner
    call    streq
    mov     al, 1
    je      .set_banner
    mov     rdi, [opt_arg]
    mov     rsi, nobanner
    call    streq
    mov     al, 0
    jne     .bad_option
.set_banner:
    mov     [request + REQUEST.banner], al
    jmp     .options
.bad_option:
    die     1, "the options for -o are banner and nobanner"

.parsed:
    call    find_device
    mov     rdi, [opt_argc]
    lea     rdi, [rdi*8 + 16]
    call    xalloc
    mov     [files], rax
    mov     r13, rax
.operand:
    call    next_arg
    test    rax, rax
    jz      .operands
    mov     [r13], rax
    add     r13, 8
    inc     qword [file_count]
    jmp     .operand
.operands:
    cmp     qword [file_count], 0
    jne     .named
    mov     qword [r13], dash
    inc     qword [file_count]
.named:
    test    r12, r12
    jnz     .have_title
    mov     rax, [files]
    mov     r12, [rax]
    cmp     word [r12], '-'
    jne     .have_title
    mov     r12, s_stdin
.have_title:
    mov     rsi, r12
    lea     rdi, [request + REQUEST.title]
    lea     rcx, [rdi + 255]
.title_char:
    lodsb
    test    al, al
    jz      .titled
    cmp     al, ' '                     ;a control character is a space
    jae     .put
    mov     al, ' '
.put:
    stosb
    cmp     rdi, rcx
    jb      .title_char
.titled:
    cmp     byte [request + REQUEST.notify], 0
    je      .spool
    call    find_terminal
.spool:
    mov     eax, SYS_TIME
    xor     edi, edi
    syscall
    mov     [request + REQUEST.time], rax
    mov     rax, MAGIC
    mov     [request + REQUEST.magic], rax
    call    open_spool
    call    add_request
    call    resume
    finish  0
.usage:
    usage   1, "lp [-cmsw] [-d PRINTER] [-n COPIES] [-o OPTION] [-t TITLE] [FILE...]"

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

; find_device: rbx = printer or 0 -> [request + REQUEST.device]
find_device:
    test    rbx, rbx
    jnz     .named
    mov     rdi, lpdest
    call    .variable
    jnz     .named
    mov     rdi, printer
    call    .variable
    jnz     .named
    mov     rbx, devices
.try:
    mov     eax, SYS_ACCESS
    mov     rdi, rbx
    mov     esi, W_OK
    syscall
    test    rax, rax
    jns     .path
.skip:
    inc     rbx
    cmp     byte [rbx - 1], 0
    jne     .skip
    cmp     byte [rbx], 0
    jne     .try
    die     1, "there is no printer; name one with -d"
.variable:
    mov     rsi, [opt_envp]
    call    __find_env
    mov     rbx, rax
    test    rax, rax
    jz      .unset
    cmp     byte [rax], 0
.unset:
    ret
.named:
    mov     rdi, rbx                    ;a path, or a name in /dev?
    xor     ecx, ecx
.char:
    mov     al, [rdi + rcx]
    inc     rcx
    cmp     al, '/'
    je      .path
    test    al, al
    jnz     .char
    cmp     rcx, 256
    ja      .long
    lea     rdi, [request + REQUEST.device]
    mov     rsi, dev_dir
    call    copy
    jmp     .append
.path:
    lea     rdi, [request + REQUEST.device]
    cmp     byte [rbx], '/'
    je      .append
    mov     eax, 79                     ;getcwd, as the process may go on
    mov     esi, HOME_CAP / 2           ;without this directory
    syscall
    test    rax, rax
    jle     .long
    lea     rdi, [request + REQUEST.device + rax]
    mov     byte [rdi - 1], '/'
.append:
    mov     rsi, rbx
    lea     rcx, [request + REQUEST.device + HOME_CAP - 1]
.next:
    lodsb
    mov     [rdi], al
    inc     rdi
    test    al, al
    jz      .check
    cmp     rdi, rcx
    jb      .next
.long:
    die     1, "the path of the printer is too long"
.check:
    mov     eax, SYS_ACCESS
    lea     rdi, [request + REQUEST.device]
    mov     esi, W_OK
    syscall
    test    rax, rax
    js      .failed
    ret
.failed:
    lea     rdi, [request + REQUEST.device]
    call    warn_errno
    finish  1

; find_terminal: the path of the terminal, if there is one, for -w
find_terminal:
    push    rbx
    xor     ebx, ebx
.next:
    mov     eax, SYS_IOCTL_ID
    mov     edi, ebx
    mov     esi, TCGETS
    mov     rdx, termios
    syscall
    test    rax, rax
    jns     .found
    inc     ebx
    cmp     ebx, 3
    jb      .next
    jmp     .out
.found:
    mov     rdi, fd_path
    mov     rsi, proc_fd
    call    copy
    lea     eax, [rbx + '0']
    stosb
    mov     byte [rdi], 0
    mov     eax, SYS_READLINK
    mov     rdi, fd_path
    lea     rsi, [request + REQUEST.terminal]
    mov     edx, 255
    syscall
.out:
    pop     rbx
    ret

open_spool:
    mov     rdi, spool
    mov     rsi, spool_dir
    call    home_path
    mov     [spool_end], rdi
    mov     eax, SYS_MKDIR
    mov     rdi, spool
    mov     esi, 0o700
    syscall
    test    rax, rax
    jns     .made
    cmp     rax, -EEXIST
    jne     spool_failed
.made:
    mov     rax, [spool_end]
    mov     byte [rax], '/'
    inc     qword [spool_end]
    ret

spool_failed:
    mov     rdi, spool
    call    warn_errno
    finish  1

; new_name: [spool] = the path of the next request, PRINTER-NUMBER
new_name:
    push    rbx
    push    r12
    mov     rdi, [spool_end]
    mov     rsi, seq_name
    call    copy
    mov     eax, SYS_OPEN
    mov     rdi, spool
    mov     esi, 0x42                   ;O_RDWR | O_CREAT
    mov     edx, 0o600
    syscall
    test    rax, rax
    js      spool_failed
    mov     rbx, rax
    mov     rdi, rax
    mov     esi, LOCK_EX
    mov     eax, JB_FLOCK
    syscall
    xor     eax, eax                    ;SYS_READ
    mov     rdi, rbx
    mov     rsi, seq_text
    mov     edx, 17
    syscall
    mov     rdi, seq_text
    call    parse_uint
    jnc     .known
    xor     eax, eax
.known:
    lea     r12, [rax + 1]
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
    lea     rsi, [request + REQUEST.device]
    mov     rcx, rsi
.base:
    lodsb
    cmp     al, '/'
    cmove   rcx, rsi
    test    al, al
    jnz     .base
    mov     rsi, rcx
    mov     rdi, [spool_end]
    call    copy
    mov     al, '-'
    stosb
    push    rdi
    mov     rax, r12
    call    fmt_uint
    pop     rdi
    mov     rcx, rdx
    rep     movsb
    mov     byte [rdi], 0
    pop     r12
    pop     rbx
    ret

; add_request: rbx = its file, r12 = next operand, r13 = how many are left
add_request:
    push    rbx
    push    r12
    push    r13
    push    r14
.name:
    call    new_name
    mov     eax, SYS_OPEN
    mov     rdi, spool
    mov     esi, NEW_FILE
    mov     edx, 0o600
    syscall
    cmp     rax, -EEXIST                ;the number was lost
    je      .name
    test    rax, rax
    js      spool_failed
    mov     rbx, rax
    mov     rdi, rax
    mov     esi, JB_LOCK_EX_NB
    mov     eax, JB_FLOCK
    syscall
    mov     rdi, rbx
    mov     rsi, request
    mov     edx, REQUEST.size_of
    call    write_all
    jc      .unwritten
    mov     r12, [files]
    mov     r13, [file_count]
.file:
    mov     rdi, [r12]
    call    open_in
    jc      .unreadable
    mov     r14, rax
.block:
    xor     eax, eax                    ;SYS_READ
    mov     rdi, r14
    mov     rsi, buffer
    mov     edx, BUFFER_SIZE
    syscall
    test    rax, rax
    js      .bad_read
    jz      .eof
    mov     rdi, rbx
    mov     rsi, buffer
    mov     rdx, rax
    call    write_all
    jnc     .block
.unwritten:
    push    rax
    call    remove_request
    pop     rax
    jmp     spool_failed
.bad_read:
    mov     rdi, [r12]
    call    warn_errno
.unreadable:
    call    remove_request
    finish  1
.eof:
    mov     rdi, r14
    call    close_in
    add     r12, 8
    dec     r13
    jnz     .file
    cmp     byte [silent], 0
    jne     .start
    mov     rsi, s_id
    call    out_str
    mov     rsi, [spool_end]
    call    out_str
    mov     al, ' '
    call    out_byte
    mov     al, '('
    call    out_byte
    mov     rax, [file_count]
    call    out_uint
    mov     rsi, s_files
    call    out_str
.start:
    mov     rax, rbx
    call    print_later
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

remove_request:
    mov     eax, SYS_UNLINK
    mov     rdi, spool
    syscall
    ret

; resume: print what nobody waits for
resume:
    push    rbx
    push    r12
    mov     rax, [spool_end]
    mov     byte [rax], 0
    mov     eax, SYS_OPEN
    mov     rdi, spool
    mov     esi, 0x90000                ;O_DIRECTORY | O_CLOEXEC
    syscall
    test    rax, rax
    js      .out
    mov     rbx, rax
.block:
    mov     eax, SYS_GETDENTS64
    mov     rdi, rbx
    mov     rsi, entries
    mov     edx, BUFFER_SIZE
    syscall
    test    rax, rax
    jle     .out
    mov     [entries_len], rax
    xor     r12d, r12d
.entry:
    cmp     r12, [entries_len]
    jae     .block
    lea     rsi, [entries + r12 + 19]
    movzx   eax, word [entries + r12 + 16]
    add     r12, rax
    cmp     byte [rsi], '.'
    je      .entry
    mov     rdi, [spool_end]
    call    copy
    mov     rdi, spool
    mov     esi, 2                      ;O_RDWR
    call    lock_file
    jc      .entry
    push    rax
    mov     rdi, rax
    mov     rsi, request
    mov     edx, REQUEST.size_of
    xor     eax, eax                    ;SYS_READ
    syscall
    mov     rcx, rax
    pop     rax
    cmp     rcx, REQUEST.size_of
    jne     .foreign
    mov     rdx, MAGIC
    cmp     [request + REQUEST.magic], rdx
    jne     .foreign
    call    print_later
    jmp     .entry
.foreign:
    mov     rdi, rax
    mov     eax, SYS_CLOSE
    syscall
    jmp     .entry
.out:
    pop     r12
    pop     rbx
    ret

; print_later: rax = the file of [request], with its lock. A new process waits
; for the printer.
print_later:
    push    rbx
    mov     rbx, rax
    call    detach
    jc      .out
.open:
    mov     eax, SYS_OPEN
    lea     rdi, [request + REQUEST.device]
    mov     esi, DEVICE_FLAGS
    xor     edx, edx
    syscall
    mov     r12, rax
    test    rax, rax
    jns     .opened
    cmp     rax, -EBUSY                 ;another program has it
    jne     .failed
    mov     eax, SYS_TIME
    xor     edi, edi
    syscall
    lea     rdi, [rax + 5]
    call    sleep_until
    call    .exists
    jnz     .open
    jmp     .end
.out:
    pop     rbx
    ret
.opened:
    mov     rdi, r12
    mov     esi, LOCK_EX                ;wait for the others
    mov     eax, JB_FLOCK
    syscall
    cmp     rax, -EINTR
    je      .opened
    call    .exists
    jz      .end
    mov     r13, [request + REQUEST.copies]
    call    print_banner
.copy:
    mov     eax, JB_LSEEK
    mov     rdi, rbx
    mov     esi, REQUEST.size_of
    xor     edx, edx
    syscall
.block:
    xor     eax, eax                    ;SYS_READ
    mov     rdi, rbx
    mov     rsi, buffer
    mov     edx, BUFFER_SIZE
    syscall
    test    rax, rax
    js      .failed
    jz      .copied
    mov     rdi, r12
    mov     rsi, buffer
    mov     rdx, rax
    call    write_all
    jc      .failed
    call    .exists                     ;cancelled?
    jnz     .block
    jmp     .end
.copied:
    dec     r13
    jnz     .copy
    mov     rdi, r12
    mov     eax, SYS_CLOSE
    syscall
    call    remove_request
    mov     rsi, s_done
    mov     al, [request + REQUEST.mail]
    or      al, [request + REQUEST.notify]
    jz      .end
    call    notify
.end:
    xor     edi, edi
    mov     eax, SYS_EXIT
    syscall
.failed:
    call    remove_request
    mov     rsi, s_failed               ;this is always worth a message
    call    notify
    jmp     .end
.exists:                                ;ZF is set when it was removed
    mov     eax, SYS_FSTAT
    mov     rdi, rbx
    mov     rsi, entries
    syscall
    cmp     qword [entries + 16], 0     ;st_nlink
    ret

print_banner:
    cmp     byte [request + REQUEST.banner], 0
    je      .out
    mov     rdi, buffer
    mov     rsi, s_banner1
    call    copy
    lea     rsi, [request + REQUEST.title]
    call    copy
    mov     rsi, s_banner2
    call    copy
    push    rdi
    call    user_name
    pop     rdi
    mov     rsi, rax
    call    copy
    mov     rsi, s_banner3
    call    copy
    push    rdi
    mov     rdi, [request + REQUEST.time]
    call    local_time
    mov     rsi, date_format
    call    date_text
    pop     rdi
    mov     rsi, date_out
    call    copy
    mov     rsi, buffer
    mov     rdx, rdi
    sub     rdx, rsi
    mov     rdi, r12
    call    write_all
.out:
    ret

; notify: "Request lp0-1 is printed: TITLE", with rsi = the middle of it, to the
; terminal or by mail
notify:
    push    rsi
    mov     rdi, message
    mov     rsi, s_request
    call    copy
    mov     rsi, [spool_end]
    call    copy
    pop     rsi
    call    copy
    lea     rsi, [request + REQUEST.title]
    call    copy
    cmp     byte [request + REQUEST.terminal], 0
    je      .mail
    push    rdi
    mov     eax, SYS_OPEN
    lea     rdi, [request + REQUEST.terminal]
    mov     esi, DEVICE_FLAGS
    xor     edx, edx
    syscall
    pop     rcx
    test    rax, rax
    js      .mail
    mov     word [rcx], 0x0a0d
    lea     rdx, [rcx + 2]
    mov     rsi, message
    sub     rdx, rsi
    push    rcx
    mov     rdi, rax
    call    write_all
    pop     rcx
    mov     byte [rcx], 0
    jc      .mail
    cmp     byte [request + REQUEST.mail], 0
    je      .out
.mail:
    mov     qword [argv_echo], s_echo
    mov     qword [argv_echo + 8], s_format
    mov     qword [argv_echo + 16], message
    call    user_name
    mov     r8, rax
    mov     rdi, argv_echo
    mov     rsi, [opt_envp]
    xor     edx, edx
    mov     rcx, message
    mov     r9d, MAIL_OUTPUT
    call    run_mailed
.out:
    ret
