; src/stty.asm -- stty(1): show or change the settings of a terminal.
; Usage: stty [-F DEVICE] [-a | -g | SETTING...]
;   -a  show everything
;   -F  use DEVICE instead of standard input
;   -g  show the settings as one word, which can be given back as SETTING
;
; Without SETTING, what differs from "stty sane" is shown. A setting can be
;   the name of a flag, with "-" before it to turn it off; see the table
;   CHAR X   where CHAR is intr, quit, erase, kill and so on, and X a character,
;            ^X, ^? for DEL, ^- or undef for none, or a number
;   min N, time N, line N, rows N, cols N or columns N
;   N, ispeed N, ospeed N for the speed, which is one and the same for both
;   size or speed, which print that
;   [-]drain: wait until output has been sent before changing anything (as is
;            usual), or not
;   sane, ek, crt, dec, and [-]raw, cooked, cbreak, evenp, parity, oddp, nl,
;            pass8, litout, decctlq, tabs, lcase, which stand for several others

    %include "include/sysdefs.inc"

    %define PROG "stty"

    %include "include/util.inc"

    %define TCGETS 0x5401
    %define TCSETS 0x5402
    %define TCSETSW 0x5403
    %define TIOCGWINSZ 0x5413
    %define TIOCSWINSZ 0x5414
    %define O_NONBLOCK 0x800
    %define SYS_FCNTL 72
    %define F_GETFL 3
    %define F_SETFL 4
    %define EINVAL 22

; struct termios of the kernel
    %define C_IFLAG 0
    %define C_OFLAG 4
    %define C_CFLAG 8
    %define C_LFLAG 12
    %define C_LINE 16
    %define C_CC 17
    %define T_SIZE 36
    %define NCCS 19
    %define SAVED_CCS 32                ;with -g, as many as the C library has

    %define VINTR 0
    %define VQUIT 1
    %define VERASE 2
    %define VKILL 3
    %define VEOF 4
    %define VTIME 5
    %define VMIN 6
    %define VSWTC 7
    %define VSTART 8
    %define VSTOP 9
    %define VSUSP 10
    %define VEOL 11
    %define VREPRINT 12
    %define VDISCARD 13
    %define VWERASE 14
    %define VLNEXT 15
    %define VEOL2 16

    %define CBAUD 0x100F
    %define CSIZE 0x30
    %define CS7 0x20
    %define CS8 0x30
    %define PARENB 0x100
    %define PARODD 0x200
    %define ISTRIP 0x20
    %define INLCR 0x40
    %define IGNCR 0x80
    %define ICRNL 0x100
    %define IUCLC 0x200
    %define IXANY 0x800
    %define COOKED_I 0x526              ;brkint ignpar istrip icrnl ixon
    %define OPOST 1
    %define OLCUC 2
    %define ONLCR 4
    %define OCRNL 8
    %define ONLRET 0x20
    %define TABDLY 0x1800
    %define ISIG 1
    %define ICANON 2
    %define XCASE 4
    %define CRT_L 0xA10                 ;echoe echoctl echoke

; a flag in the table
    %define M_BITS 0
    %define M_MASK 4                    ;0 when there is just one bit
    %define M_FIELD 8
    %define M_FLAGS 9
    %define M_NAME 10

    %define F_SET 1                     ;by sane
    %define F_CLEAR 2                   ;by sane
    %define F_REVERSE 4                 ;can have a "-"
    %define F_HIDDEN 8                  ;another name

section .bss
    termios     resb 64
    check       resb 64
    winsize     resw 4
    fd          resd 1
    device      resq 1
    settings    resq 1                  ;those of the arguments
    count       resq 1
    column      resq 1
    columns     resq 1
    piece       resb 64                 ;what is to be printed next
    piece_len   resq 1
    style       resb 1                  ;'a', 'g' or 0
    changed     resb 1
    no_drain    resb 1
    dry         resb 1                  ;only check the settings

section .data
    input_speed dd -1                   ;codes of those in the arguments
    output_speed dd -1

section .rodata
    m_input     db "standard input", 0
    m_invalid   db "stty: invalid argument '", 0
    m_missing   db "stty: missing argument to '", 0
    m_number    db "stty: invalid number '", 0
    s_all       db "--all", 0
    s_save      db "--save", 0
    s_file      db "--file", 0
    s_columns   db "COLUMNS=", 0
    s_undef     db "<undef>", 0
    s_undef_arg db "undef", 0
    s_none      db "^-", 0
    s_no_drain  db "-"
    s_drain     db "drain", 0

    %macro mode 5                       ;name, field, bits, mask, flags
    dd %3, %4
    db %2, %5, %1, 0
    %endmacro
