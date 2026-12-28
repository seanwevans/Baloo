; src/tput.asm -- tput(1): show what a terminal can do, and make it do that.
; Usage: tput [-T TYPE] [-x] CAPABILITY [PARAMETER...]...
;        tput [-T TYPE] [-x] -S        read such lines from standard input
;        tput -V
;
; The type is $TERM without -T. Its entry comes from the compiled terminfo
; database: $TERMINFO, ~/.terminfo, $TERMINFO_DIRS, and then /etc/terminfo,
; /lib/terminfo and /usr/share/terminfo.
;
; A CAPABILITY is a name from terminfo(5), or one of the extensions in the entry:
;   a flag gives exit status 0 or 1, a number is printed (-1 when there is none),
;   and a string is sent, with its parameters filled in. When there is no such
;   string, the status is 1.
; Or it is one of these:
;   clear       also clears the lines above the screen, unless -x is given
;   init        sets the terminal up
;   reset       the same after something went wrong; makes its modes sane too
;   longname    the description of the terminal
;   cols lines  from COLUMNS and LINES (not with -T), or the real size of the
;               terminal, or the entry
;
; Exit status: 2 for wrong usage, 3 for an unknown terminal, 4 for an unknown
; capability, and with -S 4 plus the number of lines that failed.

    %include "include/sysdefs.inc"

    %define PROG "tput"

    %include "include/util.inc"
    %include "include/slurp.inc"
    %include "include/termcaps.inc"

    %define TCGETS 0x5401
    %define TCSETSW 0x5403
    %define TIOCGWINSZ 0x5413
    %define SYS_NANOSLEEP 35

    %define TI_MAGIC16 0x011A
    %define TI_MAGIC32 0x021E
    %define TI_MAX 65536
    %define PATH_CAP 8192
    %define TEXT_CAP 16384
    %define STACK_MAX 64
    %define WORDS_MAX 64

section .bss
    entry       resb TI_MAX + 8         ;the compiled entry
    pathbuf     resb PATH_CAP
    termios     resb 64
    winsz       resw 4
    timespec    resq 2
    term        resq 1                  ;the type
    words       resq WORDS_MAX + 1      ;of a line, with -S

; what the entry has. The second of each is for the extensions.
    bools       resq 2
    bool_count  resq 2
    numbers     resq 2
    number_count resq 2
    number_size resq 1                  ;2 or 4
    strings     resq 2                  ;offsets in the table
    string_count resq 2
    table       resq 2
    table_end   resq 2
    ext_names   resq 1                  ;offsets of the names of the extensions
    ext_text    resq 1                  ;and what they are relative to

; for a string with parameters
    param_num   resq 10                 ;from 1
    param_str   resq 10
    param_text  resb 10                 ;1 when it is used as text
    param_count resq 1
    stack       resq STACK_MAX
    stack_str   resq STACK_MAX
    variables   resq 128                ;a-z and A-Z
    text        resb TEXT_CAP + 80
    digits      resb 72
    opt_T       resb 1
    opt_x       resb 1
    opt_S       resb 1
    out_tty     resb 1                  ;standard output is a terminal

section .rodata
    optstring   db "ST:Vx", 0
    s_TERM      db "TERM=", 0
    s_COLUMNS   db "COLUMNS=", 0
    s_LINES     db "LINES=", 0
    s_TERMINFO  db "TERMINFO=", 0
    s_DIRS      db "TERMINFO_DIRS=", 0
    s_HOME      db "HOME=", 0
    s_home_dir  db "/.terminfo", 0
    dir_etc     db "/etc/terminfo", 0
    dir_lib     db "/lib/terminfo", 0
    dir_usr     db "/usr/share/terminfo", 0
    s_clear     db "clear", 0
    s_init      db "init", 0
    s_reset     db "reset", 0
    s_longname  db "longname", 0
    s_cols      db "cols", 0
    s_lines     db "lines", 0
    s_E3        db "E3", 0
    s_iprog     db "iprog", 0
    s_rs1       db "rs1", 0, "is1", 0
    s_rs2       db "rs2", 0, "is2", 0
    s_rs3       db "rs3", 0, "is3", 0
    s_rf        db "rf", 0, "if", 0
    s_mgc       db "mgc", 0
    s_smglr     db "smglr", 0
    s_it        db "it", 0
    s_hts       db "hts", 0
    s_tbc       db "tbc", 0
    s_cr        db "cr", 0
    s_sh        db "/bin/sh", 0
    s_dash_c    db "-c", 0
    m_terminal  db 'tput: unknown terminal "', 0
    m_quote_nl  db '"', 10, 0
    m_unknown   db "tput: unknown terminfo capability '", 0

section .text
global _start

; r12 = the words left
_start:
    args_init
.option:
    mov     rdi, optstring
    call    getopt
    test    al, al
    jz      .parsed
    cmp     al, 'S'
    je      .S
    cmp     al, 'T'
    je      .T
    cmp     al, 'x'
    je      .x
    cmp     al, 'V'
    je      .version
.usage:
    usage   2, "tput [-T TYPE] [-x] CAPABILITY [PARAMETER...]... | -S | -V"
.S:
    mov     byte [opt_S], 1
    jmp     .option
.x:
    mov     byte [opt_x], 1
    jmp     .option
.T:
    mov     byte [opt_T], 1
    mov     rax, [opt_arg]
    mov     [term], rax
    jmp     .option
.version:
    mov     rsi, .version_text
    call    out_str
    finish  0
.version_text:
    db "tput (baloo)", 10, 0
.parsed:
    mov     r12, [opt_idx]
    mov     rax, [opt_argv]
    lea     r12, [rax + r12*8]
    cmp     byte [opt_S], 0
    jne     .open
    cmp     qword [r12], 0
    je      .usage
.open:
    cmp     byte [opt_T], 0
    jne     .typed
    mov     rdi, s_TERM
    call    variable
    test    rax, rax
    jz      .no_term
    cmp     byte [rax], 0
    je      .no_term
    mov     [term], rax
.typed:
    call    open_entry
    call    parse_entry
    mov     edi, STDOUT_FILENO
    call    get_modes
    sets    [out_tty]
    xor     byte [out_tty], 1
    cmp     byte [opt_S], 0
    jne     .lines
