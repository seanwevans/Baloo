; src/xargs.asm -- xargs(1): build command lines from input and run them.
; Usage: xargs [-0prtx] [-a FILE] [-d CHAR] [-E EOFSTR] [-I REPLSTR | -L LINES |
;              -n ARGS] [-P PROCS] [-s SIZE] [--process-slot-var=VAR]
;              [COMMAND [ARG...]]
;
;   -0  arguments end in NUL, and quotes and backslashes are nothing special
;   -a  read them from FILE instead of standard input
;   -d  the same as -0 with another character: C, \n, \t, \0, \x41 and so on
;   -E  an argument that ends the input
;   -I  run COMMAND for every line, which takes the place of REPLSTR in it
;   -L  at most that many lines for a command; -n arguments
;   -p  ask before running each one
;   -P  run that many at a time, 0 for as many as possible
;   -r  do not run COMMAND when there is no input
;   -s  a command has that many bytes at most, 131072 by default. Every word
;       counts with its terminator, those of COMMAND included.
;   -t  print each command to standard error
;   -e, -i, -l  old forms of -E, -I and -L: -i is -I {}, and -l is -L 1
;   -x  stop when the arguments for -L or -n do not fit
;
; Arguments are separated by blanks and newlines; quotes and backslashes keep
; those. The exit status is 123 when a command failed, 124 when one exited with
; 255, 125 when one was killed, 126 when it cannot be run and 127 when there is
; none. The last four stop everything. The number of the slot that a process
; has among those of -P is in VAR.

    %include "include/sysdefs.inc"

    %define PROG "xargs"

    %include "include/util.inc"
    %include "include/longopts.inc"

    %define INCAP 65536
    %define MAX_PROCS 512
    %define DEFAULT_SIZE 131072
    %define MAX_SIZE 2000000            ;what the kernel takes, less some room
    %define O_CLOEXEC 0x80000
    %define SYS_PIPE2 293

section .bss
    inbuf       resb INCAP
    in_at       resq 1
    in_end      resq 1
    in_fd       resq 1
    arg_file    resq 1
    eof_string  resq 1
    replace     resq 1                  ;-I
    max_lines   resq 1
    max_args    resq 1
    max_size    resq 1
    max_procs   resq 1
    slot_var    resq 1
    slot_env    resq 1                  ;"VAR=" and room for the number
    slot_name   resq 1                  ;length of that without the number
    command     resq 1                  ;its words in argv
    command_n   resq 1
    base_size   resq 1                  ;what they need
    item        resq 1                  ;the argument that has been read
    word_len    resq 1
    store       resq 1                  ;the arguments for the next command
    store_len   resq 1
    line        resq 1                  ;pointers to all of its words
    line_n      resq 1
    lines       resq 1                  ;lines in it
    size        resq 1
    pids        resq MAX_PROCS
    running     resq 1
    wait_status resd 1
    delimiter   resd 1                  ;-1 without one
    tty         resq 1
    opt_p       resb 1
    opt_r       resb 1
    opt_t       resb 1
    opt_x       resb 1
    by_newline  resb 1                  ;the argument was the last on its line
    ran_any     resb 1
    status      resb 1
    answer      resb 1
    pipe_fds    resd 2                  ;the child tells whether it can run

section .rodata
    optstring   db "+0a:d:E:eiI:lL:n:pP:rs:tx", 1, ":", 0
    long_names  db "null", 0, "0", "arg-file", 0, "a", "delimiter", 0, "d"
    db "eof", 0, "E", "replace", 0, "I", "max-lines", 0, "L", "max-args", 0
    db "n", "interactive", 0, "p", "max-procs", 0, "P", "no-run-if-empty", 0
    db "r", "max-chars", 0, "s", "verbose", 0, "t", "exit", 0, "x"
    db "process-slot-var", 0, 1, 0
    s_echo      db "echo", 0
    s_tty       db "/dev/tty", 0
    s_null      db "/dev/null", 0
    s_braces    db "{}", 0
    s_one       db "1", 0
    s_blank     db " ", 0
    s_question  db "?...", 0
    s_prefix    db "xargs: ", 0
    s_255       db ": exited with status 255; aborting", 10, 0
    s_killed    db ": terminated by a signal; aborting", 10, 0

