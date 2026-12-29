; src/tail.asm -- tail(1): print the last part of input.
; Usage: tail [-f|-F] [-q|-v] [-s SEC] [-n [+]N] [-c [+]N] [-N] [FILE...]
;   (no FILE, or "-", reads standard input).
;
; +N streams immediately. Suffixes use backward reads or a sliding window.
; The last of -n/-c/-N wins; the default is the last ten lines. With more
; than one operand a "==> NAME <==" banner precedes each one, and -q/-v
; force the banners off/on.
;
; -f watches the operands with inotify, so appends to different files are
; reported in the order the writes actually happened. -F cannot use inotify
; because it must also notice truncation and the file being replaced, so it
; polls every -s seconds (50ms by default) comparing the size and inode.

    %include "include/sysdefs.inc"

    %define PROG "tail"

    %include "include/util.inc"
    %include "include/permute.inc"
    %include "include/size.inc"

    %define SYS_FSTAT 5
    %define SYS_NANOSLEEP 35
    %define SYS_INOTIFY_ADD_WATCH 254
    %define SYS_INOTIFY_INIT1 294

    %define ST_DEV 0
    %define ST_INO 8
    %define ST_SIZE 48

    %define IN_MODIFY 0x00000002
    %define IN_DELETE_SELF 0x00000400
    %define IN_MOVE_SELF 0x00000800

    %define BUFCAP 65536                ;chunk size when following
    %define MAXFILES (1 << 20)          ;the kernel does not pass this many
    %define EVBUFCAP 4096
    %define DEFAULT_NS 50000000

section .bss
    buf         resb BUFCAP
    evbuf       resb EVBUFCAP
    statbuf     resb 160
    fnames      resq MAXFILES
    fds         resq MAXFILES
    offs        resq MAXFILES
    inos        resq MAXFILES
    devs        resq MAXFILES
    wds         resq MAXFILES
    nfiles      resq 1
    kcount      resq 1
    lastidx     resq 1
    ifd         resq 1
    evlen       resq 1
    evpos       resq 1
    ts          resq 2
    mode        resb 1                  ;'l' lines, 'c' chars
    fromstart   resb 1
    follow      resb 1                  ;0 none, 1 -f, 2 -F
    hdrmode     resb 1                  ;0 auto, 1 always (-v), 2 never (-q)
    showhdr     resb 1
    anyout      resb 1
    status      resb 1

section .rodata
    optstring   db "Fc:fn:qs:v", 0
    hdr_open    db "==> ", 0
    hdr_close   db " <==", 10, 0
    stdin_name  db "standard input", 0

section .text
global _start

_start:
    mov     byte [mode], 'l'
    mov     byte [fromstart], 0
    mov     qword [kcount], 10
    mov     qword [lastidx], -1
    mov     qword [ts], 0
    mov     qword [ts + 8], DEFAULT_NS

    args_init

parse:
    call    obsolete                    ;"-5" means "-n 5"
    jc      parse
    mov     rdi, optstring
    call    getopt_any
    mov     rdi, [opt_arg]
    test    al, al
    jz      .files
    cmp     al, 'n'
    je      .count
    cmp     al, 'c'
    je      .count
    cmp     al, 's'
    je      .sleepopt
    cmp     al, 'f'
    je      .followopt
    cmp     al, 'F'
    je      .retryopt
    cmp     al, 'q'
    je      .quietopt
    cmp     al, 'v'
    jne     .usage
    mov     byte [hdrmode], 1
    jmp     parse
.quietopt:
    mov     byte [hdrmode], 2
    jmp     parse
.followopt:
    mov     byte [follow], 1
    jmp     parse
.retryopt:
    mov     byte [follow], 2
    jmp     parse
.sleepopt:
    call    parse_interval
    jc      .badnumber
    jmp     parse
.count:
    mov     byte [mode], 'l'
    cmp     al, 'n'
    je      .number
    mov     byte [mode], 'c'
.number:
    call    parse_count
    jnc     parse
.badnumber:
    die     1, "invalid number"
.usage:
    usage   1, "tail [-fFqv] [-n [+]LINES | -c [+]BYTES] [-s SECONDS] [FILE...]"

.files:
    call    next_arg
    test    rax, rax
    jz      run
    mov     rcx, [nfiles]
    cmp     rcx, MAXFILES
    jae     .many
    mov     [fnames + rcx * 8], rax
    inc     qword [nfiles]
    jmp     .files