.next:
    cmp     qword [r12], 0
    je      .done
    call    command
    test    eax, eax
    jz      .next
    mov     edi, eax
    jmp     finish_rdi
.done:
    finish  0
.no_term:
    die     2, "No value for $TERM and no -T specified"

; -S: rbx = the text, r13 = its end, r14 = failures
.lines:
    xor     edi, edi
    call    slurp
    mov     rbx, rax
    lea     r13, [rax + rdx]
    mov     byte [r13], 10              ;slurp leaves room for this
    xor     r14d, r14d
.line:
    cmp     rbx, r13
    jae     .lines_done
    mov     r12, words
    xor     ecx, ecx
.blank:
    mov     al, [rbx]
    cmp     al, 10
    je      .line_end
    cmp     al, ' '
    je      .skip
    cmp     al, 9
    je      .skip
    cmp     al, 13
    je      .skip
    cmp     ecx, WORDS_MAX
    jae     .in_word
    mov     [r12 + rcx*8], rbx
    inc     ecx
.in_word:
    inc     rbx
    mov     al, [rbx]
    cmp     al, 10
    je      .line_end
    cmp     al, ' '
    je      .word_end
    cmp     al, 9
    je      .word_end
    cmp     al, 13
    jne     .in_word
.word_end:
    mov     byte [rbx], 0
.skip:
    inc     rbx
    jmp     .blank
.line_end:
    mov     byte [rbx], 0
    inc     rbx
    mov     qword [r12 + rcx*8], 0
    test    ecx, ecx
    jz      .line
.words:
    call    command
    test    eax, eax
    jnz     .failed
    cmp     qword [r12], 0
    jne     .words
    jmp     .line
.failed:
    inc     r14d
    jmp     .line
.lines_done:
    test    r14d, r14d
    jz      .done
    lea     edi, [r14 + 4]
    mov     eax, 255
    cmp     edi, eax
    cmova   edi, eax
    jmp     finish_rdi

; variable: rax = the value of rdi (with its "=") in the environment, or 0
variable:
    mov     rsi, [opt_envp]
    jmp     __find_env

; ---------------------------------------------------------------------------
; Commands
; ---------------------------------------------------------------------------

; command: do the capability at [r12] with its parameters, and move r12 on.
; eax = the exit status
command:
    push    rbx
    mov     rbx, [r12]
    add     r12, 8

    mov     rdi, rbx
    mov     rsi, s_longname
    call    streq
    je      .longname
    mov     rsi, s_init
    call    streq
    je      .init
    mov     rsi, s_reset
    call    streq
    je      .reset
    mov     rsi, s_cols
    call    streq
    je      .cols
    mov     rsi, s_lines
    call    streq
    je      .lines
    mov     rdi, rbx
    call    find_cap
    cmp     al, 'b'
    je      .flag
    cmp     al, 'n'
    je      .number
    cmp     al, 's'
    je      .string
    call    out_flush
    mov     rsi, m_unknown
    call    err_str
    mov     rsi, rbx
    call    err_str
    mov     rsi, util_quote_nl
    call    err_str
    finish  4
.flag:
    xor     eax, eax
    test    rdx, rdx
    setz    al
    jmp     .out
.number:
    mov     rax, rdx
    test    rax, rax
    jns     .print
    mov     al, '-'
    call    out_byte
    mov     eax, 1
.print:
    call    out_uint
    mov     al, 10
    call    out_byte
    jmp     .ok
.string:
    mov     eax, 1
    test    rdx, rdx
    jz      .out
    mov     rsi, rdx
    push    rsi
    call    take_parameters
    pop     rsi
    test    eax, eax
    jz      .send
    call    expand
.send:
    call    send
    cmp     byte [opt_x], 0
    jne     .ok
    mov     rdi, rbx
    mov     rsi, s_clear
    call    streq
    jne     .ok
    mov     rdi, s_E3
    call    send_cap
    jmp     .ok
.init:
    xor     edi, edi
    call    set_up
    jmp     .ok
.reset:
    mov     edi, 1
    call    set_up
    jmp     .ok
.longname:
    call    longname
.ok:
    xor     eax, eax
.out:
    pop     rbx
    ret
.cols:
    mov     rdi, s_COLUMNS
    mov     esi, 1
    call    dimension
    jmp     .print
.lines:
    mov     rdi, s_LINES
    xor     esi, esi
    call    dimension
    jmp     .print

; longname: print what comes after the last "|" in the names of the entry
longname:
    mov     rsi, entry + 12
    mov     rdx, rsi
.next:
    lodsb
    cmp     al, '|'
    cmove   rdx, rsi
    test    al, al
    jnz     .next
    mov     rsi, rdx
    jmp     out_str

; dimension: rax = the size of the terminal. rdi = the variable that can say so,
; rsi = 0 for the lines and 1 for the columns
dimension:
    push    rbx
    mov     rbx, rsi
    cmp     byte [opt_T], 0             ;not for some other terminal
    jne     .real
    call    variable
    test    rax, rax
    jz      .real
    mov     rdi, rax
    call    parse_uint
    jc      .real
    test    rax, rax
    jnz     .out
.real:
    mov     edi, STDERR_FILENO          ;output is often a pipe
    call    .ask
    jnz     .out
    mov     edi, STDOUT_FILENO
    call    .ask
    jnz     .out
    xor     edi, edi
    call    .ask
    jnz     .out
    mov     rdi, s_lines
    mov     rax, s_cols
    test    ebx, ebx
    cmovnz  rdi, rax
    call    find_cap
    mov     rax, rdx
    test    rax, rax
    jg      .out
    cmp     byte [opt_T], 0             ;-1 for some other terminal
    jne     .out
    mov     eax, 24
    mov     ecx, 80
    test    ebx, ebx
    cmovnz  eax, ecx
.out:
    pop     rbx
    ret
.ask:                                   ;eax = what edi says. ZF set for nothing
    mov     eax, SYS_IOCTL
    mov     esi, TIOCGWINSZ
    mov     rdx, winsz
    syscall
    test    rax, rax
    js      .none
    movzx   eax, word [winsz + rbx*2]
    test    eax, eax
    ret
.none:
    xor     eax, eax
    ret

; get_modes: [termios] of edi. SF set when it is not a terminal.
get_modes:
    mov     eax, SYS_IOCTL
    mov     esi, TCGETS
    mov     rdx, termios
    syscall
    test    rax, rax
    ret