modes:
    mode "parenb", 8, 0x100, 0, 4
    mode "parodd", 8, 0x200, 0, 4
    mode "cmspar", 8, 0x40000000, 0, 4
    mode "cs5", 8, 0, 0x30, 0
    mode "cs6", 8, 0x10, 0x30, 0
    mode "cs7", 8, 0x20, 0x30, 0
    mode "cs8", 8, 0x30, 0x30, 0
    mode "hupcl", 8, 0x400, 0, 4
    mode "hup", 8, 0x400, 0, 12
    mode "cstopb", 8, 0x40, 0, 4
    mode "cread", 8, 0x80, 0, 5
    mode "clocal", 8, 0x800, 0, 4
    mode "crtscts", 8, 0x80000000, 0, 4
    mode "ignbrk", 0, 1, 0, 6
    mode "brkint", 0, 2, 0, 5
    mode "ignpar", 0, 4, 0, 4
    mode "parmrk", 0, 8, 0, 4
    mode "inpck", 0, 0x10, 0, 4
    mode "istrip", 0, 0x20, 0, 4
    mode "inlcr", 0, 0x40, 0, 6
    mode "igncr", 0, 0x80, 0, 6
    mode "icrnl", 0, 0x100, 0, 5
    mode "ixon", 0, 0x400, 0, 4
    mode "ixoff", 0, 0x1000, 0, 6
    mode "tandem", 0, 0x1000, 0, 12
    mode "iuclc", 0, 0x200, 0, 6
    mode "ixany", 0, 0x800, 0, 6
    mode "imaxbel", 0, 0x2000, 0, 5
    mode "iutf8", 0, 0x4000, 0, 6
    mode "opost", 4, 1, 0, 5
    mode "olcuc", 4, 2, 0, 6
    mode "ocrnl", 4, 8, 0, 6
    mode "onlcr", 4, 4, 0, 5
    mode "onocr", 4, 0x10, 0, 6
    mode "onlret", 4, 0x20, 0, 6
    mode "ofill", 4, 0x40, 0, 6
    mode "ofdel", 4, 0x80, 0, 6
    mode "nl1", 4, 0x100, 0x100, 2
    mode "nl0", 4, 0, 0x100, 1
    mode "cr3", 4, 0x600, 0x600, 2
    mode "cr2", 4, 0x400, 0x600, 2
    mode "cr1", 4, 0x200, 0x600, 2
    mode "cr0", 4, 0, 0x600, 1
    mode "tab3", 4, 0x1800, 0x1800, 2
    mode "tab2", 4, 0x1000, 0x1800, 2
    mode "tab1", 4, 0x800, 0x1800, 2
    mode "tab0", 4, 0, 0x1800, 1
    mode "bs1", 4, 0x2000, 0x2000, 2
    mode "bs0", 4, 0, 0x2000, 1
    mode "vt1", 4, 0x4000, 0x4000, 2
    mode "vt0", 4, 0, 0x4000, 1
    mode "ff1", 4, 0x8000, 0x8000, 2
    mode "ff0", 4, 0, 0x8000, 1
    mode "isig", 12, 1, 0, 5
    mode "icanon", 12, 2, 0, 5
    mode "iexten", 12, 0x8000, 0, 5
    mode "echo", 12, 8, 0, 5
    mode "echoe", 12, 0x10, 0, 5
    mode "crterase", 12, 0x10, 0, 12
    mode "echok", 12, 0x20, 0, 5
    mode "echonl", 12, 0x40, 0, 6
    mode "noflsh", 12, 0x80, 0, 6
    mode "xcase", 12, 4, 0, 6
    mode "tostop", 12, 0x100, 0, 6
    mode "echoprt", 12, 0x400, 0, 6
    mode "prterase", 12, 0x400, 0, 12
    mode "echoctl", 12, 0x200, 0, 5
    mode "ctlecho", 12, 0x200, 0, 12
    mode "echoke", 12, 0x800, 0, 5
    mode "crtkill", 12, 0x800, 0, 12
    mode "flusho", 12, 0x1000, 0, 6
    mode "extproc", 12, 0x10000, 0, 6
modes_end:

; the control characters, with their value for sane
    %macro control 3
    db %2, %3, %1, 0
    %endmacro
controls:
    control "intr", VINTR, 3
    control "quit", VQUIT, 28
    control "erase", VERASE, 127
    control "kill", VKILL, 21
    control "eof", VEOF, 4
    control "eol", VEOL, 0
    control "eol2", VEOL2, 0
    control "swtch", VSWTC, 0
    control "start", VSTART, 17
    control "stop", VSTOP, 19
    control "susp", VSUSP, 26
    control "rprnt", VREPRINT, 18
    control "werase", VWERASE, 23
    control "lnext", VLNEXT, 22
    control "discard", VDISCARD, 15
controls_hidden:
    control "min", VMIN, 1
    control "time", VTIME, 0
    db -1

    align 4
speeds:                                 ;and their code in c_cflag
    dd 0, 0, 50, 1, 75, 2, 110, 3, 134, 4, 150, 5, 200, 6, 300, 7, 600, 8
    dd 1200, 9, 1800, 10, 2400, 11, 4800, 12, 9600, 13, 19200, 14, 38400, 15
    dd 57600, 0x1001, 115200, 0x1002, 230400, 0x1003, 460800, 0x1004
    dd 500000, 0x1005, 576000, 0x1006, 921600, 0x1007, 1000000, 0x1008
    dd 1152000, 0x1009, 1500000, 0x100A, 2000000, 0x100B, 2500000, 0x100C
    dd 3000000, 0x100D, 3500000, 0x100E, 4000000, 0x100F, -1

