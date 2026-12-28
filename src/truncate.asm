; src/truncate.asm -- truncate(1): set the size of files.
; Usage: truncate [-c] {-s SIZE | -r REFERENCE [-s SIZE]} FILE...
;   -s  the size, such as 100, 4K or 1MB. After a "+" or "-" it is added to or
;       taken from the current size; "<" is at most, ">" at least, "/" rounded
;       down to a multiple, "%" rounded up.
;   -r  start from the size of REFERENCE instead of the current one
;   -c  do not create files

    %include "include/sysdefs.inc"

    %define PROG "truncate"

    %include "include/util.inc"
    %include "include/permute.inc"
    %include "include/size.inc"

    %define SYS_FSTAT 5
    %define EFBIG 27
    %define O_NONBLOCK 0x800
    %define ST_SIZE 48

section .bss
    statbuf     resb 160
    size        resq 1
    reference   resq 1                  ;size of the -r file
    modifier    resb 1
    have_size   resb 1
    have_ref    resb 1
    opt_c       resb 1
    status      resb 1

section .rodata
    optstring   db "cr:s:", 0
    modifiers   db "+-<>/%", 0

section .text
global _start

_start:
    args_init
.options:
    mov     rdi, optstring
    call    getopt_any
    test    al, al
    jz      .parsed
    mov     rdi, [opt_arg]
    cmp     al, 'c'
    je      .no_create
    cmp     al, 'r'
    je      .reference
    cmp     al, 's'
    jne     .usage
    mov     byte [have_size], 1
    mov     byte [modifier], 0
    mov     rcx, modifiers
.modifier:
    mov     al, [rcx]
    test    al, al
    jz      .number
    inc     rcx
    cmp     al, [rdi]
    jne     .modifier
    mov     [modifier], al
    inc     rdi
.number:
    call    parse_size
    jc      .badsize
    mov     [size], rax
    cmp     byte [modifier], '/'
    je      .divisor
    cmp     byte [modifier], '%'
    jne     .options
.divisor:
    test    rax, rax
    jz      .badsize
    jmp     .options
.no_create:
    mov     byte [opt_c], 1
    jmp     .options
.reference:
    mov     rbx, rdi
    mov     eax, SYS_STAT
    mov     rsi, statbuf
    syscall
    test    rax, rax
    js      .badref
    mov     rax, [statbuf + ST_SIZE]
    mov     [reference], rax
    mov     byte [have_ref], 1
    jmp     .options

.parsed:
    mov     al, [have_size]
    or      al, [have_ref]
    jz      .usage
    cmp     byte [have_ref], 0          ;-r with a plain size makes no sense
    je      .operands
    cmp     byte [have_size], 0
    je      .operands
    cmp     byte [modifier], 0
    je      .conflict
.operands:
    call    next_arg
    test    rax, rax
    jz      .usage
.file:
    mov     r12, rax
    mov     eax, SYS_OPEN
    mov     rdi, r12
    mov     esi, O_WRONLY | O_CREAT | O_NONBLOCK
    cmp     byte [opt_c], 0
    je      .open
    mov     esi, O_WRONLY | O_NONBLOCK
.open:
    mov     edx, 0o666
    syscall
    test    rax, rax
    js      .no_open
    mov     r13, rax
    mov     rdi, rax
    mov     eax, SYS_FSTAT
    mov     rsi, statbuf
    syscall
    mov     rbx, [statbuf + ST_SIZE]    ;size to start from
    cmp     byte [have_ref], 0
    je      .resize
    mov     rbx, [reference]
.resize:
    call    new_size
    jc      .failed
    mov     rsi, rax
    mov     eax, SYS_FTRUNCATE
    mov     rdi, r13
    syscall
    test    rax, rax
    jns     .close
.failed:
    mov     rdi, r12
    call    warn_errno
    mov     byte [status], 1
.close:
    mov     rdi, r13
    call    close_in
    jmp     .next
.no_open:
    cmp     byte [opt_c], 0
    je      .report
    cmp     rax, -ENOENT                ;-c skips missing files quietly
    je      .next
.report:
    mov     rdi, r12
    call    warn_errno
    mov     byte [status], 1
.next:
    call    next_arg
    test    rax, rax
    jnz     .file
    movzx   edi, byte [status]
    jmp     finish_rdi
.badsize:
    die     1, "invalid size"
.badref:
    mov     rdi, rbx
    call    warn_errno
    finish  1
.conflict:
    die     1, "with -r, the size has to be relative"
.usage:
    usage   1, "truncate [-c] {-s SIZE | -r REFERENCE} FILE..."

; new_size: rbx = size to start from -> rax. CF set and rax = -EFBIG when the
; result is too large.
new_size:
    mov     rax, rbx
    cmp     byte [have_size], 0
    je      .ok
    mov     rcx, [size]
    mov     dl, [modifier]
    cmp     dl, '+'
    je      .add
    cmp     dl, '-'
    je      .sub
    cmp     dl, '<'
    je      .atmost
    cmp     dl, '>'
    je      .atleast
    cmp     dl, '/'
    je      .down
    cmp     dl, '%'
    je      .up
    mov     rax, rcx
.ok:
    clc
    ret
.add:
    add     rax, rcx
    jo      .big
    clc
    ret
.sub:
    xor     edx, edx
    sub     rax, rcx
    cmovs   rax, rdx
    clc
    ret
.atmost:
    cmp     rax, rcx
    cmova   rax, rcx
    clc
    ret
.atleast:
    cmp     rax, rcx
    cmovb   rax, rcx
    clc
    ret
.down:
    xor     edx, edx
    div     rcx
    mul     rcx
    clc
    ret
.up:
    xor     edx, edx
    div     rcx
    test    rdx, rdx
    jz      .ok_up
    inc     rax
.ok_up:
    mul     rcx
    jo      .big
    test    rax, rax
    js      .big
    clc
    ret
.big:
    mov     rax, -EFBIG
    stc
    ret