; set_up: init, or reset when edi is 1
set_up:
    push    rbx
    push    r13
    push    r14
    mov     ebx, edi

    mov     r13d, STDERR_FILENO
    mov     edi, r13d
    call    get_modes
    jns     .modes
    mov     r13d, STDOUT_FILENO
    mov     edi, r13d
    call    get_modes
    jns     .modes
    xor     r13d, r13d
    xor     edi, edi
    call    get_modes
    js      .program
.modes:
    test    ebx, ebx
    jz      .conversions
    call    sane_modes
.conversions:                           ;no expansion of tabs
    and     dword [termios + 4], ~0x1800
    or      dword [termios + 4], 4      ;onlcr
    or      dword [termios], 0x100      ;icrnl
    or      dword [termios + 12], 0x38  ;echo echoe echok
    mov     rsi, .characters
    call    set_characters
    call    out_flush
    mov     eax, SYS_IOCTL
    mov     edi, r13d
    mov     esi, TCSETSW
    mov     rdx, termios
    syscall
    jmp     .program
.characters:
    db 0, 3, 2, 127, 3, 21, -1          ;intr erase kill
.program:
    mov     rdi, s_iprog
    call    find_cap
    mov     rdi, rdx
    test    rdx, rdx
    jz      .strings
    call    run_program
.strings:
    mov     rdi, s_rs1
    call    .send_either
    mov     rdi, s_rs2
    call    .send_either
    mov     rdi, s_mgc
    call    find_cap
    test    rdx, rdx
    jz      .margins
    mov     rsi, rdx
    call    send
    jmp     .tabs
.margins:
    mov     rdi, s_smglr
    call    find_cap
    test    rdx, rdx
    jz      .tabs
    push    rdx
    call    .columns
    dec     rax
    mov     [param_num + 16], rax
    mov     qword [param_num + 8], 0
    pop     rsi
    call    expand
    call    send
.tabs:
    call    reset_tabs
    mov     rdi, s_rf
    call    .find_either
    test    rdx, rdx
    jz      .last
    mov     rdi, rdx
    call    send_file
.last:
    mov     rdi, s_rs3
    call    .send_either
    call    out_flush
    pop     r14
    pop     r13
    pop     rbx
    ret

.send_either:
    call    .find_either
    mov     rsi, rdx
    test    rsi, rsi
    jnz     send
    ret
.find_either:                           ;rdi = name for reset; that for init follows
    push    rdi
    test    ebx, ebx
    jz      .for_init
    call    find_cap
    test    rdx, rdx
    jz      .for_init
    pop     rdi
    ret
.for_init:
    pop     rdi
.skip:
    inc     rdi
    cmp     byte [rdi - 1], 0
    jne     .skip
    jmp     find_cap
.columns:
    mov     rdi, s_COLUMNS
    mov     esi, 1
    jmp     dimension

; reset_tabs: set them every 8 columns, if the terminal does not have them so
reset_tabs:
    push    rbx
    push    r13
    mov     rdi, s_it
    call    find_cap
    cmp     rdx, 8
    je      .out
    mov     rdi, s_hts
    call    find_cap
    mov     r13, rdx
    test    rdx, rdx
    jz      .out
    mov     rdi, s_tbc
    call    find_cap
    test    rdx, rdx
    jz      .out
    push    rdx
    call    .return
    pop     rsi
    call    send
    call    set_up.columns
    mov     rbx, rax
.next:
    sub     rbx, 8
    jle     .done
    mov     rsi, .spaces
    call    out_str
    mov     rsi, r13
    call    send
    jmp     .next
.done:
    call    .return
.out:
    pop     r13
    pop     rbx
    ret
.return:
    mov     rdi, s_cr
    call    find_cap
    mov     rsi, rdx
    test    rsi, rsi
    jnz     send
    mov     al, 13
    jmp     out_byte
.spaces:
    db "        ", 0

; sane_modes: change [termios] to what a terminal is normally used with
sane_modes:
    and     dword [termios], ~0x1AF9    ;ignbrk parmrk inpck istrip inlcr igncr
    or      dword [termios], 0x2506     ;iuclc ixany ixoff; brkint ignpar icrnl
    mov     dword [termios + 4], 5      ;ixon imaxbel; opost onlcr
    and     dword [termios + 8], ~0xB70 ;csize cstopb parenb parodd clocal
    or      dword [termios + 8], 0xB0   ;cs8 cread
    and     dword [termios + 12], ~0x5C4 ;xcase echonl noflsh tostop echoprt
    or      dword [termios + 12], 0xA3B ;isig icanon echo echoe echok echoctl
    mov     rsi, .characters            ;echoke

; set_characters: set those control characters of the list rsi that are off
set_characters:
.next:
    movzx   ecx, byte [rsi]
    cmp     cl, -1
    je      .out
    mov     al, [rsi + 1]
    add     rsi, 2
    cmp     byte [termios + 17 + rcx], 0
    jne     .next
    mov     [termios + 17 + rcx], al
    jmp     .next
.out:
    ret
sane_modes.characters:
    db 0, 3, 1, 28, 2, 127, 3, 21, 4, 4, 6, 1, 8, 17, 9, 19, 10, 26
    db 12, 18, 13, 15, 14, 23, 15, 22, -1

; send_file: copy the file rdi to standard output, if there is one
send_file:
    push    rbx
    mov     eax, SYS_OPEN
    xor     esi, esi
    xor     edx, edx
    syscall
    test    rax, rax
    js      .out
    mov     ebx, eax
.next:
    mov     eax, SYS_READ
    mov     edi, ebx
    mov     rsi, text
    mov     edx, TEXT_CAP
    syscall
    test    rax, rax
    jle     .close
    mov     rsi, text
    mov     rdx, rax
    call    out_buf
    jmp     .next
.close:
    mov     eax, SYS_CLOSE
    mov     edi, ebx
    syscall
.out:
    pop     rbx
    ret

; run_program: give the command rdi to the shell and wait
run_program:
    push    0
    push    rdi
    push    s_dash_c
    push    s_sh
    call    out_flush
    mov     eax, SYS_FORK
    syscall
    test    rax, rax
    js      .out
    jnz     .wait
    mov     eax, SYS_EXECVE
    mov     rdi, s_sh
    mov     rsi, rsp
    mov     rdx, [opt_envp]
    syscall
    exit    127