.many:
    die     1, "too many files"

; parse_count: rdi = "[+-]NUMBER[SUFFIX]"; CF set when it is not that
parse_count:
    mov     byte [fromstart], 0
    cmp     byte [rdi], '-'
    je      .sign
    cmp     byte [rdi], '+'
    jne     .number
    mov     byte [fromstart], 1
.sign:
    inc     rdi
.number:
    call    parse_size
    mov     [kcount], rax
    ret

; obsolete: take "-NUMBER" at the current argument as a count of lines; CF set
; when it was there
obsolete:
    cmp     qword [opt_pos], 0
    jne     .no
    mov     rcx, [opt_idx]
    cmp     rcx, [opt_argc]
    jge     .no
    mov     rax, [opt_argv]
    mov     rdi, [rax + rcx*8]
    cmp     byte [rdi], '-'
    jne     .no
    movzx   eax, byte [rdi + 1]
    sub     eax, '0'
    cmp     eax, 9
    ja      .no
    mov     byte [mode], 'l'
    call    parse_count
    jc      parse.badnumber
    inc     qword [opt_idx]
    stc
    ret
.no:
    clc
    ret

run:
    cmp     qword [nfiles], 0
    jne     .banners
    mov     qword [fnames], 0           ;no operands: a single stdin "file"
    mov     qword [nfiles], 1
.banners:
    cmp     byte [hdrmode], 1
    je      .hdron
    cmp     byte [hdrmode], 2
    je      .hdroff
    cmp     qword [nfiles], 1
    jbe     .hdroff
.hdron:
    mov     byte [showhdr], 1
    jmp     .first
.hdroff:
    mov     byte [showhdr], 0
.first:
    xor     rbx, rbx
.iloop:
    cmp     rbx, [nfiles]
    jge     .idone
    mov     qword [fds + rbx * 8], -1
    mov     qword [offs + rbx * 8], 0
    mov     qword [wds + rbx * 8], -1
    mov     rdi, [fnames + rbx * 8]
    test    rdi, rdi
    jz      .usestdin
    cmp     byte [rdi], '-'
    jne     .doopen
    cmp     byte [rdi + 1], 0
    je      .usestdin
.doopen:
    mov     rax, SYS_OPEN
    mov     rsi, O_RDONLY
    xor     rdx, rdx
    syscall
    test    rax, rax
    js      .openfail
    mov     [fds + rbx * 8], rax
    jmp     .opened
.usestdin:
    mov     qword [fds + rbx * 8], STDIN_FILENO
.opened:
    call    dump_initial
    cmp     byte [follow], 0
    jne     .inext
    mov     rdi, [fds + rbx * 8]
    call    close_in
    jmp     .inext
.openfail:
    mov     byte [status], 1
    call    warn_open
.inext:
    inc     rbx
    jmp     .iloop
.idone:
    cmp     byte [follow], 0
    jne     follow_start
    jmp     done

; ---------------------------------------------------------------------------
; rbx indexes the operand, r12 holds its descriptor and r13 the next offset.
dump_initial:
    call    print_header
    mov     r12, [fds + rbx * 8]
    xor     r13d, r13d
    mov     eax, SYS_LSEEK
    mov     rdi, r12
    xor     esi, esi
    mov     edx, 1                      ;SEEK_CUR
    syscall
    test    rax, rax
    js      .choose
    mov     r13, rax
.choose:
    mov     r14, [kcount]
    cmp     byte [fromstart], 0
    je      .suffix
    test    r14, r14
    jz      .stream
    dec     r14                         ;+N skips N-1 units
    jmp     .stream
.suffix:
    mov     eax, SYS_FSTAT
    mov     rdi, r12
    mov     rsi, statbuf
    syscall
    test    rax, rax
    js      .window
    mov     eax, [statbuf + 24]
    and     eax, 0xf000
    cmp     eax, 0x8000
    jne     .window
    mov     r10, [statbuf + ST_SIZE]
    cmp     r10, r13
    jbe     .window                     ;includes procfs files reporting zero
    test    r14, r14
    jz      .seek
    cmp     byte [mode], 'c'
    jne     .back
    sub     r10, r14
    jc      .all
    cmp     r10, r13
    ja      .seek
.all:
    xor     r14d, r14d
    jmp     .stream
