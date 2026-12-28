; src/unexpand.asm -- unexpand(1): convert blanks to tabs.
; Usage: unexpand [-a] [-t N | -t N1,N2,...] [FILE...]
;   -a  convert every run of two or more blanks before a tab stop, not only
;       the ones at the start of a line
;   -t  set the tab stops (default every 8 columns); implies -a

    %include "include/sysdefs.inc"

    %define PROG "unexpand"

    %include "include/util.inc"
    %include "include/tabstops.inc"

    %define BUFFER_SIZE 65536

section .bss
    buffer      resb BUFFER_SIZE
    opt_a       resb 1

section .rodata
    optstring   db "at:", 0
    dash        db "-", 0

section .text
global _start

; r12 = column, r13 = column where the pending blanks start (all of them have
; been read but not written), r14 = bytes left in the buffer, r15 = cursor,
; rbx = fd, bpl = still converting on this line
_start:
    args_init
.options:
    mov     rdi, optstring
    call    getopt
    test    al, al
    jz      .parsed
    cmp     al, 'a'
    je      .all
    cmp     al, 't'
    jne     .usage
    mov     rdi, [opt_arg]
    call    add_stops
    jc      .badstop
.all:
    mov     byte [opt_a], 1
    jmp     .options
.parsed:
    xor     r12d, r12d
    xor     r13d, r13d
    mov     ebp, 1
    push    0                           ;exit status
    call    next_arg
    test    rax, rax
    jnz     .file
    mov     rax, dash
.file:
    push    rax
    mov     rdi, rax
    call    open_in
    jc      .failed
    mov     rbx, rax
.read:
    xor     eax, eax
    mov     rdi, rbx
    mov     rsi, buffer
    mov     edx, BUFFER_SIZE
    syscall
    test    rax, rax
    jz      .eof
    js      .unreadable
    mov     r14, rax
    mov     r15, buffer
.byte:
    movzx   eax, byte [r15]
    inc     r15
    cmp     al, 10
    je      .newline
    test    ebp, ebp
    jz      .raw
    cmp     al, ' '
    je      .space
    cmp     al, 9
    je      .tab
    push    rax
    call    flush_blanks
    pop     rax
    cmp     al, 8
    je      .backspace
    call    out_byte
    inc     r12
.moved:
    mov     r13, r12
    movzx   ebp, byte [opt_a]           ;without -a, only leading blanks
    jmp     .next
.backspace:
    call    out_byte
    test    r12, r12
    jz      .moved
    dec     r12
    jmp     .moved
.space:
    inc     r12
    jmp     .next
.tab:
    mov     rax, r12
    call    next_stop
    jc      .past_stops
    mov     r12, rax
    mov     byte [tab_seen], 1
    jmp     .next
.past_stops:                            ;no stop left: from here on, as is
    call    flush_blanks
    mov     r13, r12
    xor     ebp, ebp
    mov     al, 9
.raw:
    call    out_byte
    jmp     .next
.newline:
    call    flush_blanks
    mov     al, 10
    call    out_byte
    xor     r12d, r12d
    xor     r13d, r13d
    mov     ebp, 1
.next:
    dec     r14
    jnz     .byte
    jmp     .read
.unreadable:
    mov     rdi, [rsp]
    call    warn_errno
    mov     qword [rsp + 8], 1
.eof:
    mov     rdi, rbx
    call    close_in
    pop     rax
    jmp     .following
.failed:
    pop     rax
    mov     qword [rsp], 1
.following:
    call    next_arg
    test    rax, rax
    jnz     .file
    call    flush_blanks
    pop     rdi
    jmp     finish_rdi
.badstop:
    die     1, "invalid tab stops"
.usage:
    usage   1, "unexpand [-a] [-t STOPS] [FILE...]"

; flush_blanks: write the blanks between columns r13 and r12, as tabs where
; they reach a stop. A lone space stays a space.
flush_blanks:
    push    r14
    push    r15
    mov     r14, r13
    cmp     r14, r12
    jae     .out
.stop:
    mov     rax, r14
    call    next_stop
    jc      .spaces
    cmp     rax, r12
    ja      .spaces
    mov     r15, rax
    sub     rax, r14
    cmp     rax, 1
    jne     .tab
    cmp     byte [tab_seen], 0
    jne     .tab
    cmp     r15, r12
    jne     .tab
    cmp     r14, r13
    jne     .tab
    mov     al, ' '
    jmp     .put
.tab:
    mov     al, 9
.put:
    call    out_byte
    mov     r14, r15
    cmp     r14, r12
    jb      .stop
    jmp     .out
.spaces:
    cmp     r14, r12
    jae     .out
    mov     al, ' '
    call    out_byte
    inc     r14
    jmp     .spaces
.out:
    mov     byte [tab_seen], 0
    mov     r13, r12
    pop     r15
    pop     r14
    ret

section .bss
    tab_seen    resb 1                  ;the pending blanks include a tab