.wait:
    mov     rdi, rax
    mov     eax, SYS_WAIT4
    xor     esi, esi
    xor     edx, edx
    xor     r10d, r10d
    syscall
.out:
    add     rsp, 32
    ret

; ---------------------------------------------------------------------------
; Sending
; ---------------------------------------------------------------------------

; send_cap: send the string called rdi, if there is one
send_cap:
    call    find_cap
    mov     rsi, rdx
    cmp     al, 's'
    jne     send.out
    test    rsi, rsi
    jz      send.out

; send: print the string rsi. A delay in it, like $<5>, is only needed by real
; terminals of long ago, unless it is one like $<100/>, for a flash perhaps.
send:
    push    rbx
    mov     rbx, rsi
.next:
    mov     al, [rbx]
    test    al, al
    jz      .done
    cmp     word [rbx], "$<"
    je      .delay
.byte:
    call    out_byte
    inc     rbx
    jmp     .next
.delay:
    lea     rsi, [rbx + 2]
    xor     eax, eax                    ;tenths of milliseconds
    xor     edx, edx                    ;1 with a "/"
    movzx   ecx, byte [rsi]
    cmp     cl, '.'
    je      .whole
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .literal
.digit:
    movzx   ecx, byte [rsi]
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .whole
    inc     rsi
    cmp     eax, 100000
    ja      .digit
    imul    eax, 10
    add     eax, ecx
    jmp     .digit
.whole:
    imul    eax, 10
    cmp     byte [rsi], '.'
    jne     .suffix
    inc     rsi
    movzx   ecx, byte [rsi]
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .suffix
    add     eax, ecx
.fraction:
    inc     rsi
    movzx   ecx, byte [rsi]
    sub     ecx, '0'
    cmp     ecx, 9
    jbe     .fraction
.suffix:
    mov     cl, [rsi]
    inc     rsi
    cmp     cl, '*'
    je      .suffix
    cmp     cl, '/'
    jne     .close
    mov     edx, 1
    jmp     .suffix
.close:
    cmp     cl, '>'
    jne     .literal
    mov     rbx, rsi
    test    edx, edx
    jz      .next
    cmp     byte [out_tty], 0
    je      .next
    xor     edx, edx
    mov     ecx, 10000
    div     ecx
    mov     [timespec], rax
    imul    rdx, rdx, 100000
    mov     [timespec + 8], rdx
    call    out_flush
    mov     eax, SYS_NANOSLEEP
    mov     rdi, timespec
    xor     esi, esi
    syscall
    jmp     .next
.literal:
    mov     al, '$'
    jmp     .byte
.done:
    pop     rbx
.out:
    ret

; ---------------------------------------------------------------------------
; Parameters
; ---------------------------------------------------------------------------

; take_parameters: fill in what the string rsi needs from r12, and move that
; on. eax = 1 if there was anything.
take_parameters:
    push    rbx
    push    r13
    push    r14
    call    count_parameters
    mov     rdi, param_num
    mov     ecx, 10
    xor     eax, eax
    rep     stosq
    mov     rdi, param_str
    mov     ecx, 10
    rep     stosq
    xor     ebx, ebx
    xor     r14d, r14d
.next:
    cmp     rbx, [param_count]
    jae     .more
    inc     ebx
    mov     r13, [r12]
    test    r13, r13
    jz      .done
    mov     rdi, r13
    call    to_number
    jnc     .take
    cmp     byte [param_text + rbx], 0
    je      .done
    xor     eax, eax
.take:
    mov     [param_num + rbx*8], rax
    mov     [param_str + rbx*8], r13
    add     r12, 8
    inc     r14d
    jmp     .next
.more:                                  ;numbers that are not used
    mov     rdi, [r12]
    test    rdi, rdi
    jz      .done
    call    to_number
    jc      .done
    add     r12, 8
    jmp     .more
.done:
    xor     eax, eax
    test    r14d, r14d
    setnz   al
    pop     r14
    pop     r13
    pop     rbx
    ret

; to_number: rax = the number rdi: decimal, octal or hexadecimal, with a sign.
; CF set when it is not one.
to_number:
    xor     eax, eax
    xor     r9d, r9d
    mov     r8d, 10
    cmp     byte [rdi], '-'
    jne     .plus
    inc     r9d
    inc     rdi
    jmp     .base
.plus:
    cmp     byte [rdi], '+'
    jne     .base
    inc     rdi
.base:
    cmp     byte [rdi], '0'
    jne     .check
    cmp     byte [rdi + 1], 0
    je      .check
    mov     r8d, 8
    inc     rdi
    mov     cl, [rdi]
    or      cl, 0x20
    cmp     cl, 'x'
    jne     .check
    mov     r8d, 16
    inc     rdi
.check:
    cmp     byte [rdi], 0
    je      .bad
.digit:
    movzx   ecx, byte [rdi]
    test    ecx, ecx
    jz      .end
    inc     rdi
    sub     ecx, '0'
    cmp     ecx, 9
    jbe     .value
    or      ecx, 0x20
    sub     ecx, 'a' - '0'
    cmp     ecx, 5
    ja      .bad
    add     ecx, 10
.value:
    cmp     ecx, r8d
    jae     .bad
    imul    rax, r8
    add     rax, rcx
    jmp     .digit
.end:
    test    r9d, r9d
    jz      .out
    neg     rax
.out:
    clc
    ret
.bad:
    stc
    ret

; count_parameters: [param_count] = how many the string rsi uses, and
; [param_text] which of them as text. One without any %p takes them in order.
count_parameters:
    mov     qword [param_count], 0
    mov     qword [param_text], 0
    mov     word [param_text + 8], 0
    xor     edx, edx                    ;the last %p
    xor     r8d, r8d                    ;uses without %p
.next:
    lodsb
    test    al, al
    jz      .done
    cmp     al, '%'
    jne     .next
    lodsb
    test    al, al
    jz      .done
    cmp     al, 'p'
    je      .p
    cmp     al, "'"
    je      .character