.back:
    mov     rdx, r10
    sub     rdx, r13
    jz      .all
    cmp     rdx, BUFCAP
    jbe     .block
    mov     edx, BUFCAP
.block:
    sub     r10, rdx
    mov     eax, 17                     ;pread64 leaves the original offset intact
    mov     rdi, r12
    mov     rsi, buf
    syscall
    cmp     rax, rdx
    jne     .window
.scan:
    dec     rax
    cmp     byte [buf + rax], 10
    jne     .next
    lea     rsi, [r10 + rax + 1]
    cmp     rsi, [statbuf + ST_SIZE]
    je      .next
    dec     r14
    jz      .found
.next:
    test    rax, rax
    jnz     .scan
    jmp     .back
.found:
    mov     r10, rsi
.seek:
    mov     eax, SYS_LSEEK
    mov     rdi, r12
    mov     rsi, r10
    xor     edx, edx
    syscall
    test    rax, rax
    js      .window
    mov     r13, rax
    xor     r14d, r14d
.stream:
    mov     eax, SYS_READ
    mov     rdi, r12
    mov     rsi, buf
    mov     edx, BUFCAP
    syscall
    test    rax, rax
    jz      .done
    js      .error
    add     r13, rax
    lea     rdx, [rsi + rax]
.skip:
    test    r14, r14
    jz      .emit
    cmp     rsi, rdx
    je      .stream
    mov     al, [rsi]
    inc     rsi
    cmp     byte [mode], 'c'
    je      .unit
    cmp     al, 10
    jne     .skip
.unit:
    dec     r14
    jmp     .skip
.emit:
    sub     rdx, rsi
    call    out
    jmp     .stream

; Nonseekable suffix. Keep [r14,r15) in a reusable mapping. Only compact
; when at least half is dead so long lines do not cause quadratic copying.
.window:
    xor     r14d, r14d
    xor     r15d, r15d
    xor     ebp, ebp                    ;retained LF count
    cmp     qword [slurp_cap], 0
    jne     .read
    mov     edi, BUFCAP
    call    xalloc
    mov     [slurp_ptr], rax
    mov     qword [slurp_cap], BUFCAP
.read:
    mov     rdx, [slurp_cap]
    sub     rdx, r15
    jnz     .space
    lea     rax, [r14 * 2]
    cmp     rax, r15
    jb      .grow
    mov     rdi, [slurp_ptr]
    lea     rsi, [rdi + r14]
    sub     r15, r14
    mov     rcx, r15
    rep     movsb
    xor     r14d, r14d
    jmp     .read
.grow:
    mov     eax, SYS_MREMAP
    mov     rdi, [slurp_ptr]
    mov     rsi, r15
    lea     rdx, [r15 * 2]
    mov     r10d, SLURP_MAYMOVE
    syscall
    cmp     rax, -4095
    jae     slurp_oom
    mov     [slurp_ptr], rax
    mov     [slurp_cap], rdx
    jmp     .read
.space:
    mov     rsi, [slurp_ptr]
    add     rsi, r15
    mov     rdi, r12
    mov     eax, SYS_READ
    syscall
    test    rax, rax
    js      .window_error
    jz      .flush
    add     r13, rax
    add     r15, rax
    cmp     qword [kcount], 0
    je      .discard
    cmp     byte [mode], 'c'
    jne     .lines
    mov     r14, r15
    sub     r14, [kcount]
    jnc     .read
    xor     r14d, r14d
    jmp     .read
.discard:
    xor     r15d, r15d
    jmp     .read
.lines:
    lea     rdx, [rsi + rax]
    mov     rdi, [slurp_ptr]
.line:
    cmp     rbp, [kcount]               ;another byte begins a new line
    jb      .keep
.drop:
    inc     r14
    cmp     byte [rdi + r14 - 1], 10
    jne     .drop
    dec     rbp
.keep:
    cmp     byte [rsi], 10
    jne     .advance
    inc     rbp
.advance:
    inc     rsi
    cmp     rsi, rdx
    jb      .line
    jmp     .read
.window_error:
    mov     byte [status], 1
    call    warn_open
.flush:
    mov     rsi, [slurp_ptr]
    add     rsi, r14
    mov     rdx, r15
    sub     rdx, r14
    call    out
    jmp     .done
.error:
    mov     byte [status], 1
    call    warn_open
.done:
    mov     [offs + rbx * 8], r13
    jmp     record_ident