; settings that are not in the table of flags. The byte says whether the name
; can have a "-" (1) or needs an argument (2).
    %macro special 3
    dq %3
    db %2, %1, 0
    %endmacro
specials:
    special "evenp", 1, evenp
    special "parity", 1, evenp
    special "oddp", 1, oddp
    special "nl", 1, nl
    special "ek", 0, ek
    special "sane", 0, sane
    special "cooked", 1, cooked
    special "raw", 1, raw
    special "pass8", 1, pass8
    special "litout", 1, litout
    special "cbreak", 1, cbreak
    special "decctlq", 1, decctlq
    special "tabs", 1, tabs
    special "lcase", 1, lcase
    special "LCASE", 1, lcase
    special "crt", 0, crt
    special "dec", 0, dec_modes
    special "size", 0, print_size
    special "speed", 0, print_speed
    special "ispeed", 2, set_input_speed
    special "ospeed", 2, set_output_speed
    special "rows", 2, set_rows
    special "cols", 2, set_columns
    special "columns", 2, set_columns
    special "line", 2, set_line
    dq 0

section .text
global _start

; r12 = argument, r13 = the settings, r14 = their number
_start:
    args_init
    mov     r12, [opt_argv]
    mov     r13, r12                    ;gather the settings in there
    xor     r14d, r14d
.argument:
    add     r12, 8
    mov     rbx, [r12]
    test    rbx, rbx
    jz      .parsed
    cmp     byte [rbx], '-'
    jne     .setting
    cmp     byte [rbx + 1], 'F'
    je      .device
    cmp     byte [rbx + 1], '-'
    je      .long
    lea     rsi, [rbx + 1]              ;-a, -g or both
.letter:
    lodsb
    test    al, al
    jz      .style
    cmp     al, 'a'
    je      .letter
    cmp     al, 'g'
    je      .letter
    jmp     .setting
.style:
    lea     rsi, [rbx + 1]
.next_letter:
    lodsb
    test    al, al
    jz      .argument
    call    .set_style
    jmp     .next_letter
.set_style:
    cmp     byte [style], 0
    je      .new_style
    cmp     [style], al
    jne     .two_styles
.new_style:
    mov     [style], al
    ret
.two_styles:
    die     1, "-a and -g cannot be used together"
.device:
    lea     rdi, [rbx + 2]
    cmp     byte [rdi], 0
    jne     .set_device
.device_next:
    add     r12, 8
    mov     rdi, [r12]
    test    rdi, rdi
    jz      .usage
.set_device:
    cmp     qword [device], 0
    jne     .two_devices
    mov     [device], rdi
    jmp     .argument
.two_devices:
    die     1, "only one device may be given"
.long:
    mov     rdi, rbx
    mov     rsi, s_all
    call    streq
    mov     al, 'a'
    je      .long_style
    mov     rsi, s_save
    call    streq
    mov     al, 'g'
    je      .long_style
    mov     rsi, s_file
    call    streq
    je      .device_next
    mov     ecx, 6
    mov     rsi, s_file
    repe    cmpsb
    jne     .setting
    cmp     byte [rdi], '='
    jne     .setting
    inc     rdi
    jmp     .set_device
.long_style:
    call    .set_style
    jmp     .argument
.setting:
    mov     rdi, rbx                    ;[-]drain does not count
    mov     rsi, s_drain
    call    streq
    je      .drain
    mov     rsi, s_no_drain
    call    streq
    je      .no_drain
    mov     [r13 + r14*8], rbx
    inc     r14
    jmp     .argument
.drain:
    mov     byte [no_drain], 0
    jmp     .argument
.no_drain:
    mov     byte [no_drain], 1
    jmp     .argument
.usage:
    usage   1, "stty [-F DEVICE] [-a | -g | SETTING...]"
.parsed:
    mov     qword [r13 + r14*8], 0
    cmp     byte [style], 0
    je      .open
    test    r14, r14
    jz      .open
    die     1, "-a and -g only show settings; they cannot be changed as well"
.open:
    mov     rdi, [device]
    test    rdi, rdi
    jz      .get
    mov     eax, SYS_OPEN
    mov     esi, O_NONBLOCK             ;do not wait for a modem
    xor     edx, edx
    syscall
    test    rax, rax
    js      .fail
    mov     [fd], eax
    mov     edi, eax
    mov     eax, SYS_FCNTL
    mov     esi, F_GETFL
    syscall
    test    rax, rax
    js      .fail
    mov     edx, eax
    and     edx, ~O_NONBLOCK
    mov     eax, SYS_FCNTL
    mov     edi, [fd]
    mov     esi, F_SETFL
    syscall
.get:
    mov     eax, SYS_IOCTL
    mov     edi, [fd]
    mov     esi, TCGETS
    mov     rdx, termios
    syscall
    test    rax, rax
    js      .fail
    call    find_columns
    mov     rsi, termios
    mov     rdi, check
    mov     ecx, T_SIZE
    rep     movsb
    test    r14, r14
    jnz     .change
    cmp     byte [style], 'g'
    je      .save
    call    show
    jmp     .done
