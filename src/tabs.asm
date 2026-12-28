; src/tabs.asm -- tabs(1): set the tab stops of the terminal.
; Usage: tabs [-T TYPE] [-N | -a | -a2 | -c | -c2 | -c3 | -f | -p | -s | -u]
;        tabs [-T TYPE] LIST...
;   -N    a stop every N columns, 8 by default; -0 only clears the old ones
;   -a    and so on, for assembler, COBOL, FORTRAN, PL/I, SNOBOL and UNIVAC
;         assembler
;   LIST  columns, counted from 1, with commas or blanks in between. +N is N
;         after the one before.
;   -T    ignored: all terminals are taken to understand the ANSI sequences
;
; Stops are set up to the width of the terminal, or $COLUMNS, or 80.

    %include "include/sysdefs.inc"

    %define PROG "tabs"

    %include "include/util.inc"

    %define SYS_IOCTL_ID 16
    %define TIOCGWINSZ 0x5413

section .bss
    winsz       resw 4
    list        resq 1                  ;a preset

section .rodata
presets:
    db "a", 0, "1,10,16,36,72", 0
    db "a2", 0, "1,10,16,40,72", 0
    db "c", 0, "1,8,12,16,20,55", 0
    db "c2", 0, "1,6,10,14,49", 0
    db "c3", 0, "1,6,10,14,18,22,26,30,34,38,42,46,50,54,58,62,67", 0
    db "f", 0, "1,7,11,15,19,23", 0
    db "p", 0, "1,5,9,13,17,21,25,29,33,37,41,45,49,53,57,61", 0
    db "s", 0, "1,10,55", 0
    db "u", 0, "1,12,20,44", 0
    db 0
    clear       db 27, "[3g", 13, 0
    stop        db 27, "H", 0
    columns     db "COLUMNS=", 0

section .text
global _start

; rbx = next argument, r12 = width, r13 = distance, r14 = column, r15 = the
; stop before
_start:
    args_init
    mov     r13d, 8
    mov     rbx, [opt_argv]
    add     rbx, 8
.argument:
    mov     rdi, [rbx]
    test    rdi, rdi
    jz      .parsed
    cmp     byte [rdi], '-'
    jne     .parsed
    add     rbx, 8
    inc     rdi
    cmp     word [rdi], '-'             ;and the end: "--"
    je      .parsed
    cmp     byte [rdi], 'T'
    jne     .notype
    cmp     byte [rdi + 1], 0
    jne     .argument
    cmp     qword [rbx], 0
    je      .usage
    add     rbx, 8
    jmp     .argument
.notype:
    movzx   eax, byte [rdi]
    sub     eax, '0'
    cmp     eax, 9
    ja      .preset
    call    parse_uint
    jc      .invalid
    mov     r13, rax
    mov     qword [list], 0
    jmp     .argument
.preset:
    mov     rsi, presets
.compare:
    cmp     byte [rsi], 0
    je      .usage
    push    rdi
    push    rsi
    call    streq
    pop     rsi
    pop     rdi
    pushf
    call    skip_string
    popf
    je      .chosen
    call    skip_string
    jmp     .compare
.chosen:
    mov     [list], rsi
    jmp     .argument

.parsed:
    call    get_width
    mov     r12, rax
    mov     rax, [rbx]                  ;check all of a list first
    or      rax, [list]
    jz      .repeat
    push    rbx
    xor     ebp, ebp                    ;only look
    call    set_list
    pop     rbx
    mov     rsi, clear
    call    out_str
    mov     ebp, 1
    call    set_list
    jmp     .done
.repeat:
    mov     rsi, clear
    call    out_str
    test    r13, r13
    jz      .cleared
    mov     r14d, 1
    mov     r15d, 1
.next:
    mov     rax, r15
    call    set_stop
    add     r15, r13
    cmp     r15, r12
    jbe     .next
.done:
    mov     al, 13
    call    out_byte
.cleared:
    finish  0
.invalid:
    die     1, "invalid tab stop"
.usage:
    usage   1, "tabs [-T TYPE] [-N | -a | -c | -f | -p | -s | -u | LIST...]"

; set_list: go through the list, and set the stops if ebp is 1
set_list:
    mov     r14d, 1
    xor     r15d, r15d
    mov     rsi, [list]
    test    rsi, rsi
    jz      .argument
    cmp     qword [rbx], 0              ;not both
    jne     _start.usage
    jmp     .number
.argument:
    mov     rsi, [rbx]
    test    rsi, rsi
    jz      .out
    add     rbx, 8
.number:
    lodsb
    cmp     al, ','
    je      .number
    cmp     al, ' '
    je      .number
    xor     edi, edi
    test    al, al
    jz      .argument
    cmp     al, '+'
    jne     .digits
    mov     rdi, r15
    lodsb
.digits:
    movzx   eax, al
    sub     eax, '0'
    cmp     eax, 9
    ja      _start.invalid
    xor     ecx, ecx
.digit:
    lea     ecx, [rcx + rcx*4]
    lea     ecx, [rax + rcx*2]
    cmp     ecx, 1000000
    ja      _start.invalid
    movzx   eax, byte [rsi]
    sub     eax, '0'
    cmp     eax, 9
    ja      .end
    inc     rsi
    jmp     .digit
.end:
    add     rcx, rdi
    cmp     rcx, r15                    ;they have to increase
    jbe     _start.invalid
    mov     r15, rcx
    test    ebp, ebp
    jz      .number
    mov     rax, r15
    push    rsi
    call    set_stop
    pop     rsi
    jmp     .number
.out:
    ret

; set_stop: move from column r14 to rax and set a stop there, if it exists
set_stop:
    cmp     rax, r12
    ja      .out
    push    rax
.move:
    cmp     r14, [rsp]
    jae     .there
    mov     al, ' '
    call    out_byte
    inc     r14
    jmp     .move
.there:
    pop     rax
    mov     rsi, stop
    jmp     out_str
.out:
    ret

; skip_string: rsi -> after the end of the string there
skip_string:
    inc     rsi
    cmp     byte [rsi - 1], 0
    jne     skip_string
    ret

; get_width: the number of columns -> rax
get_width:
    mov     eax, SYS_IOCTL_ID
    mov     edi, STDOUT_FILENO
    mov     esi, TIOCGWINSZ
    mov     rdx, winsz
    syscall
    test    rax, rax
    js      .variable
    movzx   eax, word [winsz + 2]
    test    eax, eax
    jnz     .out
.variable:
    mov     rdx, [opt_envp]
.next:
    mov     rdi, [rdx]
    add     rdx, 8
    test    rdi, rdi
    jz      .default
    mov     rcx, [columns]
    cmp     rcx, [rdi]
    jne     .next
    add     rdi, 8
    call    parse_uint
    jc      .default
    lea     rcx, [rax - 1]
    cmp     rcx, 100000
    jb      .out
.default:
    mov     eax, 80
.out:
    ret