section .data
    align 8
    default_command dq s_echo, 0

section .text
global _start

_start:
    args_init
    mov     qword [max_size], DEFAULT_SIZE
    mov     qword [max_procs], 1
    mov     dword [delimiter], -1
    mov     rdi, optstring
    mov     rsi, long_names
    mov     edx, 1
    mov     ecx, 1
    call    long_args
.options:
    mov     rdi, optstring + 1
    call    getopt
    test    al, al
    jz      .parsed
    cmp     al, 1
    je      .slot
    mov     rcx, opt_p
    cmp     al, 'p'
    je      .set
    mov     rcx, opt_r
    cmp     al, 'r'
    je      .set
    mov     rcx, opt_t
    cmp     al, 't'
    je      .set
    mov     rcx, opt_x
    cmp     al, 'x'
    je      .set
    cmp     al, '0'
    je      .null
    cmp     al, 'a'
    je      .file
    cmp     al, 'd'
    je      .delimiter
    cmp     al, 'E'
    je      .eof
    cmp     al, 'e'
    je      .old_eof
    cmp     al, 'I'
    je      .replace
    cmp     al, 'i'
    je      .old_replace
    cmp     al, 'l'
    je      .old_lines
    cmp     al, 'L'
    je      .lines
    cmp     al, 'n'
    je      .args
    cmp     al, 'P'
    je      .procs
    cmp     al, 's'
    je      .size
.usage:
    usage   1, "xargs [-0prtx] [-a FILE] [-d CHAR] [-E EOFSTR] [-I REPLSTR | -L LINES | -n ARGS] [-P PROCS] [-s SIZE] [COMMAND [ARG...]]"
.set:
    mov     byte [rcx], 1
    jmp     .options
.slot:
    mov     rax, [opt_arg]
    mov     [slot_var], rax
    jmp     .options
.null:
    mov     dword [delimiter], 0
    jmp     .options
.file:
    mov     rax, [opt_arg]
    mov     [arg_file], rax
    jmp     .options
.delimiter:
    call    parse_delimiter
    jmp     .options
.old_eof:                               ;the argument of these is optional,
    xor     eax, eax                    ;and has to be in the same word
    call    .optional
.eof:
    mov     rax, [opt_arg]
    mov     [eof_string], rax
    jmp     .options
.old_replace:
    mov     rax, s_braces
    call    .optional
.replace:
    mov     rax, [opt_arg]
    cmp     byte [rax], 0
    je      .usage
    mov     [replace], rax
    xor     eax, eax
    mov     [max_lines], rax
    mov     [max_args], rax
    jmp     .options
.old_lines:
    mov     rax, s_one
    call    .optional
.lines:
    call    .number
    mov     [max_lines], rax
    xor     eax, eax
    mov     [replace], rax
    mov     [max_args], rax
    jmp     .options
.args:
    call    .number
    mov     [max_args], rax
    xor     eax, eax
    mov     [replace], rax
    mov     [max_lines], rax
    jmp     .options
.size:
    call    .number
    mov     ecx, MAX_SIZE
    cmp     rax, rcx
    cmova   rax, rcx
    mov     [max_size], rax
    jmp     .options
.optional:                              ;[opt_arg] = the rest of the word, or rax
    cmp     qword [opt_pos], 0
    cmovne  rax, [opt_pos]
    mov     [opt_arg], rax
    mov     qword [opt_pos], 0
    ret