.save:
    call    print_saved
.done:
    finish  0

.change:
    mov     byte [dry], 1               ;look for mistakes first
    call    change_all
    mov     eax, [input_speed]
    cmp     eax, -1
    je      .same_speed
    mov     ecx, [output_speed]
    cmp     ecx, -1
    je      .same_speed
    cmp     eax, ecx
    jne     .two_speeds
.same_speed:
    mov     byte [dry], 0
    mov     rsi, check
    mov     rdi, termios
    mov     ecx, T_SIZE
    rep     movsb
    call    change_all
    cmp     byte [changed], 0
    je      .done
    mov     esi, TCSETSW
    mov     eax, TCSETS
    cmp     byte [no_drain], 0
    cmovne  esi, eax
    mov     eax, SYS_IOCTL
    mov     edi, [fd]
    mov     rdx, termios
    syscall
    test    rax, rax
    js      .fail
    mov     eax, SYS_IOCTL              ;a driver can take only some of it
    mov     edi, [fd]
    mov     esi, TCGETS
    mov     rdx, check
    syscall
    test    rax, rax
    js      .fail
    mov     rsi, termios
    mov     rdi, check
    mov     ecx, T_SIZE
    repe    cmpsb
    je      .done
    call    out_flush
    die     1, "not all of the settings could be made"
.two_speeds:
    die     1, "the speeds for input and output cannot be different"
.fail:
fail:
    push    rax
    call    out_flush
    pop     rax
    mov     rdi, [device]
    mov     rcx, m_input
    test    rdi, rdi
    cmovz   rdi, rcx
    call    warn_errno
    finish  1

; ---------------------------------------------------------------------------
; Changing
; ---------------------------------------------------------------------------

change_all:
    push    r12
    mov     r12, r13
.next:
    mov     rbx, [r12]
    test    rbx, rbx
    jz      .out
    add     r12, 8
    call    change
    jmp     .next
.out:
    pop     r12
    ret

; change: do the setting rbx; r12 = the next argument, moved on if it is used
change:
    push    r13
    push    r14
    xor     r14d, r14d                  ;1 with a "-"
    mov     r13, rbx                    ;the name
    cmp     byte [rbx], '-'
    jne     .flags
    inc     r13
    inc     r14d
.flags:
    mov     rdx, modes
.flag:
    cmp     rdx, modes_end
    je      .specials
    lea     rsi, [rdx + M_NAME]
    mov     rdi, r13
    call    streq
    je      .found
    call    skip_name
    mov     rdx, rsi
    jmp     .flag
.found:
    test    r14d, r14d
    jz      .set
    test    byte [rdx + M_FLAGS], F_REVERSE
    jz      .invalid
    movzx   ecx, byte [rdx + M_FIELD]
    mov     eax, [rdx + M_BITS]
    or      eax, [rdx + M_MASK]
    not     eax
    and     [termios + rcx], eax
    jmp     .changed
.set:
    call    set_flag
.changed:
    mov     byte [changed], 1
.out:
    pop     r14
    pop     r13
    ret

.specials:
    mov     rdx, specials
.special:
    cmp     qword [rdx], 0
    je      .controls
    lea     rsi, [rdx + 9]
    mov     rdi, r13
    call    streq
    je      .special_found
    call    skip_name
    mov     rdx, rsi
    jmp     .special
.special_found:
    mov     al, [rdx + 8]
    cmp     al, 2
    je      .argument
    test    r14d, r14d
    jz      .call
    test    al, al
    jz      .invalid
.call:
    mov     byte [changed], 1
    test    r14d, r14d                  ;ZF clear with a "-"
    call    [rdx]
    jmp     .out
.argument:
    test    r14d, r14d
    jnz     .invalid
    call    .take
    call    [rdx]
    jmp     .out
.take:                                  ;rdi = the next argument
    mov     rdi, [r12]
    add     r12, 8
    test    rdi, rdi
    jz      .missing
    ret

.controls:
    test    r14d, r14d
    jnz     .invalid
    mov     rdx, controls
.control:
    cmp     byte [rdx], -1
    je      .others
    lea     rsi, [rdx + 2]
    mov     rdi, rbx
    call    streq
    je      .control_found
    call    skip_name
    mov     rdx, rsi
    jmp     .control
.control_found:
    call    .take
    movzx   r13d, byte [rdx]
    call    control_value
    mov     [termios + C_CC + r13], al
    jmp     .changed
.others:
    mov     rdi, rbx
    call    find_speed
    jc      .saved
    mov     [input_speed], eax
    mov     [output_speed], eax
    call    set_speed.code
    jmp     .out
.saved:
    mov     rsi, rbx
    call    restore
    jnc     .changed
.invalid:
    mov     rsi, m_invalid
    jmp     bad_setting
.missing:
    mov     rsi, m_missing

