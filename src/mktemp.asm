; src/mktemp.asm -- mktemp(1): create a temporary file or directory.
; Usage: mktemp [-dqtu] [-p DIR] [--tmpdir[=DIR]] [--suffix=TEXT] [TEMPLATE]
;
;   -d  make a directory
;   -p  make it in DIR (--tmpdir=DIR is the same); without DIR, or when that is
;       empty, in $TMPDIR or /tmp
;   -q  do not say why it failed
;   -t  make it in $TMPDIR, or else in the DIR of -p or /tmp
;   -u  only print a name that is not in use
;
; The last three or more X's in a row in TEMPLATE become random characters.
; Without -p and -t it is used as it is; without TEMPLATE it is tmp.XXXXXXXXXX
; in $TMPDIR or /tmp.

    %include "include/sysdefs.inc"

    %define PROG "mktemp"

    %include "include/util.inc"
    %include "include/permute.inc"

    %define SYS_LSTAT 6
    %define TRIES 1000

section .bss
    opt_d       resb 1
    opt_p       resb 1
    opt_q       resb 1
    opt_t       resb 1
    opt_u       resb 1
    in_dir      resb 1                  ;1 when a directory goes in front
    dir         resq 1
    suffix      resq 1
    path        resq 1
    random_at   resq 1                  ;the X's in it
    random_len  resq 1
    random      resb 16
    st_path     resb 144

section .rodata
    optstring   db "dp:qtu", 0
    l_directory db "--directory", 0
    l_dry       db "--dry-run", 0
    l_quiet     db "--quiet", 0
    l_tmpdir    db "--tmpdir", 0
    l_suffix    db "--suffix", 0
    empty       db 0
    tmpdir      db "TMPDIR=", 0
    default_dir db "/tmp", 0
    default_name db "tmp.XXXXXXXXXX", 0
    letters     db "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"

section .text
global _start

_start:
    args_init
    mov     qword [suffix], empty
    call    long_options
.options:
    mov     rdi, optstring
    call    getopt_any
    test    al, al
    jz      .parsed
    cmp     al, 'd'
    je      .d
    cmp     al, 'p'
    je      .p
    cmp     al, 'q'
    je      .q
    cmp     al, 't'
    je      .t
    cmp     al, 'u'
    jne     usage_error
    mov     byte [opt_u], 1
    jmp     .options
.d:
    mov     byte [opt_d], 1
    jmp     .options
.p:
    mov     rax, [opt_arg]
    mov     [dir], rax
    mov     byte [opt_p], 1
    jmp     .options
.q:
    mov     byte [opt_q], 1
    jmp     .options
.t:
    mov     byte [opt_t], 1
    jmp     .options

.parsed:
    call    next_arg
    mov     r12, rax
    test    rax, rax
    jnz     .template
    mov     r12, default_name
    mov     byte [in_dir], 1
.template:
    call    next_arg
    test    rax, rax
    jnz     .extra
    mov     al, [opt_p]
    or      al, [opt_t]
    or      [in_dir], al
    cmp     byte [in_dir], 0
    mov     r13, empty
    je      .build
    cmp     byte [opt_p], 0
    je      .choose
    cmp     byte [r12], '/'
    je      .absolute
.choose:
    mov     rdi, tmpdir
    mov     rsi, [opt_envp]
    call    __find_env
    mov     r13, [dir]
    test    r13, r13
    jz      .environment
    cmp     byte [r13], 0
    je      .environment
    cmp     byte [opt_t], 0
    je      .build
    test    rax, rax                    ;-t would rather have $TMPDIR
    jz      .build
    cmp     byte [rax], 0
    je      .build
.environment:
    mov     r13, rax
    test    r13, r13
    jz      .default
    cmp     byte [r13], 0
    jne     .build
.default:
    mov     r13, default_dir

.build:                                 ;r13/r12, or r12 when r13 is empty
    mov     rdi, r12
    call    length
    mov     r14, rax
    mov     rdi, r13
    call    length
    lea     rbx, [rax + r14 + 2]
    mov     rdi, [suffix]
    call    length
    lea     rdi, [rbx + rax]
    call    xalloc
    mov     [path], rax
    mov     rdi, rax
    mov     rsi, r13
    call    append
    cmp     rdi, [path]
    je      .name
    cmp     byte [rdi - 1], '/'
    je      .name
    mov     byte [rdi], '/'
    inc     rdi
.name:
    mov     rbx, rdi
    mov     rsi, r12
    call    append
    mov     rcx, rdi                    ;find the X's from the end
.find:
    cmp     rcx, rbx
    je      .few
    cmp     byte [rcx - 1], 'X'
    je      .found
    cmp     byte [rcx - 1], '/'
    je      .few
    dec     rcx
    jmp     .find
.found:
    mov     rdx, rcx
.count:
    cmp     rdx, rbx
    je      .counted
    cmp     byte [rdx - 1], 'X'
    jne     .counted
    dec     rdx
    jmp     .count
.counted:
    sub     rcx, rdx
    cmp     rcx, 3
    jb      .few
    mov     [random_at], rdx
    mov     [random_len], rcx
    mov     rsi, [suffix]
    call    append

    mov     ebx, TRIES
.try:
    call    fill
    mov     rdi, [path]
    cmp     byte [opt_u], 0
    jne     .look
    cmp     byte [opt_d], 0
    jne     .mkdir
    mov     eax, SYS_OPEN
    mov     esi, O_RDWR | O_CREAT | O_EXCL
    mov     edx, 0o600
    syscall
    jmp     .tried
