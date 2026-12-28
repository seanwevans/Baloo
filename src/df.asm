; src/df.asm -- df(1): show how much space is left on file systems.
; Usage: df [-akP] [FILE...]
;   -a  include file systems without any space, like /proc
;   -k  in units of 1024 bytes, which is the default
;   -P  in units of 512 bytes, unless -k is given too
;
; With files, the file systems that these are on are shown.

    %include "include/sysdefs.inc"

    %define PROG "df"

    %include "include/util.inc"
    %include "include/slurp.inc"

    %define SYS_STAT_ID 4
    %define DEVICE_WIDTH 20

section .bss
    stat_buf    resb 144
    fsinfo      resb 128                ;struct statfs
    device      resq 1                  ;of the file wanted
    unit        resq 1
    opt_a       resb 1
    opt_k       resb 1
    opt_P       resb 1
    status      resb 1
    best_source resq 1
    best_dir    resq 1

section .rodata
    optstring   db "akP", 0
    mounts      db "/proc/self/mounts", 0
    header      db "Filesystem           ", 0
    h_1024      db "1024-blocks         Used    Available Capacity Mounted on", 10, 0
    h_512       db " 512-blocks         Used    Available Capacity Mounted on", 10, 0
    unknown     db "-", 0

section .text
global _start

; r12 = start of the mount table, r13 = its end
_start:
    args_init
.options:
    mov     rdi, optstring
    call    getopt
    test    al, al
    jz      .parsed
    mov     rcx, opt_a
    cmp     al, 'a'
    je      .flag
    mov     rcx, opt_k
    cmp     al, 'k'
    je      .flag
    mov     rcx, opt_P
    cmp     al, 'P'
    jne     .usage
.flag:
    mov     byte [rcx], 1
    jmp     .options
.parsed:
    mov     rdi, mounts
    call    open_in
    jc      .failed
    mov     rdi, rax
    call    slurp
    mov     rax, [slurp_err]
    test    rax, rax
    js      .unreadable
    mov     r12, [slurp_ptr]
    mov     r13, [slurp_len]
    add     r13, r12
    call    split_table
    mov     qword [unit], 1024
    mov     rbp, h_1024
    cmp     byte [opt_P], 0
    je      .header
    cmp     byte [opt_k], 0
    jne     .header
    mov     qword [unit], 512
    mov     rbp, h_512
.header:
    call    next_arg
    test    rax, rax
    jz      .all
    mov     rbx, rax
    xor     r14d, r14d                  ;the header comes with the first line
.file:
    call    find_mount
    jc      .bad
    test    r14d, r14d
    jnz     .line
    inc     r14d
    call    .print_header
.line:
    mov     rdi, [best_source]
    mov     rsi, [best_dir]
    call    show
    jmp     .next
.bad:
    mov     rdi, rbx
    call    warn_errno
    mov     byte [status], 1
.next:
    call    next_arg
    mov     rbx, rax
    test    rax, rax
    jnz     .file
    jmp     .done

.all:
    call    .print_header
    mov     r14, r12
.mount:
    cmp     r14, r13
    jae     .done
    mov     rdi, r14
    call    skip_string
    mov     rbx, rdi                    ;where it is mounted
    call    .hidden
    jc      .after
    mov     eax, SYS_STATFS
    mov     rdi, rbx
    mov     rsi, fsinfo
    syscall
    test    rax, rax
    js      .after                      ;not for us, or something is over it
    cmp     byte [opt_a], 0
    jne     .print
    cmp     qword [fsinfo + 16], 0
    je      .after
.print:
    mov     rdi, r14
    mov     rsi, rbx
    call    show
.after:
    mov     rdi, rbx
    call    skip_string
    mov     r14, rdi
    jmp     .mount
.done:
    movzx   edi, byte [status]
    jmp     finish_rdi
.unreadable:
    mov     rdi, mounts
    call    warn_errno
.failed:
    finish  1
.usage:
    usage   1, "df [-akP] [FILE...]"
.print_header:
    mov     rsi, header
    call    out_str
    mov     rsi, rbp
    jmp     out_str

.hidden:                                ;CF set if something is mounted at rbx
    mov     rdi, rbx                    ;later on, and so hides this
    call    skip_string
.later:
    cmp     rdi, r13
    jae     .visible
    call    skip_string
    push    rdi
    mov     rsi, rbx
    call    streq
    pop     rdi
    je      .covered
    call    skip_string
    jmp     .later
.covered:
    stc
    ret
.visible:
    clc
    ret

; skip_string: rdi -> after the end of the string there
skip_string:
    inc     rdi
    cmp     byte [rdi - 1], 0
    jne     skip_string
    ret