; bad_setting: the message rsi about rbx, and exit
bad_setting:
    push    rsi
    call    out_flush
    pop     rsi
    call    err_str
    mov     rsi, rbx
    call    err_str
    mov     rsi, util_quote_nl
    call    err_str
    finish  1

; skip_name: rsi = the byte after the name at rsi
skip_name:
    lodsb
    test    al, al
    jnz     skip_name
    ret

; set_flag: do what the entry rdx of the table says
set_flag:
    movzx   ecx, byte [rdx + M_FIELD]
    mov     eax, [rdx + M_MASK]
    not     eax
    and     [termios + rcx], eax
    mov     eax, [rdx + M_BITS]
    or      [termios + rcx], eax
    ret

; number: rax = the number rdi, which can be octal or hexadecimal. Exits when
; it is not one, or over 0xFFFFFFFF.
number:
    xor     eax, eax
    mov     r8d, 10
    mov     rsi, rdi
    cmp     byte [rsi], '0'
    jne     .digits
    cmp     byte [rsi + 1], 0
    je      .digits
    mov     r8d, 8
    inc     rsi
    mov     cl, [rsi]
    or      cl, 0x20
    cmp     cl, 'x'
    jne     .digits
    mov     r8d, 16
    inc     rsi
.digits:
    cmp     byte [rsi], 0
    je      .bad
.digit:
    movzx   ecx, byte [rsi]
    test    ecx, ecx
    jz      .out
    inc     rsi
    call    hex_digit
    cmp     ecx, r8d
    jae     .bad
    imul    rax, r8
    add     rax, rcx
    mov     rcx, rax
    shr     rcx, 32
    jz      .digit
.bad:
    mov     rbx, rdi
    mov     rsi, m_number
    jmp     bad_setting
.out:
    ret

; hex_digit: ecx = the value of the digit cl, or something above 15
hex_digit:
    sub     ecx, '0'
    cmp     ecx, 9
    jbe     .out
    or      ecx, 0x20
    sub     ecx, 'a' - '0'
    cmp     ecx, 6
    jae     .none
    add     ecx, 10
    ret
.none:
    mov     ecx, 99
.out:
    ret

; control_value: al = the value for a control character, r13 = which, that the
; argument rdi describes
control_value:
    cmp     r13d, VMIN
    je      .number
    cmp     r13d, VTIME
    je      .number
    mov     al, [rdi]
    test    al, al
    jz      .out
    cmp     byte [rdi + 1], 0
    je      .out
    mov     rsi, s_none
    call    streq
    je      .none
    mov     rsi, s_undef_arg
    call    streq
    je      .none
    cmp     byte [rdi], '^'
    jne     .number
    mov     al, [rdi + 1]
    cmp     al, '?'
    je      .delete
    and     al, 0x9F
.out:
    ret
.none:
    xor     eax, eax
    ret
.delete:
    mov     al, 127
    ret
.number:
    call    number
    cmp     rax, 255
    ja      number.bad
    ret

; find_speed: eax = the code for the speed rdi. CF set for others.
find_speed:
    mov     eax, [rdi]
    cmp     eax, "exta"
    je      .exta
    cmp     eax, "extb"
    je      .extb
    push    rdi
    cmp     dword [rdi], "134."         ;134.5
    jne     .parse
    cmp     word [rdi + 4], "5"
    jne     .parse
    mov     eax, 134
    jmp     .parsed
.parse:
    call    parse_uint
    jc      .bad
.parsed:
    pop     rdi
    mov     rsi, speeds
.next:
    cmp     dword [rsi], -1
    je      .none
    mov     ecx, [rsi]
    cmp     rax, rcx
    je      .found
    add     rsi, 8
    jmp     .next
.found:
    mov     eax, [rsi + 4]
    clc
    ret
.exta:
    mov     eax, 14
    jmp     .ext
.extb:
    mov     eax, 15
.ext:
    cmp     byte [rdi + 4], 0
    jne     .none
    clc
    ret
.bad:
    pop     rdi
.none:
    stc
    ret

set_input_speed:
    mov     rsi, input_speed
    jmp     set_speed
set_output_speed:
    mov     rsi, output_speed
set_speed:                              ;to rdi, and note it at rsi
    push    rsi
    push    rdi
    call    find_speed
    pop     rdi
    pop     rsi
    jc      .bad
    mov     [rsi], eax
    jmp     .code
.bad:
    mov     rbx, rdi
    mov     rsi, m_invalid
    jmp     bad_setting
.code:
    and     dword [termios + C_CFLAG], ~CBAUD
    or      [termios + C_CFLAG], eax
    mov     byte [changed], 1
    ret

set_line:
    call    number
    cmp     rax, 255
    ja      number.bad
    mov     [termios + C_LINE], al
    mov     byte [changed], 1
    ret

set_rows:
    push    0
    jmp     set_columns.size
set_columns:
    push    2
.size:
    call    number
    cmp     rax, 0xFFFF
    ja      number.bad
    cmp     byte [dry], 0
    jne     .dry
    push    rax
    call    get_size
    jns     .set
    cmp     rax, -EINVAL                ;it has none yet
    jne     fail
    mov     qword [winsize], 0
