; src/shuf.asm -- shuf(1): print lines in random order.
; Usage: shuf [-rz] [-n COUNT] [-o OUT] [FILE | -e ARG... | -i LOW-HIGH]
;   -e  shuffle the arguments, -i the numbers from LOW to HIGH
;   -n  print at most COUNT lines
;   -r  choose every line anew, so that they can repeat; endless without -n
;   -o  write to OUT, which may be the file read
;   -z  lines end in NUL instead of newline
;
; Every order is equally likely: numbers come from getrandom(2), and those
; that would favour some lines are drawn again.

    %include "include/sysdefs.inc"

    %define PROG "shuf"

    %include "include/util.inc"

    %define SYS_GETRANDOM 318
    %define RANDOM_WORDS 512

section .bss
    random      resq RANDOM_WORDS
    random_left resq 1
    items       resq 1                  ;pointers to the lines, 0 with -i
    count       resq 1
    low         resq 1
    limit       resq 1
    output      resq 1
    opt_e       resb 1
    opt_i       resb 1
    opt_r       resb 1

section .data
    delim       db 10

section .rodata
    optstring   db "ei:n:o:rz", 0
    dash        db "-", 0

section .text
global _start

_start:
    args_init
    mov     qword [limit], -1
.options:
    mov     rdi, optstring
    call    getopt
    test    al, al
    jz      .parsed
    mov     rdi, [opt_arg]
    cmp     al, 'e'
    je      .echo
    cmp     al, 'i'
    je      .range
    cmp     al, 'n'
    je      .limit
    cmp     al, 'o'
    je      .output
    cmp     al, 'r'
    je      .repeat
    cmp     al, 'z'
    jne     .usage
    mov     byte [delim], 0
    jmp     .options
.echo:
    mov     byte [opt_e], 1
    jmp     .options
.output:
    mov     [output], rdi
    jmp     .options
.repeat:
    mov     byte [opt_r], 1
    jmp     .options
.limit:
    call    parse_uint
    jc      .badcount
    cmp     rax, [limit]                ;the least of several
    jae     .options
    mov     [limit], rax
    jmp     .options
.range:
    mov     byte [opt_i], 1
    call    number
    jc      .badrange
    mov     [low], rax
    cmp     byte [rdi], '-'
    jne     .badrange
    inc     rdi
    call    number
    jc      .badrange
    cmp     byte [rdi], 0
    jne     .badrange
    inc     rax
    sub     rax, [low]
    jb      .badrange
    mov     [count], rax
    jmp     .options

.parsed:
    cmp     byte [opt_i], 0
    jne     .numbers
    cmp     byte [opt_e], 0
    jne     .arguments
    call    next_arg
    test    rax, rax
    jnz     .named
    mov     rax, dash
.named:
    mov     r12, rax
    call    next_arg
    test    rax, rax
    jnz     .usage
    mov     rdi, r12
    call    open_in
    jc      .failed
    mov     rbx, rax
    mov     rdi, rax
    call    slurp
    push    rdx
    mov     rdi, rbx
    call    close_in
    pop     rdx
    mov     rax, [slurp_err]
    test    rax, rax
    js      .unreadable
    call    split_lines
    jmp     .loaded
.numbers:
    call    next_arg
    test    rax, rax
    jnz     .usage
    cmp     byte [opt_e], 0
    jne     .usage
    jmp     .loaded
.arguments:
    mov     rax, [opt_idx]
    mov     rcx, [opt_argc]
    sub     rcx, rax
    mov     [count], rcx
    mov     rdx, [opt_argv]
    lea     rax, [rdx + rax*8]
    mov     [items], rax

.loaded:
    cmp     qword [output], 0
    je      .print
    mov     eax, SYS_OPEN
    mov     rdi, [output]
    mov     esi, O_WRONLY | O_CREAT | O_TRUNC
    mov     edx, 0o666
    syscall
    test    rax, rax
    js      .no_output
    mov     rdi, rax
    mov     eax, SYS_DUP2
    mov     esi, STDOUT_FILENO
    syscall
.print:
    mov     r13, [count]
    mov     r14, [limit]
    test    r14, r14
    jz      .done
    cmp     byte [opt_r], 0
    jne     .repeated
    cmp     r14, r13
    cmova   r14, r13
    test    r14, r14
    jz      .done
    mov     rax, r13                    ;[r15 + i*8] is i XOR the item in slot
    shr     rax, 60                     ;i, so the table starts out in order,
    jnz     .huge                       ;and pages never used take no memory
    lea     rdi, [r13*8]
    call    xalloc
    mov     r15, rax
    xor     r12d, r12d                  ;the first slot not printed yet