; split_table: turn the lines from r12 to r13 into pairs of strings, the first
; two fields, with \040 and the like replaced
split_table:
    mov     rsi, r12
    mov     rdi, r12
.line:
    cmp     rsi, r13
    jae     .out
    mov     edx, 2
.field:
    cmp     rsi, r13
    jae     .out
    lodsb
    cmp     al, ' '
    je      .end
    cmp     al, 92
    jne     .store
    lea     rcx, [rsi + 3]
    cmp     rcx, r13
    ja      .store
    movzx   eax, byte [rsi]             ;three octal digits
    sub     eax, '0'
    movzx   ecx, byte [rsi + 1]
    lea     eax, [rcx + rax*8 - '0']
    movzx   ecx, byte [rsi + 2]
    lea     eax, [rcx + rax*8 - '0']
    add     rsi, 3
.store:
    stosb
    jmp     .field
.end:
    xor     eax, eax
    stosb
    dec     edx
    jnz     .field
.rest:
    cmp     rsi, r13
    jae     .out
    lodsb
    cmp     al, 10
    jne     .rest
    jmp     .line
.out:
    mov     r13, rdi
    ret

; find_mount: set [best_source] and [best_dir] for the file rbx, and [fsinfo].
; CF set, and rax = -errno, on failure.
find_mount:
    push    r14
    push    r15
    mov     eax, SYS_STAT_ID
    mov     rdi, rbx
    mov     rsi, stat_buf
    syscall
    test    rax, rax
    js      .failed
    mov     rax, [stat_buf]
    mov     [device], rax
    mov     eax, SYS_STATFS
    mov     rdi, rbx
    mov     rsi, fsinfo
    syscall
    test    rax, rax
    js      .failed
    mov     qword [best_source], unknown
    mov     qword [best_dir], unknown
    or      r15, -1                     ;length of the best one
    mov     r14, r12
.mount:                                 ;the shortest one of the same device
    cmp     r14, r13
    jae     .found
    mov     r8, r14
    mov     rdi, r14
    call    skip_string
    mov     r9, rdi
    call    skip_string
    mov     r14, rdi
    sub     rdi, r9
    cmp     rdi, r15
    jae     .mount
    push    rdi
    push    r8
    push    r9
    mov     eax, SYS_STAT_ID
    mov     rdi, r9
    mov     rsi, stat_buf
    syscall
    pop     r9
    pop     r8
    pop     rdi
    test    rax, rax
    js      .mount
    mov     rax, [stat_buf]
    cmp     rax, [device]
    jne     .mount
    mov     r15, rdi
    mov     [best_source], r8
    mov     [best_dir], r9
    jmp     .mount
.found:
    clc
.out:
    pop     r15
    pop     r14
    ret
.failed:
    stc
    jmp     .out

; show: print the line for [fsinfo], from rdi and mounted at rsi
show:
    push    rbx
    push    r14
    push    r15
    push    rsi
    mov     rsi, rdi
    xor     ebx, ebx
.length:
    inc     ebx
    cmp     byte [rsi + rbx - 1], 0
    jne     .length
    call    out_str
.pad:
    mov     al, ' '
    call    out_byte
    inc     ebx
    cmp     ebx, DEVICE_WIDTH + 1
    jbe     .pad
    mov     rax, [fsinfo + 16]          ;all blocks
    mov     r8d, 12
    call    blocks
    mov     r14, [fsinfo + 16]
    sub     r14, [fsinfo + 24]          ;less the free ones
    mov     rax, r14
    mov     r8d, 13
    call    blocks
    mov     r15, [fsinfo + 32]          ;those for everybody
    mov     rax, r15
    mov     r8d, 13
    call    blocks
    add     r15, r14
    jz      .none
    mov     eax, 100                    ;rounded up
    mul     r14
    add     rax, r15
    adc     rdx, 0
    sub     rax, 1
    sbb     rdx, 0
    div     r15
    mov     r8d, 8
    mov     r9b, ' '
    call    out_uint_pad
    mov     al, '%'
    call    out_byte
    jmp     .where
.none:
    mov     rsi, .dash
    call    out_str
.where:
    mov     al, ' '
    call    out_byte
    pop     rsi
    call    out_str
    mov     al, 10
    call    out_byte
    pop     r15
    pop     r14
    pop     rbx
    ret
.dash:
    db "        -", 0

; blocks: print rax blocks of the file system in units, in r8 columns
blocks:
    mov     rcx, [fsinfo + 72]          ;f_frsize
    test    rcx, rcx
    jnz     .size
    mov     rcx, [fsinfo + 8]
.size:
    mul     rcx
    mov     rcx, [unit]
    div     rcx
    mov     r9b, ' '
    jmp     out_uint_pad