.procs:
    mov     rdi, [opt_arg]
    call    parse_uint
    jc      .bad
    mov     ecx, MAX_PROCS
    test    rax, rax
    cmovz   rax, rcx
    cmp     rax, rcx
    cmova   rax, rcx
    mov     [max_procs], rax
    jmp     .options
.number:
    mov     rdi, [opt_arg]
    call    parse_uint
    jc      .bad
    test    rax, rax
    jz      .bad
    ret
.bad:
    die     1, "invalid number for an option"

.parsed:
    mov     rax, [opt_idx]
    mov     rcx, [opt_argc]
    mov     rdx, [opt_argv]
    lea     rdx, [rdx + rax*8]
    sub     rcx, rax
    jg      .command
    mov     rdx, default_command
    mov     ecx, 1
.command:
    mov     [command], rdx
    mov     [command_n], rcx
    xor     ebx, ebx                    ;its size
.measure:
    dec     rcx
    js      .measured
    mov     rsi, [rdx + rcx*8]
    push    rdx
    call    length
    lea     rbx, [rbx + rdx + 1]
    pop     rdx
    jmp     .measure
.measured:
    mov     [base_size], rbx
    cmp     rbx, [max_size]
    ja      too_long
    mov     rdi, [max_size]
    add     rdi, 16
    call    xalloc
    mov     [item], rax
    mov     rdi, [max_size]
    add     rdi, 16
    call    xalloc
    mov     [store], rax
    mov     rdi, [max_size]             ;every word has two bytes or more, but
    shl     rdi, 3                      ;for empty ones
    add     rdi, 64
    call    xalloc
    mov     [line], rax
    call    prepare_slot
    mov     rdi, [arg_file]
    test    rdi, rdi
    jz      .begin
    mov     eax, SYS_OPEN
    mov     esi, O_CLOEXEC
    xor     edx, edx
    syscall
    test    rax, rax
    js      .no_file
    mov     [in_fd], rax
.begin:
    call    reset
    cmp     qword [replace], 0
    jne     .each_line
.next:
    call    read_word
    jc      .end
    call    add_word
    mov     rax, [max_args]
    test    rax, rax
    jz      .by_lines
    mov     rcx, [line_n]
    sub     rcx, [command_n]
    cmp     rcx, rax
    jb      .next
    call    run
    jmp     .next
.by_lines:
    mov     rax, [max_lines]
    test    rax, rax
    jz      .next
    cmp     byte [by_newline], 0
    je      .next
    inc     qword [lines]
    cmp     [lines], rax
    jb      .next
    call    run
    jmp     .next
.end:
    mov     rax, [line_n]
    cmp     rax, [command_n]
    ja      .last
    cmp     byte [ran_any], 0
    jne     .finish
    cmp     byte [opt_r], 0
    jne     .finish
.last:
    call    run
.finish:
    call    wait_all
    movzx   edi, byte [status]
    jmp     finish_rdi

.each_line:
    call    read_word
    jc      .finish
    call    replace_all
    call    run
    jmp     .each_line
.no_file:
    mov     rdi, [arg_file]
    call    warn_errno
    finish  1

; length: rdx = length of the string rsi
length:
    xor     edx, edx
.byte:
    cmp     byte [rsi + rdx], 0
    je      .out
    inc     rdx
    jmp     .byte
.out:
    ret

; parse_delimiter: the character that -d describes
parse_delimiter:
    mov     rsi, [opt_arg]
    movzx   eax, byte [rsi]
    inc     rsi
    test    al, al
    jz      .bad
    cmp     al, '\'
    jne     .one
    cmp     byte [rsi], 0
    je      .one
    movzx   eax, byte [rsi]
    inc     rsi
    mov     rdi, .escapes
.escape:
    mov     cl, [rdi]
    test    cl, cl
    jz      .numeric
    cmp     cl, al
    lea     rdi, [rdi + 2]
    jne     .escape
    movzx   eax, byte [rdi - 1]
    jmp     .one
.numeric:
    mov     r8d, 16
    cmp     al, 'x'
    je      .number
    mov     r8d, 8
    dec     rsi