.set:
    pop     rax
    pop     rcx
    mov     [winsize + rcx], ax
    mov     eax, SYS_IOCTL
    mov     edi, [fd]
    mov     esi, TIOCSWINSZ
    mov     rdx, winsize
    syscall
    test    rax, rax
    js      fail
    ret
.dry:
    pop     rcx
    ret

; get_size: [winsize]. SF set and rax = -errno when that fails.
get_size:
    mov     eax, SYS_IOCTL
    mov     edi, [fd]
    mov     esi, TIOCGWINSZ
    mov     rdx, winsize
    syscall
    test    rax, rax
    ret

; the settings that stand for several others: ZF is clear with a "-"
evenp:
    jnz     no_parity
    mov     ecx, ~(CSIZE | PARODD)
    mov     edx, CS7 | PARENB
    jmp     set_control
oddp:
    jnz     no_parity
    mov     ecx, ~CSIZE
    mov     edx, CS7 | PARODD | PARENB
    jmp     set_control
no_parity:
    mov     ecx, ~(CSIZE | PARENB)
    mov     edx, CS8
set_control:
    and     [termios + C_CFLAG], ecx
    or      [termios + C_CFLAG], edx
    ret

nl:
    jnz     .off
    and     dword [termios + C_IFLAG], ~ICRNL
    and     dword [termios + C_OFLAG], ~ONLCR
    ret
.off:
    or      dword [termios + C_IFLAG], ICRNL
    and     dword [termios + C_IFLAG], ~(INLCR | IGNCR)
    or      dword [termios + C_OFLAG], ONLCR
    and     dword [termios + C_OFLAG], ~(OCRNL | ONLRET)
    ret

ek:
    mov     byte [termios + C_CC + VERASE], 127
    mov     byte [termios + C_CC + VKILL], 21
    ret

cooked:
    jnz     to_raw
to_cooked:
    or      dword [termios + C_IFLAG], COOKED_I
    or      dword [termios + C_OFLAG], OPOST
    or      dword [termios + C_LFLAG], ISIG | ICANON
    ret
raw:
    jnz     to_cooked
to_raw:
    mov     dword [termios + C_IFLAG], 0
    and     dword [termios + C_OFLAG], ~OPOST
    and     dword [termios + C_LFLAG], ~(ISIG | ICANON | XCASE)
    mov     byte [termios + C_CC + VMIN], 1
    mov     byte [termios + C_CC + VTIME], 0
    ret

litout:
    jnz     .off
    and     dword [termios + C_OFLAG], ~OPOST
    cmp     eax, eax
    jmp     pass8
.off:
    or      dword [termios + C_OFLAG], OPOST
pass8:
    jnz     .off
    and     dword [termios + C_IFLAG], ~ISTRIP
    jmp     no_parity
.off:
    or      dword [termios + C_IFLAG], ISTRIP
    mov     ecx, ~CSIZE
    mov     edx, CS7 | PARENB
    jmp     set_control

cbreak:
    jnz     .off
    and     dword [termios + C_LFLAG], ~ICANON
    ret
.off:
    or      dword [termios + C_LFLAG], ICANON
    ret

decctlq:
    jnz     .off
    and     dword [termios + C_IFLAG], ~IXANY
    ret
.off:
    or      dword [termios + C_IFLAG], IXANY
    ret

tabs:
    jnz     .off
    and     dword [termios + C_OFLAG], ~TABDLY
    ret
.off:
    or      dword [termios + C_OFLAG], TABDLY
    ret

lcase:
    jnz     .off
    or      dword [termios + C_LFLAG], XCASE
    or      dword [termios + C_IFLAG], IUCLC
    or      dword [termios + C_OFLAG], OLCUC
    ret
.off:
    and     dword [termios + C_LFLAG], ~XCASE
    and     dword [termios + C_IFLAG], ~IUCLC
    and     dword [termios + C_OFLAG], ~OLCUC
    ret

dec_modes:
    mov     byte [termios + C_CC + VINTR], 3
    call    ek
    and     dword [termios + C_IFLAG], ~IXANY
crt:
    or      dword [termios + C_LFLAG], CRT_L
    ret

sane:
    mov     rdx, controls
.control:
    movzx   ecx, byte [rdx]
    cmp     cl, -1
    je      .flags
    mov     al, [rdx + 1]
    mov     [termios + C_CC + rcx], al
    lea     rsi, [rdx + 2]
    call    skip_name
    mov     rdx, rsi
    jmp     .control
.flags:
    mov     rdx, modes
.flag:
    cmp     rdx, modes_end
    je      .out
    test    byte [rdx + M_FLAGS], F_SET
    jz      .clear
    call    set_flag
    jmp     .next
.clear:
    test    byte [rdx + M_FLAGS], F_CLEAR
    jz      .next
    movzx   ecx, byte [rdx + M_FIELD]
    mov     eax, [rdx + M_BITS]
    or      eax, [rdx + M_MASK]
    not     eax
    and     [termios + rcx], eax
.next:
    lea     rsi, [rdx + M_NAME]
    call    skip_name
    mov     rdx, rsi
    jmp     .flag