.mkdir:
    mov     eax, SYS_MKDIR
    mov     esi, 0o700
    syscall
    jmp     .tried
.look:
    mov     eax, SYS_LSTAT
    mov     rsi, st_path
    syscall
    test    rax, rax
    mov     rax, -EEXIST
    jns     .tried
    xor     eax, eax
.tried:
    test    rax, rax
    jns     .made
    cmp     rax, -EEXIST
    jne     .fail
    dec     ebx
    jnz     .try
.fail:
    cmp     byte [opt_q], 0
    jne     .quiet
    mov     rdi, [path]
    call    warn_errno
.quiet:
    finish  1

.made:                                  ;nobody will know its name if this fails
    mov     rdi, [path]
    call    length
    mov     rsi, [path]
    mov     byte [rsi + rax], 10
    lea     rdx, [rax + 1]
    mov     rbx, rax
    mov     edi, STDOUT_FILENO
    call    write_all
    jnc     .done
    push    rax
    mov     rdi, [path]
    mov     byte [rdi + rbx], 0
    cmp     byte [opt_u], 0
    jne     .removed
    mov     eax, SYS_UNLINK
    cmp     byte [opt_d], 0
    je      .remove
    mov     eax, SYS_RMDIR
.remove:
    syscall
.removed:
    pop     rax
    xor     edi, edi
    call    warn_errno
    finish  1
.done:
    finish  0
.few:
    die     1, "the template needs three X's or more in its last component"
.absolute:
    die     1, "with -p the template cannot be absolute"
.extra:
    die     1, "too many templates"

usage_error:
    usage   1, "mktemp [-dqtu] [-p DIR] [--tmpdir[=DIR]] [--suffix=TEXT] [TEMPLATE]"

; long_options: take them out of the arguments
long_options:
    push    rbx
    push    r12
    push    r13
    mov     r12d, 1                     ;the next argument
    mov     r13d, 1                     ;where to keep it
.next:
    cmp     r12, [opt_argc]
    jge     .end
    mov     rax, [opt_argv]
    mov     rbx, [rax + r12*8]
    inc     r12
    cmp     word [rbx], '--'
    jne     .keep
    cmp     byte [rbx + 2], 0
    je      .rest
    mov     rsi, l_directory
    mov     rcx, opt_d
    call    .match
    je      .flag
    mov     rsi, l_dry
    mov     rcx, opt_u
    call    .match
    je      .flag
    mov     rsi, l_quiet
    mov     rcx, opt_q
    call    .match
    je      .flag
    mov     rsi, l_tmpdir
    call    .match
    je      .tmpdir
    mov     rsi, l_suffix
    call    .match
    jne     usage_error
    test    dl, dl
    jz      usage_error
    mov     [suffix], rax
.slash:
    mov     dl, [rax]
    inc     rax
    cmp     dl, '/'
    je      usage_error
    test    dl, dl
    jnz     .slash
    jmp     .next
.tmpdir:
    mov     byte [opt_p], 1
    test    dl, dl
    jz      .next
    mov     [dir], rax
    jmp     .next
.flag:
    test    dl, dl
    jnz     usage_error
    mov     byte [rcx], 1
    jmp     .next
.keep:
    mov     rax, [opt_argv]
    mov     [rax + r13*8], rbx
    inc     r13
    jmp     .next
.rest:                                  ;only operands from here on
    mov     rax, [opt_argv]
    mov     [rax + r13*8], rbx
    inc     r13
    cmp     r12, [opt_argc]
    jge     .end
    mov     rbx, [rax + r12*8]
    inc     r12
    jmp     .rest
.end:
    mov     [opt_argc], r13
    pop     r13
    pop     r12
    pop     rbx
    ret

; ZF set when rbx is the option rsi; then dl = '=' and rax = its value, or
; dl = 0
.match:
    mov     rax, rbx
.char:
    mov     dl, [rsi]
    test    dl, dl
    jz      .matched
    cmp     dl, [rax]
    jne     .no
    inc     rsi
    inc     rax
    jmp     .char
.matched:
    mov     dl, [rax]
    test    dl, dl
    jz      .no
    inc     rax
    cmp     dl, '='
.no:
    ret

; length: rdi = string -> rax
length:
    xor     eax, eax
.char:
    cmp     byte [rdi + rax], 0
    je      .out
    inc     rax
    jmp     .char
.out:
    ret

; append: copy the string rsi to rdi, which is left at its end
append:
    mov     al, [rsi]
    mov     [rdi], al
    test    al, al
    jz      .out
    inc     rsi
    inc     rdi
    jmp     append
.out:
    ret

; fill: put random characters where the X's are
fill:
    push    rbx
    push    r12
    push    r13
    mov     rbx, [random_at]
    mov     r12, [random_len]
.more:
    mov     eax, SYS_GETRANDOM
    mov     rdi, random
    mov     esi, 16
    xor     edx, edx
    syscall
    cmp     rax, 16
    jne     .more
    xor     r13d, r13d
.byte:
    movzx   eax, byte [random + r13]
    and     eax, 63
    cmp     eax, 62                     ;so that each is as likely
    jae     .skip
    mov     al, [letters + rax]
    mov     [rbx], al
    inc     rbx
    dec     r12
    jz      .out
.skip:
    inc     r13d
    cmp     r13d, 16
    jb      .byte
    jmp     .more
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret
