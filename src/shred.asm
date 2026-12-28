; src/shred.asm -- shred(1): overwrite files so that it is hard to recover them.
; Usage: shred [-fuvz] [-n PASSES] FILE...
;   -n  how often to write random data, 3 times by default
;   -z  write zeros at the end, to hide that
;   -u  remove the files afterwards
;   -f  make files writable if they are not
;   -v  show what is done
;
; This only helps where a file system writes data in place. Files keep their
; length. Each pass is written out to the device before the next one starts.

    %include "include/sysdefs.inc"

    %define PROG "shred"

    %include "include/util.inc"
    %include "include/permute.inc"

    %define SYS_FSTAT_ID 5
    %define SYS_LSEEK_ID 8
    %define SYS_FSYNC_ID 74
    %define SYS_IOCTL_ID 16
    %define SYS_GETRANDOM_ID 318
    %define BLKGETSIZE64 0x80081272
    %define S_IFMT 0xF000
    %define S_IFREG 0x8000
    %define CAP 65536

section .bss
    buffer      resb CAP
    stat_buf    resb 144
    size        resq 1
    passes      resq 1
    opt_f       resb 1
    opt_u       resb 1
    opt_v       resb 1
    opt_z       resb 1
    status      resb 1

section .rodata
    optstring   db "fn:uvz", 0
    m_pass      db ": pass ", 0
    m_of        db " of ", 0
    m_random    db " (random)", 10, 0
    m_zero      db " (zeros)", 10, 0
    m_removed   db ": removed", 10, 0

section .text
global _start

; r12 = file name, r13 = descriptor, r14 = pass, r15 = number of passes
_start:
    args_init
    mov     qword [passes], 3
.options:
    mov     rdi, optstring
    call    getopt_any
    test    al, al
    jz      .parsed
    mov     rcx, opt_f
    cmp     al, 'f'
    je      .flag
    mov     rcx, opt_u
    cmp     al, 'u'
    je      .flag
    mov     rcx, opt_v
    cmp     al, 'v'
    je      .flag
    mov     rcx, opt_z
    cmp     al, 'z'
    je      .flag
    cmp     al, 'n'
    jne     .usage
    mov     rdi, [opt_arg]
    call    parse_uint
    jc      .badnumber
    mov     [passes], rax
    jmp     .options
.flag:
    mov     byte [rcx], 1
    jmp     .options
.parsed:
    call    next_arg
    test    rax, rax
    jz      .usage
.file:
    mov     r12, rax
    call    shred
    jns     .next
    mov     rdi, r12
    call    warn_errno
    mov     byte [status], 1
.next:
    call    next_arg
    test    rax, rax
    jnz     .file
    movzx   edi, byte [status]
    jmp     finish_rdi
.badnumber:
    die     1, "invalid number of passes"
.usage:
    usage   1, "shred [-fuvz] [-n PASSES] FILE..."

; shred: do that to the file r12. SF set, and rax = errno, when it fails.
shred:
    mov     eax, SYS_OPEN
    mov     rdi, r12
    mov     esi, O_WRONLY | 0x100       ;O_NOCTTY
    syscall
    cmp     rax, -EACCES
    jne     .opened
    cmp     byte [opt_f], 0
    je      .opened
    mov     eax, SYS_CHMOD
    mov     rdi, r12
    mov     esi, 0o200
    syscall
    mov     eax, SYS_OPEN
    mov     rdi, r12
    mov     esi, O_WRONLY
    syscall
.opened:
    test    rax, rax
    js      .out
    mov     r13, rax
    mov     eax, SYS_FSTAT_ID
    mov     rdi, r13
    mov     rsi, stat_buf
    syscall
    test    rax, rax
    js      .close
    mov     rax, [stat_buf + 48]
    mov     [size], rax
    mov     eax, [stat_buf + 24]
    and     eax, S_IFMT
    cmp     eax, S_IFREG
    je      .sized
    cmp     eax, 0x6000                 ;a block device
    mov     rax, -22                    ;EINVAL
    jne     .close
    mov     eax, SYS_IOCTL_ID
    mov     rdi, r13
    mov     esi, BLKGETSIZE64
    mov     rdx, size
    syscall
    test    rax, rax
    js      .close
.sized:
    movzx   r15d, byte [opt_z]
    add     r15, [passes]
    xor     r14d, r14d
.pass:
    cmp     r14, r15
    jae     .written
    inc     r14
    call    overwrite
    test    rax, rax
    jns     .pass
.close:
    push    rax
    mov     eax, SYS_CLOSE
    mov     rdi, r13
    syscall
    pop     rax
    test    rax, rax
.out:
    ret
.written:
    mov     eax, SYS_CLOSE
    mov     rdi, r13
    syscall
    test    rax, rax
    js      .out
    cmp     byte [opt_u], 0
    je      .done
    mov     eax, SYS_UNLINK
    mov     rdi, r12
    syscall
    test    rax, rax
    js      .out
    cmp     byte [opt_v], 0
    je      .done
    mov     rsi, m_removed
    call    note
.done:
    xor     eax, eax
    ret

; note: write the name of the file and the string rsi to standard error
note:
    push    rsi
    mov     rsi, .program
    call    err_str
    mov     rsi, r12
    call    err_str
    pop     rsi
    jmp     err_str
.program:
    db PROG, ": ", 0

; overwrite: pass r14 -> rax = 0 or -errno
overwrite:
    push    rbx
    cmp     byte [opt_v], 0
    je      .start
    mov     rsi, m_pass
    call    note
    mov     rax, r14
    call    .number
    mov     rsi, m_of
    call    err_str
    mov     rax, r15
    call    .number
    mov     rsi, m_random
    cmp     r14, [passes]
    jbe     .kind
    mov     rsi, m_zero
.kind:
    call    err_str
.start:
    mov     eax, SYS_LSEEK_ID
    mov     rdi, r13
    xor     esi, esi
    xor     edx, edx
    syscall
    test    rax, rax
    js      .out
    cmp     r14, [passes]
    jbe     .random
    mov     rdi, buffer
    mov     ecx, CAP
    xor     eax, eax
    rep     stosb
.random:
    mov     rbx, [size]
.block:
    test    rbx, rbx
    jz      .sync
    cmp     r14, [passes]
    ja      .write
    xor     r8d, r8d
.fill:
    mov     eax, SYS_GETRANDOM_ID
    lea     rdi, [buffer + r8]
    mov     esi, CAP
    sub     esi, r8d
    xor     edx, edx
    syscall
    test    rax, rax
    js      .out
    add     r8, rax
    cmp     r8, CAP
    jb      .fill
.write:
    mov     edx, CAP
    cmp     rbx, rdx
    cmovb   rdx, rbx
    mov     eax, SYS_WRITE
    mov     rdi, r13
    mov     rsi, buffer
    syscall
    cmp     rax, -EINTR
    je      .write
    test    rax, rax
    js      .out
    sub     rbx, rax
    jmp     .block
.sync:
    mov     eax, SYS_FSYNC_ID
    mov     rdi, r13
    syscall
.out:
    pop     rbx
    ret
.number:
    call    fmt_uint
    mov     edi, STDERR_FILENO
    jmp     write_all