.out:
    ret

; restore: the settings rsi that -g printed. CF set, with nothing changed,
; when it is something else.
restore:
    push    rbx
    xor     ebx, ebx                    ;number of the field
    mov     r8, rsi
.check:                                 ;look first, then do it
    mov     rsi, r8
    xor     r9d, r9d
.field:
    xor     eax, eax
    xor     r10d, r10d                  ;digits
.digit:
    movzx   ecx, byte [rsi]
    call    hex_digit
    cmp     ecx, 15
    ja      .end
    inc     rsi
    inc     r10d
    cmp     r10d, 8
    ja      .bad
    shl     eax, 4
    or      eax, ecx
    jmp     .digit
.end:
    test    r10d, r10d
    jz      .bad
    cmp     r9d, 4
    jb      .store_flags
    cmp     eax, 255
    ja      .bad
    cmp     r9d, 4 + NCCS
    jae     .stored
    test    ebx, ebx
    jz      .stored
    mov     [termios + C_CC + r9 - 4], al
    jmp     .stored
.store_flags:
    test    ebx, ebx
    jz      .stored
    mov     [termios + r9*4], eax
.stored:
    inc     r9d
    mov     al, [rsi]
    inc     rsi
    cmp     r9d, 4 + SAVED_CCS
    je      .last
    cmp     al, ':'
    je      .field
    jmp     .bad
.last:
    test    al, al
    jnz     .bad
    inc     ebx
    cmp     ebx, 2
    jb      .check
    pop     rbx
    clc
    ret
.bad:
    pop     rbx
    stc
    ret

; ---------------------------------------------------------------------------
; Showing
; ---------------------------------------------------------------------------
print_saved:
    push    rbx
    xor     ebx, ebx
.flags:
    mov     eax, [termios + rbx*4]
    call    out_hex
    mov     al, ':'
    call    out_byte
    inc     ebx
    cmp     ebx, 4
    jb      .flags
    xor     ebx, ebx
.control:
    xor     eax, eax
    cmp     ebx, NCCS
    jae     .print
    mov     al, [termios + C_CC + rbx]
.print:
    call    out_hex
    inc     ebx
    mov     al, ':'
    cmp     ebx, SAVED_CCS
    jb      .separator
    mov     al, 10
.separator:
    call    out_byte
    cmp     ebx, SAVED_CCS
    jb      .control
    pop     rbx
    ret

out_hex:                                ;eax
    push    rbx
    mov     ebx, eax
    shr     eax, 4
    jz      .digit
    call    out_hex
.digit:
    mov     eax, ebx
    and     eax, 15
    cmp     al, 10
    jb      .decimal
    add     al, 'a' - '0' - 10
.decimal:
    add     al, '0'
    pop     rbx
    jmp     out_byte

print_size:
    cmp     byte [dry], 0
    jne     find_columns.out
    call    get_size
    js      fail
    movzx   eax, word [winsize]
    call    out_uint
    mov     al, ' '
    call    out_byte
    movzx   eax, word [winsize + 2]
    call    out_uint
    mov     al, 10
    jmp     out_byte

print_speed:
    cmp     byte [dry], 0
    jne     find_columns.out
    call    speed_of
    call    out_uint
    mov     al, 10
    jmp     out_byte

; speed_of: rax = the speed
speed_of:
    mov     ecx, [termios + C_CFLAG]
    and     ecx, CBAUD
    mov     rsi, speeds
.next:
    cmp     dword [rsi], -1
    je      .none
    cmp     ecx, [rsi + 4]
    je      .found
    add     rsi, 8
    jmp     .next
.found:
    mov     eax, [rsi]
    ret
.none:
    xor     eax, eax
    ret

; find_columns: how many there are for the text
find_columns:
    mov     eax, SYS_IOCTL
    mov     edi, STDOUT_FILENO
    mov     esi, TIOCGWINSZ
    mov     rdx, winsize
    syscall
    test    rax, rax
    js      .variable
    movzx   eax, word [winsize + 2]
    test    eax, eax
    jnz     .set
.variable:
    mov     rdi, s_columns
    mov     rsi, [opt_envp]
    call    __find_env
    test    rax, rax
    jz      .default
    mov     rdi, rax
    call    parse_uint
    jc      .default
    test    rax, rax
    jnz     .set
.default:
    mov     eax, 80
.set:
    mov     [columns], rax
.out:
    ret

; add_byte, add_str, add_uint: append to [piece]
add_byte:
    mov     rcx, [piece_len]
    mov     [piece + rcx], al
    inc     qword [piece_len]
    ret
add_str:
    lodsb
    test    al, al
    jz      .out
    call    add_byte
    jmp     add_str
.out:
    ret
add_uint:
    call    fmt_uint
    mov     rcx, rdx
    mov     rdi, [piece_len]
    add     [piece_len], rdx
    add     rdi, piece
    rep     movsb
    ret