.number:
    xor     eax, eax
    xor     r9d, r9d
.digit:
    movzx   ecx, byte [rsi]
    test    ecx, ecx
    jz      .ended
    sub     ecx, '0'
    cmp     ecx, 9
    jbe     .value
    or      ecx, 0x20
    sub     ecx, 'a' - '0' - 10
    cmp     ecx, 10
    jb      .bad
.value:
    cmp     ecx, r8d
    jae     .bad
    imul    eax, r8d
    add     eax, ecx
    cmp     eax, 255
    ja      .bad
    inc     rsi
    inc     r9d
    jmp     .digit
.ended:
    test    r9d, r9d
    jz      .bad
.one:
    cmp     byte [rsi], 0
    jne     .bad
    mov     [delimiter], eax
    ret
.bad:
    die     1, "the delimiter has to be one character"
.escapes:
    db "a", 7, "b", 8, "f", 12, "n", 10, "r", 13, "t", 9, "v", 11, "\\", 0

; ---------------------------------------------------------------------------
; Input
; ---------------------------------------------------------------------------

; getc: eax = the next byte, -1 at the end. Changes rcx, rdx, rsi, rdi, r11.
getc:
    mov     rcx, [in_at]
    cmp     rcx, [in_end]
    jae     .fill
.take:
    movzx   eax, byte [inbuf + rcx]
    inc     qword [in_at]
    ret
.fill:
    xor     eax, eax
    mov     [in_at], rax
    mov     [in_end], rax
    mov     rdi, [in_fd]
    mov     rsi, inbuf
    mov     edx, INCAP
    syscall
    cmp     rax, -EINTR
    je      .fill
    test    rax, rax
    js      .fail
    jz      .end
    mov     [in_end], rax
    xor     ecx, ecx
    jmp     .take
.fail:
    mov     rdi, [arg_file]
    call    warn_errno
    mov     byte [status], 1
.end:
    mov     eax, -1
    ret

; read_word: the next argument, or the next line for -I, to [item]. CF set
; when there is none.
read_word:
    push    rbx
    push    r12
    push    r13
    mov     r12, [item]
    xor     r13d, r13d                  ;length
    xor     ebx, ebx                    ;1 when there is one, even if empty
    cmp     dword [delimiter], 0
    jge     .raw
.skip:
    call    getc
    test    eax, eax
    js      .none
    cmp     eax, 10
    je      .skip
    call    .blank
    je      .skip
.char:
    cmp     eax, 10
    je      .newline
    cmp     qword [replace], 0
    jne     .special
    call    .blank
    je      .space
.special:
    mov     ebx, 1
    cmp     eax, '\'
    je      .backslash
    cmp     eax, '"'
    je      .quote
    cmp     eax, "'"
    je      .quote
    call    .add
.more:
    call    getc
    test    eax, eax
    jns     .char
    mov     byte [by_newline], 1
    jmp     .word
.newline:
    mov     byte [by_newline], 1
    jmp     .word
.space:
    mov     byte [by_newline], 0
.word:
    mov     byte [r12 + r13], 0
    mov     [word_len], r13
    mov     rdi, [eof_string]
    test    rdi, rdi
    jz      .found
    cmp     dword [delimiter], 0
    jge     .found
    mov     rsi, r12
    call    streq
    je      .none
.found:
    clc
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret
.none:
    stc
    jmp     .out
.backslash:
    call    getc
    test    eax, eax
    js      .word
    call    .add
    jmp     .more
.quote:
    mov     ebx, eax
.quoted:
    call    getc
    cmp     eax, ebx
    je      .more
    test    eax, eax
    js      .unmatched
    cmp     eax, 10
    je      .unmatched
    call    .add
    jmp     .quoted
.unmatched:
    call    wait_all
    die     1, "unmatched quote; use -0 or -d if quotes are nothing special"