; follow_start: -f uses inotify for ordered events, -F falls back to polling.
; ---------------------------------------------------------------------------
follow_start:
    cmp     byte [follow], 1
    jne     poll_follow
    mov     rax, SYS_INOTIFY_INIT1
    xor     rdi, rdi
    syscall
    test    rax, rax
    js      poll_follow
    mov     [ifd], rax
    xor     rbx, rbx
    xor     r15, r15                    ;watches registered
.watch:
    cmp     rbx, [nfiles]
    jge     .watched
    mov     rax, [fnames + rbx * 8]
    test    rax, rax
    jz      .wnext                      ;stdin cannot be watched by name
    mov     rax, SYS_INOTIFY_ADD_WATCH
    mov     rdi, [ifd]
    mov     rsi, [fnames + rbx * 8]
    mov     rdx, IN_MODIFY | IN_MOVE_SELF | IN_DELETE_SELF
    syscall
    test    rax, rax
    js      .wnext
    mov     [wds + rbx * 8], rax
    inc     r15
.wnext:
    inc     rbx
    jmp     .watch
.watched:
    test    r15, r15
    jz      poll_follow                 ;nothing watchable: poll instead
.wait:
    mov     rax, SYS_READ
    mov     rdi, [ifd]
    mov     rsi, evbuf
    mov     rdx, EVBUFCAP
    syscall
    test    rax, rax
    js      done
    jz      .wait
    mov     [evlen], rax
    mov     qword [evpos], 0
.event:
    mov     rax, [evpos]
    add     rax, 16
    cmp     rax, [evlen]
    ja      .wait                       ;a partial header cannot happen
    mov     rcx, rax
    sub     rcx, 16
    mov     r8d, [evbuf + rcx]          ;wd
    mov     edx, [evbuf + rcx + 12]     ;name length
    add     rax, rdx
    mov     [evpos], rax
    xor     rbx, rbx
.find:
    cmp     rbx, [nfiles]
    jge     .event
    mov     eax, [wds + rbx * 8]
    cmp     eax, r8d
    je      .hit
    inc     rbx
    jmp     .find
.hit:
    call    check_growth
    jmp     .event

poll_follow:
    mov     rax, SYS_NANOSLEEP
    mov     rdi, ts
    xor     rsi, rsi
    syscall
    xor     rbx, rbx
.scan:
    cmp     rbx, [nfiles]
    jge     poll_follow
    cmp     byte [follow], 2
    jne     .grew
    call    retry_open
.grew:
    call    check_growth
    inc     rbx
    jmp     .scan

; ---------------------------------------------------------------------------
; check_growth: print whatever fds[rbx] has gained since offs[rbx]. A file
; that shrank was truncated, so start reading it again from the beginning.
; ---------------------------------------------------------------------------
check_growth:
    push    rbx
    mov     rdi, [fds + rbx * 8]
    cmp     rdi, 0
    jl      .out
    mov     rax, SYS_FSTAT
    mov     rsi, statbuf
    syscall
    test    rax, rax
    js      .out
    mov     rax, [statbuf + ST_SIZE]
    cmp     rax, [offs + rbx * 8]
    jae     .cmp
    mov     qword [offs + rbx * 8], 0
.cmp:
    mov     rax, [statbuf + ST_SIZE]
    cmp     rax, [offs + rbx * 8]
    jbe     .out
    mov     rax, SYS_LSEEK
    mov     rdi, [fds + rbx * 8]
    mov     rsi, [offs + rbx * 8]
    mov     rdx, SEEK_SET
    syscall
    mov     rax, [lastidx]
    cmp     rax, rbx
    je      .copy
    call    print_header
.copy:
    mov     rax, SYS_READ
    mov     rdi, [fds + rbx * 8]
    mov     rsi, buf
    mov     rdx, BUFCAP
    syscall
    test    rax, rax
    jle     .out
    add     [offs + rbx * 8], rax
    mov     rdx, rax
    mov     rsi, buf
    call    out
    jmp     .copy
.out:
    pop     rbx
    ret