.pick:
    mov     rdi, r13
    sub     rdi, r12
    call    below
    add     rax, r12
    mov     rdi, rax
    xor     rdi, [r15 + rax*8]
    mov     rcx, r12                    ;its item moves to the chosen slot
    xor     rcx, [r15 + r12*8]
    xor     rcx, rax
    mov     [r15 + rax*8], rcx
    call    show
    inc     r12
    cmp     r12, r14
    jb      .pick
.done:
    finish  0
.repeated:
    test    r13, r13
    jz      .nothing
.again:
    mov     rdi, r13
    call    below
    mov     rdi, rax
    call    show
    cmp     qword [limit], -1
    je      .again
    dec     r14
    jnz     .again
    jmp     .done
.nothing:
    die     1, "no lines to repeat"
.huge:
    die     1, "range too large"
.unreadable:
    mov     rdi, r12
    call    warn_errno
.failed:
    finish  1
.no_output:
    mov     rdi, [output]
    call    warn_errno
    finish  1
.badcount:
    die     1, "invalid line count"
.badrange:
    die     1, "invalid input range"
.usage:
    usage   1, "shuf [-rz] [-n COUNT] [-o OUT] [FILE | -e ARG... | -i LOW-HIGH]"

; number: the digits at rdi -> rax, rdi past them. CF set when there are none
; or the number does not fit.
number:
    xor     eax, eax
    mov     rsi, rdi
.digit:
    movzx   ecx, byte [rdi]
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .end
    mov     r8d, 10
    mul     r8
    jc      .out
    add     rax, rcx
    jc      .out
    inc     rdi
    jmp     .digit
.end:
    cmp     rsi, rdi                    ;CF set when it moved
    cmc
.out:
    ret

; split_lines: set [items] and [count] from the text at [slurp_ptr], rdx bytes
split_lines:
    push    rbx
    mov     rbx, [slurp_ptr]
    test    rdx, rdx
    jz      .out
    mov     al, [delim]
    cmp     [rbx + rdx - 1], al
    je      .ended
    mov     [rbx + rdx], al
    inc     rdx
.ended:
    push    rdx
    mov     rdi, rbx
    mov     rcx, rdx
    xor     edx, edx
.count:
    repne   scasb
    jne     .counted
    inc     rdx
    test    rcx, rcx
    jnz     .count
.counted:
    mov     [count], rdx
    lea     rdi, [rdx*8]
    call    xalloc
    mov     [items], rax
    mov     rsi, rax
    pop     rcx
    mov     rdi, rbx
    mov     al, [delim]
.line:
    mov     [rsi], rdi
    add     rsi, 8
    repne   scasb
    test    rcx, rcx
    jnz     .line
.out:
    pop     rbx
    ret

; show: print item number rdi
show:
    push    rbx
    cmp     byte [opt_i], 0
    jne     .number
    mov     rax, [items]
    mov     rbx, [rax + rdi*8]
    cmp     byte [opt_e], 0
    jne     .argument
    mov     rdi, rbx
    mov     al, [delim]
    or      rcx, -1
    repne   scasb
    mov     rdx, rdi
    sub     rdx, rbx
    mov     rsi, rbx
    call    out_buf
    pop     rbx
    ret
.argument:
    mov     rsi, rbx
    call    out_str
    jmp     .end
.number:
    mov     rax, rdi
    add     rax, [low]
    call    out_uint
.end:
    mov     al, [delim]
    call    out_byte
    pop     rbx
    ret

; below: rax = a random number less than rdi
below:
    push    rbx
    mov     rbx, rdi
.draw:
    mov     rcx, [random_left]
    test    rcx, rcx
    jnz     .have
    mov     eax, SYS_GETRANDOM
    mov     rdi, random
    mov     esi, RANDOM_WORDS * 8
    xor     edx, edx
    syscall
    cmp     rax, -EINTR
    je      .draw
    mov     ecx, eax
    shr     ecx, 3
    test    rax, rax
    jle     .failed
.have:
    dec     rcx
    mov     [random_left], rcx
    mov     rax, [random + rcx*8]
    mul     rbx                         ;the high half is below rbx...
    cmp     rax, rbx
    jae     .fair
    mov     rcx, rax                    ;...evenly, once the low half is at
    mov     rax, rbx                    ;least 2^64 mod rbx
    neg     rax
    push    rdx
    xor     edx, edx
    div     rbx
    cmp     rcx, rdx
    pop     rdx
    jb      .draw
.fair:
    mov     rax, rdx
    pop     rbx
    ret
.failed:
    die     1, "cannot get random numbers"