.raw:
    call    getc
    test    eax, eax
    js      .raw_end
    cmp     eax, [delimiter]
    je      .newline
    call    .add
    jmp     .raw
.raw_end:
    test    r13, r13
    jnz     .newline
    jmp     .none

.add:
    cmp     r13, [max_size]
    jae     too_long
    mov     [r12 + r13], al
    inc     r13
    ret
.blank:                                 ;ZF set for those but the newline
    cmp     eax, ' '
    je      .is_blank
    cmp     eax, 9
.is_blank:
    ret

; ---------------------------------------------------------------------------
; Command lines
; ---------------------------------------------------------------------------

; reset: begin a command line with the words of the command
reset:
    mov     rsi, [command]
    mov     rdi, [line]
    mov     rcx, [command_n]
    mov     [line_n], rcx
    rep     movsq
    xor     eax, eax
    mov     [store_len], rax
    mov     [lines], rax
    mov     rax, [base_size]
    mov     [size], rax
    ret

; add_word: add [item] to the command line, or run that first
add_word:
    mov     rax, [word_len]
    inc     rax
    add     rax, [size]
    cmp     rax, [max_size]
    jbe     .fits
    mov     rax, [line_n]
    cmp     rax, [command_n]
    jbe     too_long
    cmp     byte [opt_x], 0
    je      .run
    mov     rax, [max_args]
    or      rax, [max_lines]
    jnz     too_long
.run:
    call    run
    mov     rax, [word_len]
    inc     rax
    add     rax, [size]
    cmp     rax, [max_size]
    ja      too_long
.fits:
    mov     [size], rax
    mov     rsi, [item]
    mov     rcx, [word_len]
    inc     rcx
    mov     rdi, [store]
    add     rdi, [store_len]
    add     [store_len], rcx
    mov     rax, [line_n]
    mov     rdx, [line]
    mov     [rdx + rax*8], rdi
    inc     qword [line_n]
    rep     movsb
    ret

; replace_all: a command line with [item] in place of the string of -I
replace_all:
    push    rbx
    push    r12
    push    r13
    call    reset
    mov     rsi, [replace]
    call    length
    mov     r13, rdx
    xor     ebx, ebx
    mov     r9, [store]                 ;where the next byte goes
    mov     r10, r9
    add     r10, [max_size]
.word:
    cmp     rbx, [command_n]
    jae     .out
    mov     rax, [line]
    mov     r12, [rax + rbx*8]
    mov     [rax + rbx*8], r9
    inc     rbx
.byte:
    mov     rdi, [replace]
    mov     rsi, r12
    mov     rcx, r13
    cmp     al, al
    repe    cmpsb
    jne     .plain
    add     r12, r13
    mov     rsi, [item]
    mov     rcx, [word_len]
    lea     rax, [r9 + rcx]
    cmp     rax, r10
    jae     too_long
    mov     rdi, r9
    rep     movsb
    mov     r9, rdi
    jmp     .byte
.plain:
    mov     al, [r12]
    inc     r12
    cmp     r9, r10
    jae     too_long
    mov     [r9], al
    inc     r9
    test    al, al
    jnz     .byte
    jmp     .word
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret

too_long:
    call    wait_all
    die     1, "argument line too long"

; ---------------------------------------------------------------------------
; Processes
; ---------------------------------------------------------------------------

; run: start the command line, when there is a place for it, and begin a new one
run:
    push    rbx
    mov     rax, [line_n]
    mov     rcx, [line]
    mov     qword [rcx + rax*8], 0
    mov     byte [ran_any], 1
    mov     al, [opt_t]
    or      al, [opt_p]
    jz      .start
    call    show
    cmp     byte [opt_p], 0
    je      .start
    call    ask
    jne     .out
.start:
    mov     rax, [running]
    cmp     rax, [max_procs]
    jb      .slot
    call    wait_one
    jmp     .start
.slot:
    xor     ebx, ebx
