; src/chmod.asm -- chmod(1): change the permissions of files.
; Usage: chmod [-Rcfv] MODE FILE...
;   -R  also everything in directories, except links
;   -c  show what changes, -v also what does not; -f does not report errors
;
; MODE is an octal number, or clauses like u=rwx,go=rX separated by commas:
; any of u, g, o and a (a, limited by the umask, when there is none), then one
; or more times +, - or = with letters from rwxXst, or with u, g or o to copy
; what these have.

    %include "include/sysdefs.inc"

    %define PROG "chmod"

    %include "include/util.inc"
    %include "include/walk.inc"

    %define SYS_UMASK_ID 95
    %define S_IFLNK 0xA000
    %define SPECIAL 0o6000

section .bss
    mode        resq 1
    mask        resd 1                  ;the umask
    opt_R       resb 1
    opt_c       resb 1
    opt_f       resb 1
    opt_v       resb 1
    status      resb 1

section .rodata
    m_mode      db "mode of '", 0
    m_retained  db "' retained as ", 0
    m_changed   db "' changed from ", 0
    m_to        db " to ", 0
    letters     db "rwxrwxrwx"

section .text
global _start

; r12 = where the next argument that is not an option goes
_start:
    args_init
    mov     eax, SYS_UMASK_ID
    xor     edi, edi
    syscall
    mov     [mask], eax
    mov     edi, eax
    mov     eax, SYS_UMASK_ID
    syscall
    mov     rbx, [opt_argv]             ;take the options out, wherever they
    add     rbx, 8                      ;are: "-x" and the like are modes
    mov     r12, rbx
.argument:
    mov     rdi, [rbx]
    add     rbx, 8
    test    rdi, rdi
    jz      .parsed
    cmp     byte [rdi], '-'
    jne     .keep
    cmp     word [rdi + 1], '-'
    je      .rest
    mov     rsi, rdi
.letter:
    inc     rsi
    mov     al, [rsi]
    call    option
    je      .letter
    test    al, al
    jnz     .keep
    lea     rax, [rdi + 1]
    cmp     rsi, rax
    je      .keep                       ;just "-"
    mov     rsi, rax
.set:
    mov     al, [rsi]
    inc     rsi
    call    option
    jne     .argument
    mov     byte [rcx], 1
    jmp     .set
.keep:
    mov     [r12], rdi
    add     r12, 8
    jmp     .argument
.rest:
    mov     rdi, [rbx]
    add     rbx, 8
    test    rdi, rdi
    jz      .parsed
    mov     [r12], rdi
    add     r12, 8
    jmp     .rest

.parsed:
    mov     qword [r12], 0
    mov     rbx, [opt_argv]
    add     rbx, 8
    sub     r12, rbx
    cmp     r12, 16
    jb      .usage
    mov     rax, [rbx]
    mov     [mode], rax
    xor     edi, edi                    ;is it valid?
    call    new_mode
    jc      .badmode
    mov     qword [walk_pre], change
    mov     qword [walk_post], .nothing
.file:
    add     rbx, 8
    mov     rdi, [rbx]
    test    rdi, rdi
    jz      .done
    movzx   esi, byte [opt_R]           ;= WALK_RECURSE
    or      esi, WALK_OPERAND
    call    walk
    jmp     .file
.done:
    movzx   edi, byte [walk_failed]
    or      dil, [status]
    jmp     finish_rdi
.nothing:
    ret
.badmode:
    die     1, "invalid mode"
.usage:
    usage   1, "chmod [-Rcfv] MODE FILE..."

; option: ZF set when al is an option, and then rcx = its flag
option:
    mov     rcx, opt_R
    cmp     al, 'R'
    je      .out
    mov     rcx, opt_c
    cmp     al, 'c'
    je      .out
    mov     rcx, opt_f
    cmp     al, 'f'
    je      .out
    mov     rcx, opt_v
    cmp     al, 'v'
.out:
    ret

; change: change the mode of walk_path, stat rsi
change:
    push    rbx
    push    r12
    mov     edi, [rsi + ST_MODE]
    mov     ebx, edi
    and     ebx, 0o7777
    mov     eax, edi
    and     eax, S_IFMT
    cmp     eax, S_IFLNK
    je      .out
    call    new_mode
    mov     r12d, eax
    mov     esi, eax
    mov     eax, SYS_CHMOD
    mov     rdi, walk_path
    syscall
    test    rax, rax
    js      .failed
    cmp     r12d, ebx
    jne     .changed
    cmp     byte [opt_v], 0
    je      .out
    mov     rsi, m_mode
    call    out_str
    mov     rsi, walk_path
    call    out_str
    mov     rsi, m_retained
    jmp     .final
.changed:
    mov     al, [opt_v]
    or      al, [opt_c]
    jz      .out
    mov     rsi, m_mode
    call    out_str
    mov     rsi, walk_path
    call    out_str
    mov     rsi, m_changed
    call    out_str
    mov     edi, ebx
    call    show_mode
    mov     rsi, m_to
.final:
    call    out_str
    mov     edi, r12d
    call    show_mode
    mov     al, 10
    call    out_byte
.out:
    pop     r12
    pop     rbx
    clc
    ret
.failed:
    mov     byte [status], 1
    cmp     byte [opt_f], 0
    jne     .out
    mov     rdi, walk_path
    call    warn_errno
    jmp     .out

; show_mode: print the mode edi like "0755 (rwxr-xr-x)"
show_mode:
    push    rbx
    push    r12
    mov     ebx, edi
    mov     r12d, 9