.format:
    cmp     al, 's'
    je      .text
    cmp     al, 'l'
    je      .text
    cmp     al, 'd'
    je      .use
    cmp     al, 'c'
    je      .use
    cmp     al, 'x'
    je      .use
    cmp     al, 'X'
    je      .use
    cmp     al, 'o'
    je      .use
    cmp     al, ':'
    je      .flags
    cmp     al, ' '
    je      .flags
    cmp     al, '#'
    je      .flags
    cmp     al, '.'
    je      .flags
    cmp     al, '0'
    jb      .other
    cmp     al, '9'
    ja      .other
.flags:
    lodsb
    test    al, al
    jz      .done
    cmp     al, '-'
    je      .flags
    cmp     al, '+'
    je      .flags
    jmp     .format
.other:
    xor     edx, edx
    jmp     .next
.character:
    cmp     byte [rsi], 0
    je      .next
    inc     rsi
    jmp     .other
.p:
    movzx   edx, byte [rsi]
    sub     edx, '0'
    lea     ecx, [rdx - 1]
    cmp     ecx, 8
    ja      .other
    inc     rsi
    cmp     rdx, [param_count]
    jbe     .next
    mov     [param_count], rdx
    jmp     .next
.text:
    inc     r8d
    test    edx, edx
    jz      .next
    mov     byte [param_text + rdx], 1
    jmp     .other
.use:
    inc     r8d
    jmp     .other
.done:
    cmp     qword [param_count], 0
    jne     .out
    mov     ecx, 9
    cmp     r8d, ecx
    cmova   r8d, ecx
    mov     [param_count], r8
.out:
    ret

; expand: rsi = [text] = the string rsi with the parameters filled in
; rbx = the string, r12 = output, r13 = how much there is on the stack
expand:
    push    rbx
    push    r12
    push    r13
    push    r14
    mov     rbx, rsi
    mov     r12, text
    xor     r13d, r13d
    call    has_parameters
    je      .next
    mov     r14d, 9                     ;an old one: the first is on top
.push_all:
    mov     rax, [param_num + r14*8]
    mov     rdx, [param_str + r14*8]
    call    push_value
    dec     r14d
    jnz     .push_all
.next:
    mov     al, [rbx]
    test    al, al
    jz      .done
    inc     rbx
    cmp     al, '%'
    je      .percent
.put:
    call    put
    jmp     .next
.done:
    mov     byte [r12], 0
    mov     rsi, text
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

.percent:
    movzx   eax, byte [rbx]
    test    al, al
    jz      .done
    inc     rbx
    cmp     al, '%'
    je      .put
    mov     rsi, .actions
.action:
    mov     cl, [rsi]
    test    cl, cl
    jz      .format
    cmp     cl, al
    je      .do
    add     rsi, 9
    jmp     .action
.do:
    jmp     [rsi + 1]
.actions:
    %macro action 2
    db %1
    dq %2
    %endmacro
    action 'p', .p
    action 'P', .set
    action 'g', .get
    action "'", .character
    action '{', .constant
    action 'l', .length
    action 'i', .increment
    action '?', .next
    action ';', .next
    action 't', .then
    action 'e', .else
    action '+', .add
    action '-', .subtract
    action '*', .multiply
    action '/', .divide
    action 'm', .modulo
    action '&', .and
    action '|', .or
    action '^', .xor
    action '=', .equal
    action '<', .less
    action '>', .greater
    action 'A', .logical_and
    action 'O', .logical_or
    action '!', .not
    action '~', .complement
    db 0

.p:
    movzx   eax, byte [rbx]
    sub     eax, '0'
    lea     ecx, [rax - 1]
    cmp     ecx, 8
    ja      .next
    inc     rbx
    mov     rdx, [param_str + rax*8]
    mov     rax, [param_num + rax*8]
    call    push_value
    jmp     .next
.set:
    call    pop_value
    movzx   ecx, byte [rbx]
    test    ecx, ecx
    jz      .next
    inc     rbx
    and     ecx, 127
    mov     [variables + rcx*8], rax
    jmp     .next
.get:
    movzx   ecx, byte [rbx]
    test    ecx, ecx
    jz      .next
    inc     rbx
    and     ecx, 127
    mov     rax, [variables + rcx*8]
    jmp     .push
.character:
    movzx   eax, byte [rbx]
    test    eax, eax
    jz      .next
    inc     rbx
    cmp     byte [rbx], "'"
    jne     .push
    inc     rbx
    jmp     .push
.constant:
    xor     eax, eax
    xor     r8d, r8d
    cmp     byte [rbx], '-'
    jne     .constant_digit
    inc     r8d
    inc     rbx
.constant_digit:
    movzx   ecx, byte [rbx]
    test    ecx, ecx
    jz      .constant_end
    inc     rbx
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .constant_end
    imul    eax, 10
    add     eax, ecx
    jmp     .constant_digit
.constant_end:
    test    r8d, r8d
    jz      .push
    neg     eax
.push:
    xor     edx, edx
    call    push_value
    jmp     .next
.length:
    call    pop_value
    xor     eax, eax
    test    rdx, rdx
    jz      .push
.length_next:
    cmp     byte [rdx + rax], 0
    je      .push
    inc     eax
    jmp     .length_next
.increment:
    inc     qword [param_num + 8]
    inc     qword [param_num + 16]
    jmp     .next

.then:
    call    pop_value
    test    eax, eax
    jnz     .next
    mov     r14d, 1                     ;go to the %e, or the end
    jmp     .skip
.else:
    xor     r14d, r14d                  ;go to the end
.skip:
    xor     edx, edx                    ;depth
.skip_next:
    mov     al, [rbx]
    test    al, al
    jz      .done
    inc     rbx
    cmp     al, '%'
    jne     .skip_next
    mov     al, [rbx]
    test    al, al
    jz      .done
    inc     rbx
    cmp     al, '?'
    je      .deeper
    cmp     al, ';'
    je      .end
    cmp     al, 'e'
    jne     .skip_next
    test    edx, edx
    jnz     .skip_next
    test    r14d, r14d
    jz      .skip_next
    jmp     .next
.deeper:
    inc     edx
    jmp     .skip_next
.end:
    dec     edx
    jns     .skip_next
    jmp     .next

; of two: eax = the first, ecx = the second, which is on top
.two:
    call    pop_value
    push    rax
    call    pop_value
    pop     rcx
    ret
.add:
    call    .two
    add     eax, ecx
    jmp     .push
.subtract:
    call    .two
    sub     eax, ecx
    jmp     .push