.find:
    cmp     qword [pids + rbx*8], 0
    je      .fork
    inc     ebx
    jmp     .find
.fork:
    mov     eax, SYS_PIPE2
    mov     rdi, pipe_fds
    mov     esi, O_CLOEXEC
    syscall
    test    rax, rax
    js      .give_up
    mov     eax, SYS_FORK
    syscall
    test    rax, rax
    jz      .child
    push    rax
    mov     eax, SYS_CLOSE
    mov     edi, [pipe_fds + 4]
    syscall
    pop     rax
    test    rax, rax
    js      .failed
    mov     [pids + rbx*8], rax
    inc     qword [running]
.report:
    xor     eax, eax
    mov     edi, [pipe_fds]
    mov     rsi, answer
    mov     edx, 1
    syscall
    cmp     rax, -EINTR
    je      .report
    cmp     rax, 1
    jne     .started
    mov     dl, [answer]                ;126 or 127
    cmp     byte [status], 124
    jae     .stop
    mov     [status], dl
.stop:
    call    wait_all
    movzx   edi, byte [status]
    jmp     finish_rdi
.started:
    mov     eax, SYS_CLOSE
    mov     edi, [pipe_fds]
    syscall
.out:
    call    reset
    pop     rbx
    ret
.failed:
    push    rax
    mov     eax, SYS_CLOSE
    mov     edi, [pipe_fds]
    syscall
    pop     rax
    cmp     qword [running], 0          ;too many processes
    je      .give_up
    call    wait_one
    jmp     .slot
.give_up:
    xor     edi, edi
    call    warn_errno
    finish  1
.child:
    mov     rdi, [slot_env]
    test    rdi, rdi
    jz      .input
    add     rdi, [slot_name]
    mov     eax, ebx
    mov     ecx, 100
    xor     esi, esi
.digit:
    xor     edx, edx
    div     ecx
    or      esi, eax
    jnz     .put
    cmp     ecx, 1
    jne     .leading
.put:
    add     al, '0'
    stosb
.leading:
    push    rdx
    mov     eax, ecx
    xor     edx, edx
    mov     ecx, 10
    div     ecx
    mov     ecx, eax
    pop     rax
    test    ecx, ecx
    jnz     .digit
    mov     byte [rdi], 0
.input:
    cmp     qword [arg_file], 0         ;it does not get our input
    jne     .exec
    mov     eax, SYS_CLOSE
    xor     edi, edi
    syscall
    mov     eax, SYS_OPEN
    mov     rdi, s_null
    xor     esi, esi
    syscall
.exec:
    mov     rdi, [line]
    mov     rdi, [rdi]
    mov     rsi, [line]
    mov     rdx, [opt_envp]
    call    __path_execve
    push    rax
    mov     rdi, [line]
    mov     rdi, [rdi]
    call    warn_errno
    pop     rax
    mov     ecx, 126
    mov     edi, 127
    cmp     rax, -ENOENT
    cmovne  edi, ecx
    mov     [answer], dil
    push    rdi
    mov     eax, SYS_WRITE
    mov     edi, [pipe_fds + 4]
    mov     rsi, answer
    mov     edx, 1
    syscall
    pop     rdi
    mov     eax, SYS_EXIT
    syscall

; wait_one: until any process ends
wait_one:
    mov     eax, SYS_WAIT4
    mov     rdi, -1
    mov     rsi, wait_status
    xor     edx, edx
    xor     r10d, r10d
    syscall
    cmp     rax, -EINTR
    je      wait_one
    test    rax, rax
    js      .none
    xor     ecx, ecx
.find:
    cmp     [pids + rcx*8], rax
    je      .found
    inc     ecx
    cmp     ecx, MAX_PROCS
    jb      .find
    ret                                 ;a child that is not ours
.none:
    mov     qword [running], 0
    ret
