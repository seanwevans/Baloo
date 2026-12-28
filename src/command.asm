; src/command.asm -- command(1): run a utility found through PATH, or tell
; where it is.
; Usage: command [-p] [-v | -V] [--] UTILITY [ARGUMENT...]
;   -p  look in /bin and /usr/bin instead of in PATH
;   -v  do not run it, but print its absolute name, or just the name of what
;       belongs to the shell itself: reserved words and special built-ins
;   -V  the same in a sentence
; Exits 127 when UTILITY is not found and 126 when it cannot be run; with -v
; and -V, 1 when it is not found. Any more names after the first are looked up
; too.

    %include "include/sysdefs.inc"

    %define PROG "command"

    %include "include/util.inc"

    %define SYS_FACCESSAT2 439
    %define AT_EACCESS 0x200
    %define X_OK 1
    %define MAX_PATH 4096

section .bss
    opt_v       resb 1                  ;'v' or 'V'
    status      resb 1
    work_dir         resb MAX_PATH
    path        resb MAX_PATH*2
    info        resb 256

section .rodata
    optstring   db "pvV", 0
    path_is     db "PATH="
    default_path db "/bin:/usr/bin", 0
    m_is        db " is ", 0
    m_word      db " is a shell keyword", 10, 0
    m_special   db " is a special shell builtin", 10, 0
    m_not       db ": not found", 10, 0
    words       db "!", 0, "{", 0, "}", 0, "case", 0, "do", 0, "done", 0
    db "elif", 0, "else", 0, "esac", 0, "fi", 0, "for", 0, "if", 0, "in", 0
    db "then", 0, "until", 0, "while", 0, 0
    specials    db ".", 0, ":", 0, "break", 0, "continue", 0, "eval", 0
    db "exec", 0, "exit", 0, "export", 0, "readonly", 0, "return", 0
    db "set", 0, "shift", 0, "times", 0, "trap", 0, "unset", 0, 0

section .text
global _start

; r12 = the search path, the same as for -p when PATH is not set
_start:
    args_init
    mov     r13, [opt_envp]
.env:
    mov     r12, default_path
    mov     rsi, [r13]
    test    rsi, rsi
    jz      .options
    add     r13, 8
    mov     rdi, path_is
    mov     ecx, 5
    repe    cmpsb
    jne     .env
    mov     r12, rsi
.options:
    mov     rdi, optstring
    call    getopt
    test    al, al
    jz      .parsed
    cmp     al, '?'
    je      .usage
    cmp     al, 'p'
    je      .default
    mov     [opt_v], al
    jmp     .options
.default:
    mov     r12, default_path
    jmp     .options
.parsed:
    cmp     byte [opt_v], 0
    jne     .look
    mov     rcx, [opt_idx]
    cmp     rcx, [opt_argc]
    jge     .nothing
    mov     rax, [opt_argv]
    lea     rbx, [rax + rcx*8]
    cmp     r12, default_path
    jne     .run
    mov     rdi, [rbx]                  ;only the search uses another path, and
    call    has_slash                   ;the utility gets the old one
    je      .run
    call    find
    jc      .missing
    call    out_flush
    mov     eax, SYS_EXECVE
    mov     rdi, path
    mov     rsi, rbx
    mov     rdx, [opt_envp]
    syscall
    push    rax
    mov     rdi, path
    call    warn_errno
    pop     rax
    finish  126
.missing:
    mov     rax, -ENOENT
    mov     rdi, [rbx]
    call    warn_errno
    finish  127
.run:
    mov     rdi, rbx
    jmp     exec_or_die
.nothing:
    finish  0
.usage:
    usage   2, "command [-p] [-v | -V] [--] UTILITY [ARGUMENT...]"

.look:
    call    next_arg
    test    rax, rax
    jz      .done
    mov     rbx, rax
    mov     rdi, words
    mov     r14, m_word
    call    among
    je      .known
    mov     rdi, specials
    mov     r14, m_special
    call    among
    je      .known
    mov     rdi, rbx
    call    find
    jc      .unknown
    cmp     byte [opt_v], 'v'
    je      .path
    mov     rsi, rbx
    call    out_str
    mov     rsi, m_is
    call    out_str
.path:
    mov     rsi, path
    call    out_str
    mov     al, 10
    call    out_byte
    jmp     .look