; ---------------------------------------------------------------------------
; retry_open (-F): open the name if it is not open yet, or reopen it when the
; name now refers to a different inode than the descriptor we hold.
; ---------------------------------------------------------------------------
retry_open:
    push    rbx
    mov     rdi, [fnames + rbx * 8]
    test    rdi, rdi
    jz      .out
    mov     rax, SYS_STAT
    mov     rsi, statbuf
    syscall
    test    rax, rax
    js      .out
    cmp     qword [fds + rbx * 8], 0
    jl      .reopen
    mov     rax, [statbuf + ST_INO]
    cmp     rax, [inos + rbx * 8]
    jne     .reopen
    mov     rax, [statbuf + ST_DEV]
    cmp     rax, [devs + rbx * 8]
    je      .out
.reopen:
    mov     rdi, [fds + rbx * 8]
    cmp     rdi, 2
    jle     .fresh
    mov     rax, SYS_CLOSE
    syscall
.fresh:
    mov     rax, SYS_OPEN
    mov     rdi, [fnames + rbx * 8]
    mov     rsi, O_RDONLY
    xor     rdx, rdx
    syscall
    test    rax, rax
    js      .out
    mov     [fds + rbx * 8], rax
    mov     qword [offs + rbx * 8], 0
    call    record_ident
.out:
    pop     rbx
    ret

; record_ident: remember the device and inode behind fds[rbx].
record_ident:
    push    rbx
    mov     rdi, [fds + rbx * 8]
    cmp     rdi, 0
    jl      .out
    mov     rax, SYS_FSTAT
    mov     rsi, statbuf
    syscall
    test    rax, rax
    js      .out
    mov     rax, [statbuf + ST_INO]
    mov     [inos + rbx * 8], rax
    mov     rax, [statbuf + ST_DEV]
    mov     [devs + rbx * 8], rax
.out:
    pop     rbx
    ret

; ---------------------------------------------------------------------------
; print_header: emit "==> NAME <==" for fds[rbx] when banners are on, blank
; separated from whatever came before, and record the file as the current one.
; ---------------------------------------------------------------------------
print_header:
    push    rbx
    mov     [lastidx], rbx
    cmp     byte [showhdr], 0
    je      .out
    cmp     byte [anyout], 0
    je      .banner
    mov     al, WHITESPACE_NL
    call    out_byte
.banner:
    mov     byte [anyout], 1
    mov     rsi, hdr_open
    call    out_str
    call    file_name
    mov     rsi, rdi
    call    out_str
    mov     rsi, hdr_close
    call    out_str
    call    out_flush
.out:
    pop     rbx
    ret

; file_name: rdi = what to call operand rbx
file_name:
    mov     rdi, [fnames + rbx * 8]
    test    rdi, rdi
    jnz     .out
    mov     rdi, stdin_name
.out:
    ret

; warn_open: report why (rax) an operand could not be opened or read.
warn_open:
    call    file_name
    jmp     warn_errno

; out: write rdx bytes at rsi to stdout.
out:
    test    rdx, rdx
    jle     .out
    mov     byte [anyout], 1
    mov     rdi, STDOUT_FILENO
    call    write_all
    jc      out_failed
.out:
    ret

; parse_interval: rdi -> "SEC[.FRACTION]", stored in ts as a timespec. CF set
; when it is something else.
parse_interval:
    xor     rax, rax
.whole:
    movzx   rcx, byte [rdi]
    sub     cl, '0'
    cmp     cl, 9
    ja      .fraction
    imul    rax, rax, 10
    add     rax, rcx
    inc     rdi
    jmp     .whole
.fraction:
    mov     [ts], rax
    xor     rax, rax                    ;fraction digits, scaled below
    xor     r8, r8                      ;digits taken
    cmp     byte [rdi], '.'
    jne     .scale
    inc     rdi
.digit:
    movzx   rcx, byte [rdi]
    sub     cl, '0'
    cmp     cl, 9
    ja      .scale
    cmp     r8, 9
    jae     .skip
    imul    rax, rax, 10
    add     rax, rcx
    inc     r8
.skip:
    inc     rdi
    jmp     .digit
.scale:
    cmp     r8, 9
    jae     .store
    imul    rax, rax, 10
    inc     r8
    jmp     .scale
.store:
    cmp     byte [rdi], 0
    jne     .bad
    mov     [ts + 8], rax
    mov     rcx, [ts]
    or      rcx, rax
    jnz     .out
    mov     qword [ts + 8], DEFAULT_NS  ;a zero interval would just spin
.out:
    clc
    ret
.bad:
    stc
    ret

done:
    movzx   edi, byte [status]
    mov     rax, SYS_EXIT
    syscall