.found:
    mov     qword [pids + rcx*8], 0
    dec     qword [running]
    mov     eax, [wait_status]
    mov     edx, 125
    mov     rsi, s_killed
    test    al, 0x7F
    jnz     .report
    movzx   eax, ah
    test    eax, eax
    jz      .out
    mov     edx, 124
    mov     rsi, s_255
    cmp     eax, 255
    je      .report
    cmp     byte [status], 0
    jne     .out
    mov     byte [status], 123
.out:
    ret
.report:
    push    rdx
    push    rsi
    mov     rsi, s_prefix
    call    err_str
    mov     rsi, [command]
    mov     rsi, [rsi]
    call    err_str
    pop     rsi
    call    err_str
    pop     rdx
    cmp     byte [status], 124          ;the first one counts
    jae     .out
    mov     [status], dl
    call    wait_all
    movzx   edi, byte [status]
    jmp     finish_rdi

wait_all:
    cmp     qword [running], 0
    je      .out
    call    wait_one
    jmp     wait_all
.out:
    ret

; show: the command line on standard error
show:
    push    rbx
    push    r12
    xor     ebx, ebx
.word:
    cmp     rbx, [line_n]
    jae     .end
    mov     rax, [line]
    mov     rsi, [rax + rbx*8]
    call    err_str
    mov     rsi, s_blank
    call    err_str
    inc     rbx
    jmp     .word
.end:
    mov     rsi, util_nl
    cmp     byte [opt_p], 0
    je      .out
    mov     rsi, s_question
.out:
    call    err_str
    pop     r12
    pop     rbx
    ret

; ask: ZF set when the line from the terminal begins with y or Y
ask:
    push    rbx
    cmp     qword [tty], 0
    jne     .opened
    mov     eax, SYS_OPEN
    mov     rdi, s_tty
    mov     esi, O_CLOEXEC
    xor     edx, edx
    syscall
    test    rax, rax
    js      .fail
    mov     [tty], rax
.opened:
    xor     ebx, ebx                    ;the first character
.char:
    xor     eax, eax
    mov     rdi, [tty]
    mov     rsi, answer
    mov     edx, 1
    syscall
    cmp     rax, -EINTR
    je      .char
    test    rax, rax
    jle     .end
    mov     al, [answer]
    cmp     al, 10
    je      .end
    test    ebx, ebx
    jnz     .char
    movzx   ebx, al
    jmp     .char
.end:
    or      ebx, 0x20
    cmp     ebx, 'y'
    pop     rbx
    ret
.fail:
    mov     rdi, s_tty
    call    warn_errno
    call    wait_all
    finish  1

; prepare_slot: put VAR= in the environment, for the children to fill in
prepare_slot:
    push    rbx
    push    r12
    mov     rbx, [slot_var]
    test    rbx, rbx
    jz      .out
    mov     rsi, rbx
    call    length
    mov     r12, rdx
    lea     rdi, [rdx + 16]
    call    xalloc
    mov     [slot_env], rax
    mov     rdi, rax
    mov     rsi, rbx
    mov     rcx, r12
    rep     movsb
    mov     byte [rdi], '='
    inc     r12
    mov     [slot_name], r12
    mov     rbx, [opt_envp]
    xor     ecx, ecx
.count:
    inc     rcx
    cmp     qword [rbx + rcx*8 - 8], 0
    jne     .count
    lea     rdi, [rcx*8 + 8]
    call    xalloc
    mov     rdx, rax
    mov     [opt_envp], rax
    mov     rax, [slot_env]
    mov     [rdx], rax
.copy:
    mov     r8, [rbx]
    add     rbx, 8
    test    r8, r8
    jz      .out
    mov     rsi, r8                     ;leave the old one out
    mov     rdi, [slot_env]
    mov     rcx, r12
    repe    cmpsb
    je      .copy
    add     rdx, 8
    mov     [rdx], r8
    jmp     .copy
.out:
    pop     r12
    pop     rbx
    ret