; put_piece: print [piece], on the next line when it does not fit on this one
put_piece:
    mov     rax, [column]
    test    rax, rax
    jz      .print
    add     rax, [piece_len]
    cmp     rax, [columns]
    jge     .new_line
    mov     al, ' '
    call    out_byte
    inc     qword [column]
    jmp     .print
.new_line:
    call    end_line
.print:
    mov     rdx, [piece_len]
    add     [column], rdx
    mov     rsi, piece
    mov     qword [piece_len], 0
    jmp     out_buf

end_line:
    mov     qword [column], 0
    mov     al, 10
    jmp     out_byte

; show: all settings with -a, or just what differs from those of sane
show:
    push    rbx
    push    r12
    push    r13
    mov     rsi, .speed
    call    add_str
    call    speed_of
    call    add_uint
    mov     rsi, .baud
    call    add_str
    call    put_piece
    cmp     byte [style], 0
    je      .line
    call    get_size
    js      .line
    mov     rsi, .rows
    call    add_str
    movzx   eax, word [winsize]
    call    .value
    mov     rsi, .cols
    call    add_str
    movzx   eax, word [winsize + 2]
    call    .value
.line:
    mov     rsi, .line_text
    call    add_str
    movzx   eax, byte [termios + C_LINE]
    call    .value
    call    end_line

    mov     rbx, controls
    xor     r13d, r13d                  ;1 when something was printed
.control:
    cmp     rbx, controls_hidden
    je      .timing
    movzx   ecx, byte [rbx]
    mov     r12b, [termios + C_CC + rcx]
    lea     rsi, [rbx + 2]
    cmp     byte [style], 0
    jne     .print_control
    cmp     r12b, [rbx + 1]
    je      .next_control
.print_control:
    inc     r13d
    call    add_str
    mov     rsi, .equals
    call    add_str
    movzx   eax, r12b
    call    add_visible
    mov     al, ';'
    call    add_byte
    call    put_piece
.next_control:
    lea     rsi, [rbx + 2]
    call    skip_name
    mov     rbx, rsi
    jmp     .control
.timing:
    cmp     byte [style], 0
    jne     .print_timing
    test    dword [termios + C_LFLAG], ICANON
    jnz     .controls_end
.print_timing:
    inc     r13d
    mov     rsi, .min
    call    add_str
    movzx   eax, byte [termios + C_CC + VMIN]
    call    add_uint
    mov     rsi, .time
    call    add_str
    movzx   eax, byte [termios + C_CC + VTIME]
    call    .value
.controls_end:
    test    r13d, r13d
    jz      .flags
    call    end_line

.flags:
    mov     rbx, modes
    mov     r12d, C_CFLAG               ;the field; a new line for each
    xor     r13d, r13d
.flag:
    cmp     rbx, modes_end
    je      .flags_end
    test    byte [rbx + M_FLAGS], F_HIDDEN
    jnz     .next_flag
    movzx   ecx, byte [rbx + M_FIELD]
    cmp     ecx, r12d
    je      .same_field
    mov     r12d, ecx
    test    r13d, r13d
    jz      .same_field
    call    end_line
    xor     r13d, r13d
.same_field:
    mov     eax, [termios + r12]
    mov     edx, [rbx + M_BITS]
    mov     ecx, [rbx + M_MASK]
    test    ecx, ecx
    cmovz   ecx, edx
    and     eax, ecx
    mov     cl, [rbx + M_FLAGS]
    cmp     eax, edx
    jne     .is_off
    cmp     byte [style], 0
    jne     .print_flag
    test    cl, F_CLEAR
    jz      .next_flag
    jmp     .print_flag
.is_off:
    test    cl, F_REVERSE
    jz      .next_flag
    cmp     byte [style], 0
    jne     .print_off
    test    cl, F_SET
    jz      .next_flag
.print_off:
    mov     al, '-'
    call    add_byte
.print_flag:
    inc     r13d
    lea     rsi, [rbx + M_NAME]
    call    add_str
    call    put_piece
.next_flag:
    lea     rsi, [rbx + M_NAME]
    call    skip_name
    mov     rbx, rsi
    jmp     .flag
.flags_end:
    test    r13d, r13d
    jz      .out
    call    end_line
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret
.value:
    call    add_uint
    mov     al, ';'
    call    add_byte
    jmp     put_piece
.speed:
    db "speed ", 0
.baud:
    db " baud;", 0
.rows:
    db "rows ", 0
.cols:
    db "columns ", 0
.line_text:
    db "line = ", 0
.equals:
    db " = ", 0
.min:
    db "min = ", 0
.time:
    db "; time = ", 0

; add_visible: append the character al like ^C or M-^C
add_visible:
    test    al, al
    jnz     .some
    mov     rsi, s_undef
    jmp     add_str
.some:
    push    rax
    test    al, al
    jns     .low
    mov     al, 'M'
    call    add_byte
    mov     al, '-'
    call    add_byte
.low:
    pop     rax
    and     al, 0x7F
    cmp     al, 32
    jb      .control
    cmp     al, 127
    jne     add_byte
.control:
    push    rax
    mov     al, '^'
    call    add_byte
    pop     rax
    xor     al, 0x40
    jmp     add_byte
