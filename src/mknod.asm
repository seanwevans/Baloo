; src/mknod.asm -- mknod(1): make a FIFO or a device file.
; Usage: mknod [-m MODE] NAME p
;        mknod [-m MODE] NAME b|c|u MAJOR MINOR
; MODE is octal and is applied as given, whatever the umask.

    %include "include/sysdefs.inc"

    %define PROG "mknod"

    %include "include/util.inc"

section .bss
    mode        resq 1

section .rodata
    optstring   db "m:", 0

section .text
global _start

_start:
    args_init
    mov     qword [mode], -1
.options:
    mov     rdi, optstring
    call    getopt
    test    al, al
    jz      .parsed
    cmp     al, 'm'
    jne     .usage
    mov     rsi, [opt_arg]
    xor     eax, eax
    cmp     byte [rsi], 0
    je      .badmode
.octal:
    movzx   ecx, byte [rsi]
    test    ecx, ecx
    jz      .setmode
    sub     ecx, '0'
    cmp     ecx, 7
    ja      .badmode
    lea     eax, [rcx + rax*8]
    cmp     eax, 0o777
    ja      .badmode
    inc     rsi
    jmp     .octal
.setmode:
    mov     [mode], rax
    jmp     .options

.parsed:
    call    next_arg
    test    rax, rax
    jz      .usage
    mov     rbx, rax                    ;NAME
    call    next_arg
    test    rax, rax
    jz      .usage
    cmp     byte [rax + 1], 0
    jne     .usage
    mov     al, [rax]
    xor     r13d, r13d                  ;device number
    mov     r12d, S_IFIFO
    cmp     al, 'p'
    je      .last
    mov     r12d, S_IFBLK
    cmp     al, 'b'
    je      .device
    mov     r12d, S_IFCHR
    cmp     al, 'c'
    je      .device
    cmp     al, 'u'
    jne     .usage
.device:
    mov     esi, 0xfff                  ;12 bits of major number
    call    number
    mov     r13d, eax
    shl     r13d, 8
    mov     esi, 0xfffff                ;20 bits of minor number
    call    number
    mov     ecx, eax
    movzx   eax, al
    or      r13d, eax
    and     ecx, 0xfff00
    shl     ecx, 12
    or      r13d, ecx
.last:
    call    next_arg
    test    rax, rax
    jnz     .usage
    mov     eax, SYS_MKNOD
    mov     rdi, rbx
    mov     esi, r12d
    or      esi, 0o666
    mov     edx, r13d
    syscall
    test    rax, rax
    js      .fail
    cmp     qword [mode], -1
    je      .done
    mov     eax, SYS_CHMOD
    mov     rdi, rbx
    mov     rsi, [mode]
    syscall
    test    rax, rax
    js      .fail
.done:
    finish  0
.fail:
    mov     rdi, rbx
    call    warn_errno
    finish  1
.badmode:
    die     1, "invalid mode"
.usage:
    usage   1, "mknod [-m MODE] NAME p | mknod [-m MODE] NAME b|c MAJOR MINOR"

; number: next operand -> rax, at most esi; exits when it is not that
number:
    push    rsi
    call    next_arg
    test    rax, rax
    jz      _start.usage
    mov     rdi, rax
    call    parse_uint
    pop     rsi
    jc      .bad
    cmp     rax, rsi
    ja      .bad
    ret
.bad:
    die     1, "invalid device number"