.known:
    mov     rsi, rbx
    call    out_str
    mov     rsi, r14
    cmp     byte [opt_v], 'V'
    je      .kind
    mov     rsi, util_nl
.kind:
    call    out_str
    jmp     .look
.unknown:
    mov     byte [status], 1
    cmp     byte [opt_v], 'v'
    je      .look
    call    out_flush
    mov     rsi, util_prog
    call    err_str
    mov     rsi, .colon
    call    err_str
    mov     rsi, rbx
    call    err_str
    mov     rsi, m_not
    call    err_str
    jmp     .look
.done:
    movzx   edi, byte [status]
    jmp     finish_rdi
.colon:
    db ": ", 0

; among: ZF set when rbx is one of the names at rdi
among:
    cmp     byte [rdi], 0
    je      .no
    mov     rsi, rbx
    call    streq
    je      .out
.skip:
    cmp     byte [rdi], 0
    lea     rdi, [rdi + 1]
    jne     .skip
    jmp     among
.no:
    or      eax, 1
.out:
    ret

; has_slash: ZF set when the name rdi has one. Preserves rdi.
has_slash:
    mov     rsi, rdi
.char:
    lodsb
    cmp     al, '/'
    je      .out
    test    al, al
    jnz     .char
    dec     al
.out:
    ret

; find: rdi = name -> [path] = the absolute name of the program. CF set when
; there is none.
find:
    push    rbx
    push    r14
    mov     rbx, rdi
    mov     r14, r12
    cmp     byte [rdi], 0
    je      .none
    call    has_slash
    jne     .dirs
    call    base_dir
    jc      .none
    mov     rsi, rbx
    call    copy
    jc      .none
    call    is_program
    jmp     .out
.dirs:
.dir:
    mov     al, [r14]
    test    al, al
    jz      .here
    cmp     al, ':'
    je      .here
    push    rdi
    mov     rdi, r14
    call    base_dir
    pop     rax
    jc      .next
.byte:
    mov     al, [r14]
    test    al, al
    jz      .slash
    cmp     al, ':'
    je      .slash
    inc     r14
    stosb
    mov     rcx, path + MAX_PATH
    cmp     rdi, rcx
    jb      .byte
    jmp     .next
.here:
    mov     rdi, .dot
    call    base_dir
    jc      .next
    jmp     .name
.slash:
    cmp     byte [rdi - 1], '/'
    je      .name
    mov     byte [rdi], '/'
    inc     rdi
.name:
    mov     rsi, rbx
    call    copy
    jc      .next
    call    is_program
    jnc     .out
.next:
    mov     al, [r14]
    test    al, al
    jz      .none
    inc     r14
    cmp     al, ':'
    jne     .next
    jmp     .dir
.none:
    stc
.out:
    pop     r14
    pop     rbx
    ret
.dot:
    db ".", 0

; base_dir: rdi = the beginning of [path] after the working directory, which
; is put there when the name rdi is relative. CF set when it is unknown.
base_dir:
    cmp     byte [rdi], '/'
    mov     rdi, path
    je      .out
    mov     eax, SYS_GETCWD
    mov     rdi, work_dir
    mov     esi, MAX_PATH
    syscall
    test    rax, rax
    js      .fail
    mov     rdi, path
    mov     rsi, work_dir
    call    copy
    dec     rdi                         ;the NUL
    cmp     byte [rdi - 1], '/'
    je      .out
    mov     byte [rdi], '/'
    inc     rdi
.out:
    clc
    ret
.fail:
    stc
    ret

; copy: append the string rsi with its NUL at rdi. CF set when it is too long.
copy:
    mov     rcx, path + MAX_PATH*2
.byte:
    cmp     rdi, rcx
    jae     .long
    lodsb
    stosb
    test    al, al
    jnz     .byte
    ret                                 ;CF is clear after test
.long:
    stc
    ret

; is_program: CF clear when [path] is a file that can be run
is_program:
    mov     eax, SYS_STAT
    mov     rdi, path
    mov     rsi, info
    syscall
    test    rax, rax
    js      .no
    mov     eax, [info + 24]
    and     eax, 0xF000
    cmp     eax, 0x8000
    jne     .no
    mov     eax, SYS_FACCESSAT2
    mov     edi, AT_FDCWD
    mov     rsi, path
    mov     edx, X_OK
    mov     r10d, AT_EACCESS
    syscall
    test    rax, rax
    js      .no
    clc
    ret
.no:
    stc
    ret