.multiply:
    call    .two
    imul    eax, ecx
    jmp     .push
.divide:
    call    .two
    movsxd  rax, eax
    movsxd  rcx, ecx
    test    rcx, rcx
    jz      .zero
    cqo
    idiv    rcx
    jmp     .push
.modulo:
    call    .two
    movsxd  rax, eax
    movsxd  rcx, ecx
    test    rcx, rcx
    jz      .zero
    cqo
    idiv    rcx
    mov     rax, rdx
    jmp     .push
.zero:
    xor     eax, eax
    jmp     .push
.and:
    call    .two
    and     eax, ecx
    jmp     .push
.or:
    call    .two
    or      eax, ecx
    jmp     .push
.xor:
    call    .two
    xor     eax, ecx
    jmp     .push
.equal:
    call    .two
    cmp     eax, ecx
    sete    al
    jmp     .truth
.less:
    call    .two
    cmp     eax, ecx
    setl    al
    jmp     .truth
.greater:
    call    .two
    cmp     eax, ecx
    setg    al
.truth:
    movzx   eax, al
    jmp     .push
.logical_and:
    call    .two
    test    eax, eax
    setnz   al
    test    ecx, ecx
    setnz   cl
    and     al, cl
    jmp     .truth
.logical_or:
    call    .two
    or      eax, ecx
    setnz   al
    jmp     .truth
.not:
    call    pop_value
    test    eax, eax
    setz    al
    jmp     .truth
.complement:
    call    pop_value
    not     eax
    jmp     .push

; %[[:]FLAGS][WIDTH[.PRECISION]] and one of doxXsc
; r8 = flags, r9 = width, r10 = precision or -1
.format:
    xor     r8d, r8d
    xor     r9d, r9d
    mov     r10d, -1
    cmp     al, ':'
    jne     .flag
    call    .advance
.flag:
    mov     ecx, 1
    cmp     al, '-'
    je      .set_flag
    mov     ecx, 2
    cmp     al, '+'
    je      .set_flag
    mov     ecx, 4
    cmp     al, ' '
    je      .set_flag
    mov     ecx, 8
    cmp     al, '#'
    je      .set_flag
    mov     ecx, 16
    cmp     al, '0'
    jne     .width
.set_flag:
    or      r8d, ecx
    call    .advance
    jmp     .flag
.width:
    movzx   ecx, al
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .dot
    imul    r9d, 10
    add     r9d, ecx
    cmp     r9d, TEXT_CAP
    ja      .next
    call    .advance
    jmp     .width
.dot:
    cmp     al, '.'
    jne     .conversion
    xor     r10d, r10d
.precision:
    call    .advance
    movzx   ecx, al
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .conversion
    imul    r10d, 10
    add     r10d, ecx
    cmp     r10d, 64
    jbe     .precision
    mov     r10d, 64
    jmp     .precision
.advance:
    mov     al, [rbx]
    test    al, al
    jz      .advanced
    inc     rbx
.advanced:
    ret
.conversion:
    cmp     al, 'c'
    je      .c
    cmp     al, 's'
    je      .s
    mov     r11d, 10
    cmp     al, 'd'
    je      .n
    mov     r11d, 8
    cmp     al, 'o'
    je      .n
    mov     r11d, 16
    cmp     al, 'x'
    je      .n
    cmp     al, 'X'
    jne     .next                       ;unknown: nothing
    or      r8d, 32
.n:
    call    pop_value
    call    format_number
    jmp     .next
.c:
    call    pop_value
    test    al, al
    jnz     .put
    mov     al, 0x80                    ;a zero cannot be in a string
    jmp     .put
.s:
    call    pop_value
    mov     rsi, rdx
    test    rsi, rsi
    jnz     .s_length
    mov     rsi, .nothing
.s_length:
    xor     edx, edx
.s_next:
    cmp     edx, r10d
    je      .s_pad
    cmp     byte [rsi + rdx], 0
    je      .s_pad
    inc     edx
    jmp     .s_next
.s_pad:
    call    put_field
    jmp     .next
.nothing:
    db 0

; has_parameters: ZF set when the string rbx has a %p
has_parameters:
    mov     rsi, rbx
.next:
    cmp     byte [rsi], 0
    je      .none
    cmp     word [rsi], "%%"
    je      .skip
    cmp     word [rsi], "%p"
    je      .out
    inc     rsi
    jmp     .next
.skip:
    add     rsi, 2
    jmp     .next
.none:
    cmp     byte [rsi], 1               ;ZF clear
.out:
    ret

; push_value, pop_value: rax = number, rdx = text, with r13 on the stack
push_value:
    cmp     r13d, STACK_MAX
    jae     .out
    mov     [stack + r13*8], rax
    mov     [stack_str + r13*8], rdx
    inc     r13d
.out:
    ret
pop_value:
    xor     eax, eax
    xor     edx, edx
    test    r13d, r13d
    jz      .out
    dec     r13d
    mov     rax, [stack + r13*8]
    mov     rdx, [stack_str + r13*8]
.out:
    ret

put:                                    ;al at r12
    cmp     r12, text + TEXT_CAP
    jae     .out
    mov     [r12], al
    inc     r12
.out:
    ret

; put_field: the rdx bytes at rsi in a field of r9, on the left with flag 1
put_field:
    push    rbx
    push    r13
    push    r14
    mov     rbx, rsi
    mov     r13, rdx
    mov     r14d, r9d
    sub     r14, rdx
    test    r8d, 1
    jnz     .text
.left:
    call    .pad
.text:
    test    r13, r13
    jz      .right
    mov     al, [rbx]
    call    put
    inc     rbx
    dec     r13
    jmp     .text
.right:
    call    .pad
    pop     r14
    pop     r13
    pop     rbx
    ret
.pad:
    cmp     r14, 0
    jle     .padded
    mov     al, ' '
    call    put
    dec     r14
    jmp     .pad
.padded:
    ret

; format_number: eax in base r11 with the flags r8, width r9 and precision r10
format_number:
    push    rbx
    push    r13
    xor     ebx, ebx                    ;the sign or a prefix
    cmp     r11d, 10
    jne     .unsigned
    test    eax, eax
    jns     .positive
    neg     eax
    mov     ebx, '-'
    jmp     .unsigned
.positive:
    test    r8d, 4
    jz      .plus
    mov     ebx, ' '