.octal:
    mov     eax, ebx
    mov     ecx, r12d
    shr     eax, cl
    and     eax, 7
    add     al, '0'
    call    out_byte
    sub     r12d, 3
    jns     .octal
    mov     al, ' '
    call    out_byte
    mov     al, '('
    call    out_byte
    xor     r12d, r12d
.bit:
    mov     ecx, 8
    sub     ecx, r12d
    mov     al, [letters + r12]
    bt      ebx, ecx
    jc      .set
    mov     al, '-'
.set:
    cmp     r12d, 2                     ;the last of each three can also show
    je      .setuid                     ;one of the special bits
    cmp     r12d, 5
    je      .setgid
    cmp     r12d, 8
    jne     .put
    bt      ebx, 9
    mov     dl, 't'
    jmp     .special
.setuid:
    bt      ebx, 11
    mov     dl, 's'
    jmp     .special
.setgid:
    bt      ebx, 10
    mov     dl, 's'
.special:
    jnc     .put
    cmp     al, 'x'
    mov     al, dl
    je      .put
    sub     al, 32                      ;in upper case without the x
.put:
    call    out_byte
    inc     r12d
    cmp     r12d, 9
    jb      .bit
    mov     al, ')'
    call    out_byte
    pop     r12
    pop     rbx
    ret

; new_mode: edi = the mode of a file -> eax = what [mode] makes of it. CF set
; when that is invalid.
; Within: r8 = the mode so far, r9d = whom the clause is for, r10d = 1 if it
; says so, r11b = operator, edx = bits, r13d = directory
new_mode:
    push    rbx
    push    r12
    push    r13
    mov     r8d, edi
    and     r8d, 0o7777
    mov     r12d, r8d
    xor     r13d, r13d
    and     edi, S_IFMT
    cmp     edi, S_IFDIR
    sete    r13b
    mov     rbx, [mode]
    movzx   eax, byte [rbx]
    sub     eax, '0'
    cmp     eax, 7
    ja      .clause
    xor     r8d, r8d
.digit:
    movzx   eax, byte [rbx]
    test    eax, eax
    jz      .octal
    sub     eax, '0'
    cmp     eax, 7
    ja      .bad
    lea     r8d, [rax + r8*8]
    cmp     r8d, 0o7777
    ja      .bad
    inc     rbx
    jmp     .digit
.octal:                                 ;a directory keeps its set-id bits
    test    r13d, r13d                  ;unless there are five digits
    jz      .ok
    mov     rax, rbx
    sub     rax, [mode]
    cmp     rax, 5
    jae     .ok
    and     r12d, SPECIAL
    or      r8d, r12d
.ok:
    mov     eax, r8d
    clc
    jmp     .out
.bad:
    stc
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret

.clause:
    xor     r9d, r9d
.who:
    mov     al, [rbx]
    mov     ecx, 0o4700
    cmp     al, 'u'
    je      .whom
    mov     ecx, 0o2070
    cmp     al, 'g'
    je      .whom
    mov     ecx, 0o1007
    cmp     al, 'o'
    je      .whom
    mov     ecx, 0o7777
    cmp     al, 'a'
    jne     .operators
.whom:
    or      r9d, ecx
    inc     rbx
    jmp     .who
.operators:
    xor     r10d, r10d
    test    r9d, r9d
    setnz   r10b
    jnz     .operator
    mov     r9d, 0o7777
.operator:
    mov     r11b, [rbx]
    cmp     r11b, '+'
    je      .permissions
    cmp     r11b, '-'
    je      .permissions
    cmp     r11b, '='
    jne     .bad                        ;at least one is needed
.permissions:
    inc     rbx
    xor     edx, edx
    mov     al, [rbx]                   ;a copy of u, g or o?
    mov     ecx, 6
    cmp     al, 'u'
    je      .copy
    mov     ecx, 3
    cmp     al, 'g'
    je      .copy
    xor     ecx, ecx
    cmp     al, 'o'
    jne     .permission
.copy:
    mov     edx, r8d
    shr     edx, cl
    and     edx, 7
    imul    edx, 0o111
    inc     rbx
    jmp     .apply
.permission:
    mov     al, [rbx]
    mov     ecx, 0o444
    cmp     al, 'r'
    je      .add
    mov     ecx, 0o222
    cmp     al, 'w'
    je      .add
    mov     ecx, 0o111
    cmp     al, 'x'
    je      .add
    mov     ecx, SPECIAL
    cmp     al, 's'
    je      .add
    mov     ecx, 0o1000
    cmp     al, 't'
    je      .add
    cmp     al, 'X'
    jne     .apply
    mov     ecx, 0o111
    test    r13d, r13d
    jnz     .add
    test    r8d, ecx
    jnz     .add
    xor     ecx, ecx
.add:
    or      edx, ecx
    inc     rbx
    jmp     .permission
.apply:
    mov     ecx, r9d                    ;what "=" clears
    test    r13d, r13d
    jz      .limit
    mov     eax, edx                    ;for a directory, set-id bits only
    and     eax, SPECIAL                ;when they are mentioned
    or      eax, ~SPECIAL
    and     ecx, eax
.limit:
    and     edx, r9d
    test    r10d, r10d
    jnz     .operate
    mov     eax, [mask]
    not     eax
    and     edx, eax
.operate:
    cmp     r11b, '+'
    je      .plus
    cmp     r11b, '-'
    je      .minus
    not     ecx
    and     r8d, ecx
.plus:
    or      r8d, edx
    jmp     .next
.minus:
    not     edx
    and     r8d, edx
.next:
    mov     al, [rbx]
    test    al, al
    jz      .ok
    cmp     al, ','
    jne     .operator
    inc     rbx
    jmp     .clause
