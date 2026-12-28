; src/mkdir.asm -- mkdir(1): create directories.
; Usage: mkdir [-pv] [-m MODE] DIR...
;   -m  give the new directories this mode, octal or symbolic, regardless of
;       the umask
;   -p  create the directories that lead to DIR as needed, and do not mind if
;       DIR is there already
;   -v  say what is created

    %include "include/sysdefs.inc"

    %define PROG "mkdir"

    %include "include/util.inc"
    %include "include/permute.inc"
    %include "include/paths.inc"
    %include "include/mode.inc"

    %define S_IFMT 0xF000
    %define S_IFDIR 0x4000

section .bss
    st_dir      resb 144
    dir_mode    resd 1
    opt_p       resb 1
    opt_v       resb 1
    status      resb 1

section .rodata
    optstring   db "m:pv", 0
    v_pre       db "mkdir: created directory '", 0
    v_post      db "'", 10, 0

section .text
global _start

_start:
    args_init
.options:
    mov     rdi, optstring
    call    getopt_any
    test    al, al
    jz      .parsed
    cmp     al, '?'
    je      .usage
    cmp     al, 'p'
    je      .p
    cmp     al, 'v'
    je      .v
    mov     rax, [opt_arg]
    mov     [mode_text], rax
    jmp     .options
.p:
    mov     byte [opt_p], 1
    jmp     .options
.v:
    mov     byte [opt_v], 1
    jmp     .options
.parsed:
    mov     dword [dir_mode], 0o777
    mov     eax, SYS_UMASK
    xor     edi, edi
    syscall
    mov     [mode_mask], eax
    mov     edi, eax
    mov     eax, SYS_UMASK
    syscall
    cmp     qword [mode_text], 0
    je      .first
    mov     edi, S_IFDIR | 0o777
    call    new_mode
    jc      .badmode
    mov     [dir_mode], eax
.first:
    call    next_arg
    test    rax, rax
    jz      .usage
.operand:
    mov     rbx, rax
    cmp     byte [opt_p], 0
    je      .make
    mov     edi, [mode_mask]            ;those above it have to let us in
    and     edi, ~0o300
    mov     eax, SYS_UMASK
    syscall
    call    make_parents
    mov     edi, [mode_mask]
    mov     eax, SYS_UMASK
    syscall
.make:
    mov     eax, SYS_MKDIR
    mov     rdi, rbx
    mov     esi, [dir_mode]
    syscall
    test    rax, rax
    js      .fail
    cmp     qword [mode_text], 0
    je      .show
    mov     eax, SYS_CHMOD
    mov     rdi, rbx
    mov     esi, [dir_mode]
    syscall
    test    rax, rax
    js      .report
.show:
    call    show
    jmp     .next
.fail:
    cmp     byte [opt_p], 0
    je      .report
    mov     r12, rax
    mov     eax, SYS_STAT               ;there already?
    mov     rdi, rbx
    mov     rsi, st_dir
    syscall
    test    rax, rax
    mov     rax, r12
    js      .report
    mov     ecx, [st_dir + 24]
    and     ecx, S_IFMT
    cmp     ecx, S_IFDIR
    je      .next
.report:
    mov     rdi, rbx
    call    warn_errno
    mov     byte [status], 1
.next:
    call    next_arg
    test    rax, rax
    jnz     .operand
    movzx   edi, byte [status]
    jmp     finish_rdi
.badmode:
    die     1, "invalid mode"
.usage:
    usage   1, "mkdir [-pv] [-m MODE] DIR..."

; make_parents: create what is missing on the way to rbx
make_parents:
    push    r12
    push    r13
    mov     rdi, rbx
    call    base_name
    mov     r12, rsi
    mov     r13, rbx
.next:
    inc     r13
    cmp     r13, r12
    jae     .out
    cmp     byte [r13], '/'
    jne     .next
    cmp     byte [r13 - 1], '/'
    je      .next
    mov     byte [r13], 0
    mov     eax, SYS_MKDIR
    mov     rdi, rbx
    mov     esi, 0o777
    syscall
    test    rax, rax
    js      .restore                    ;if it matters the next step fails too
    call    show
.restore:
    mov     byte [r13], '/'
    jmp     .next
.out:
    pop     r13
    pop     r12
    ret

; show: say that rbx is new if -v wants that
show:
    cmp     byte [opt_v], 0
    je      .out
    mov     rsi, v_pre
    call    out_str
    mov     rsi, rbx
    call    out_str
    mov     rsi, v_post
    call    out_str
.out:
    ret