.plus:
    test    r8d, 2
    jz      .unsigned
    mov     ebx, '+'
.unsigned:
    mov     r13d, eax                   ;for the prefix
    mov     rsi, digits + 72
    xor     ecx, ecx                    ;digits
    test    eax, eax
    jnz     .digit
    test    r10d, r10d                  ;precision 0: no digits for 0
    jz      .zeros
.digit:
    xor     edx, edx
    div     r11d
    cmp     dl, 10
    jb      .decimal
    add     dl, 'a' - '0' - 10
    test    r8d, 32
    jz      .decimal
    sub     dl, 32
.decimal:
    add     dl, '0'
    dec     rsi
    mov     [rsi], dl
    inc     ecx
    test    eax, eax
    jnz     .digit
.zeros:
    mov     edx, r10d
    cmp     edx, -1
    jne     .fill
    mov     edx, 1
    test    r8d, 16                     ;zeros up to the width
    jz      .fill
    test    r8d, 1
    jnz     .fill
    mov     edx, r9d
    cmp     edx, 60
    jbe     .room
    mov     edx, 60
.room:
    test    ebx, ebx
    jz      .hex_room
    dec     edx
.hex_room:
    cmp     r11d, 16
    jne     .fill
    test    r8d, 8
    jz      .fill
    test    r13d, r13d
    jz      .fill
    sub     edx, 2
.fill:
    cmp     ecx, edx
    jge     .prefix
    dec     rsi
    mov     byte [rsi], '0'
    inc     ecx
    jmp     .fill
.prefix:
    test    r8d, 8
    jz      .sign
    cmp     r11d, 8
    jne     .hex
    test    ecx, ecx
    jz      .octal
    cmp     byte [rsi], '0'
    je      .sign
.octal:
    mov     ebx, '0'
    jmp     .sign
.hex:
    cmp     r11d, 16
    jne     .sign
    test    r13d, r13d
    jz      .sign
    dec     rsi
    mov     byte [rsi], 'x'
    test    r8d, 32
    jz      .hex_zero
    mov     byte [rsi], 'X'
.hex_zero:
    inc     ecx
    mov     ebx, '0'
.sign:
    test    ebx, ebx
    jz      .put
    dec     rsi
    mov     [rsi], bl
    inc     ecx
.put:
    mov     edx, ecx
    pop     r13
    pop     rbx
    jmp     put_field

; ---------------------------------------------------------------------------
; The entry
; ---------------------------------------------------------------------------

; find_cap: look for the name rdi. al = 'b' for a flag, with rdx = 0 or 1,
; 'n' for a number, with rdx = -1 when there is none, 's' for a string, with
; rdx = 0 when there is none, or 0 when there is no such name (and rdx = 0)
find_cap:
    push    rbx
    push    r12
    mov     r12, rdi
    mov     rsi, cap_bools
    call    .index
    jnc     .bool
    mov     rsi, cap_numbers
    call    .index
    jnc     .number
    mov     rsi, cap_strings
    call    .index
    jnc     .string
    xor     ebx, ebx                    ;the extensions
.extension:
    mov     rax, [bool_count + 8]
    add     rax, [number_count + 8]
    add     rax, [string_count + 8]
    cmp     rbx, rax
    jae     .none
    mov     rax, [ext_names]
    movzx   eax, word [rax + rbx*2]
    add     rax, [ext_text]
    cmp     rax, [table_end + 8]
    jae     .next
    mov     rdi, r12
    mov     rsi, rax
    call    streq
    je      .extended
.next:
    inc     ebx
    jmp     .extension
.none:
    xor     eax, eax
    xor     edx, edx
.out:
    pop     r12
    pop     rbx
    ret
.extended:
    mov     ecx, 8                      ;use the second set
    mov     rax, rbx
    cmp     rax, [bool_count + 8]
    jb      .get_bool
    sub     rax, [bool_count + 8]
    cmp     rax, [number_count + 8]
    jb      .get_number
    sub     rax, [number_count + 8]
    jmp     .get_string

.index:                                 ;rax = place of r12 in the names rsi
    xor     ebx, ebx
.index_next:
    cmp     byte [rsi], 0
    je      .index_none
    mov     rdi, r12
    push    rsi
    call    streq
    pop     rsi
    je      .index_found
.index_skip:
    inc     rsi
    cmp     byte [rsi - 1], 0
    jne     .index_skip
    inc     ebx
    jmp     .index_next
.index_found:
    mov     eax, ebx
    xor     ecx, ecx                    ;CF clear
    ret
.index_none:
    stc
    ret

.bool:
    cmp     rax, [bool_count]
    jae     .no_bool
.get_bool:
    mov     rdx, [bools + rcx]
    movzx   edx, byte [rdx + rax]
    cmp     edx, 1
    je      .is_bool
.no_bool:
    xor     edx, edx
.is_bool:
    mov     al, 'b'
    jmp     .out
.number:
    cmp     rax, [number_count]
    jae     .no_number
.get_number:
    mov     rdx, [numbers + rcx]
    cmp     qword [number_size], 4
    je      .wide
    movsx   rdx, word [rdx + rax*2]
    jmp     .got_number
.wide:
    movsxd  rdx, dword [rdx + rax*4]
.got_number:
    test    rdx, rdx
    jns     .is_number
.no_number:
    mov     rdx, -1
.is_number:
    mov     al, 'n'
    jmp     .out
.string:
    cmp     rax, [string_count]
    jae     .no_string
.get_string:
    mov     rdx, [strings + rcx]
    movsx   rdx, word [rdx + rax*2]
    test    rdx, rdx
    js      .no_string
    add     rdx, [table + rcx]
    cmp     rdx, [table_end + rcx]
    jb      .is_string
.no_string:
    xor     edx, edx
.is_string:
    mov     al, 's'
    jmp     .out

; open_entry: read the entry of the terminal, or exit
open_entry:
    push    rbx
    mov     rdi, s_TERMINFO
    call    variable
    test    rax, rax
    jz      .home
    mov     rsi, rax
    call    .try
.home:
    mov     rdi, s_HOME
    call    variable
    test    rax, rax
    jz      .dirs
    mov     rsi, rax
    mov     rdx, s_home_dir
    call    .try_with
.dirs:
    mov     rdi, s_DIRS
    call    variable
    test    rax, rax
    jz      .standard
    mov     rbx, rax
.dir:
    mov     rsi, rbx                    ;up to a colon
    mov     rdi, text
.copy:
    mov     al, [rbx]
    test    al, al
    jz      .copied
    cmp     al, ':'
    je      .copied
    inc     rbx
    cmp     rdi, text + PATH_CAP
    jae     .copy
    stosb
    jmp     .copy
.copied:
    mov     byte [rdi], 0
    cmp     byte [text], 0              ;an empty one is for those below
    je      .dir_next
    mov     rsi, text
    call    .try
.dir_next:
    cmp     byte [rbx], 0
    je      .standard
    inc     rbx
    jmp     .dir
.standard:
    mov     rsi, dir_etc
    call    .try
    mov     rsi, dir_lib
    call    .try
    mov     rsi, dir_usr
    call    .try
unknown_terminal:
    mov     rsi, m_terminal
    call    err_str
    mov     rsi, [term]
    call    err_str
    mov     rsi, m_quote_nl
    call    err_str
    finish  3

; .try: look for the entry in the directory rsi. When it is there, read it and
; return from open_entry. .try_with: in rsi with rdx after it
open_entry.try:
    mov     rdx, expand.nothing
open_entry.try_with:
    mov     r8, [term]                  ;just a name
    cmp     byte [r8], 0
    je      .out
    xor     ecx, ecx
.check:
    mov     al, [r8 + rcx]
    inc     ecx
    cmp     al, '/'
    je      .out
    test    al, al
    jnz     .check
    cmp     ecx, 1024
    ja      .out
    mov     rdi, pathbuf
    call    .append
    mov     rsi, rdx
    call    .append
    mov     al, '/'
    stosb
    mov     al, [r8]
    stosb
    mov     al, '/'
    stosb
    mov     rsi, r8
    call    .append
    mov     byte [rdi], 0
    mov     eax, SYS_OPEN
    mov     rdi, pathbuf
    xor     esi, esi
    xor     edx, edx
    syscall
    test    rax, rax
    js      .out
    push    rax
    mov     edi, eax
    mov     eax, SYS_READ
    mov     rsi, entry
    mov     edx, TI_MAX
    syscall
    pop     rdi
    push    rax
    mov     eax, SYS_CLOSE
    syscall
    pop     rax
    test    rax, rax
    jle     .out
    add     rsp, 8                      ;the return address
    pop     rbx
.out:
    ret
.append:                                ;what is too long will not be found
    lodsb
    test    al, al
    jz      .out
    cmp     rdi, pathbuf + PATH_CAP - 1100
    jae     .out
    stosb
    jmp     .append

; parse_entry: find the parts of the entry of rax bytes, or exit
; rsi = place in it, r8 = its end
parse_entry:
    lea     r8, [entry + rax]
    cmp     rax, 12
    jb      unknown_terminal
    mov     ecx, 2
    cmp     word [entry], TI_MAGIC16
    je      .size
    mov     ecx, 4
    cmp     word [entry], TI_MAGIC32
    jne     unknown_terminal
.size:
    mov     [number_size], rcx
    movzx   eax, word [entry + 2]       ;the names
    lea     rsi, [entry + 12 + rax]
    cmp     rsi, r8
    ja      unknown_terminal
    test    eax, eax
    jz      unknown_terminal
    mov     byte [rsi - 1], 0           ;as it should be
    movzx   eax, word [entry + 4]
    movzx   r9d, word [entry + 6]
    movzx   r10d, word [entry + 8]
    xor     edi, edi
    xor     r11d, r11d                  ;no names in the table
    call    .parts
    movzx   eax, word [entry + 10]      ;the table
    call    .table
    jc      unknown_terminal

; the extensions: the same again, with the names in the table as well
    call    .even
    lea     rax, [rsi + 10]
    cmp     rax, r8
    ja      .out
    movzx   eax, word [rsi]
    movzx   r9d, word [rsi + 2]
    movzx   r10d, word [rsi + 4]
    movzx   edx, word [rsi + 8]
    push    rdx
    add     rsi, 10
    mov     edi, 8
    lea     r11, [rax + r9]
    add     r11, r10
    call    .parts
    pop     rax
    call    .table
    jc      .none
    lea     rax, [r11*2]                ;where the names are: before the table
    mov     rcx, [table + 8]
    sub     rcx, rax
    mov     [ext_names], rcx
; the names start after the last of the values
    mov     rdx, [table + 8]
    mov     rcx, [string_count + 8]
    mov     r9, [strings + 8]
.value:
    test    rcx, rcx
    jz      .values_end
    dec     rcx
    movsx   rax, word [r9 + rcx*2]
    test    rax, rax
    js      .value
    add     rax, [table + 8]
.value_end:
    cmp     rax, [table_end + 8]
    jae     .value
    inc     rax
    cmp     byte [rax - 1], 0
    jne     .value_end
    cmp     rax, rdx
    cmova   rdx, rax
    jmp     .value
.values_end:
    mov     [ext_text], rdx
.out:
    ret
.none:
    mov     qword [bool_count + 8], 0
    mov     qword [number_count + 8], 0
    mov     qword [string_count + 8], 0
    ret

.even:
    mov     rax, rsi
    sub     rax, entry
    and     eax, 1
    add     rsi, rax
    ret

; .parts: rax flags, r9 numbers and r10 strings at rsi, and r11 offsets of names;
; rdi = 0 for the first set and 8 for the second
.parts:
    mov     [bools + rdi], rsi
    mov     [bool_count + rdi], rax
    add     rsi, rax
    call    .even
    mov     [numbers + rdi], rsi
    mov     [number_count + rdi], r9
    imul    r9, [number_size]
    add     rsi, r9
    mov     [strings + rdi], rsi
    mov     [string_count + rdi], r10
    lea     rsi, [rsi + r10*2]
    lea     rsi, [rsi + r11*2]
    ret

; .table: rax bytes at rsi. CF set when that is more than there is.
.table:
    mov     [table + rdi], rsi
    add     rsi, rax
    mov     [table_end + rdi], rsi
    cmp     rsi, r8
    ja      .beyond
    test    rax, rax
    jz      .fits
    mov     byte [rsi - 1], 0           ;as it should be
.fits:
    clc
    ret
.beyond:
    stc
    ret
