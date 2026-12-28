; src/write.asm -- write(1): copy standard input to another user's terminal.
; Usage: write USER [TERMINAL]
;        write /dev/TERMINAL
;
; Without TERMINAL the one USER logged in on is looked up in utmp. An operand
; with a slash in it names a terminal device directly.

    %include "include/sysdefs.inc"

    %define PROG "write"

    %include "include/util.inc"

    %define TCGETS 0x5401
    %define BUFFER_SIZE 4096

section .bss
    buffer      resb BUFFER_SIZE
    record      resb UTMP_SIZE
    termios     resb 64
    device      resb 4096

section .rodata
    utmp_path   db "/var/run/utmp", 0
    dev_prefix  db "/dev/", 0

section .text
global _start

_start:
    args_init
    call    next_arg
    test    rax, rax
    jz      .usage
    mov     r12, rax                    ;USER
    call    next_arg
    mov     r13, rax                    ;TERMINAL, or 0
    call    next_arg
    test    rax, rax
    jnz     .usage
    test    r13, r13
    jnz     .named
    mov     rdi, r12
    call    has_slash
    je      .device
    call    find_login
    jc      .absent
    mov     r13, record + UT_LINE_OFF
.named:
    mov     r12, r13
.device:
    cmp     byte [r12], '/'
    je      .open
    mov     rsi, dev_prefix
    mov     rdi, device
    call    append
    mov     rsi, r12
    call    append
    mov     r12, device
.open:
    mov     eax, SYS_OPEN
    mov     rdi, r12
    mov     esi, O_WRONLY
    xor     edx, edx
    syscall
    test    rax, rax
    js      .fail
    mov     rbx, rax
    mov     eax, SYS_IOCTL              ;only ever write to a terminal
    mov     rdi, rbx
    mov     esi, TCGETS
    mov     rdx, termios
    syscall
    test    rax, rax
    js      .fail
.copy:
    xor     eax, eax
    xor     edi, edi
    mov     rsi, buffer
    mov     edx, BUFFER_SIZE
    syscall
    test    rax, rax
    jle     .done
    mov     rdx, rax
    mov     rdi, rbx
    mov     rsi, buffer
    call    write_all
    jnc     .copy
.fail:
    mov     rdi, r12
    call    warn_errno
    finish  1
.done:
    finish  0
.absent:
    die     1, "that user is not logged in"
.usage:
    usage   1, "write USER [TERMINAL]"

; has_slash: rdi = string -> ZF set when it contains a '/'
has_slash:
    mov     al, [rdi]
    inc     rdi
    cmp     al, '/'
    je      .out
    test    al, al
    jnz     has_slash
    inc     al                          ;clear ZF
.out:
    ret

; append: copy the string rsi to rdi, bounded; rdi is left at the NUL
append:
    mov     al, [rsi]
    cmp     rdi, device + 4095
    jb      .store
    xor     eax, eax
.store:
    mov     [rdi], al
    test    al, al
    jz      .out
    inc     rsi
    inc     rdi
    jmp     append
.out:
    ret

; find_login: r12 = user -> CF clear with their login entry in record
find_login:
    push    rbx
    mov     eax, SYS_OPEN
    mov     rdi, utmp_path
    xor     esi, esi
    xor     edx, edx
    syscall
    test    rax, rax
    js      .none
    mov     rbx, rax
.next:
    xor     eax, eax
    mov     rdi, rbx
    mov     rsi, record
    mov     edx, UTMP_SIZE
    syscall
    cmp     rax, UTMP_SIZE
    jne     .none
    cmp     word [record + UT_TYPE_OFF], USER_PROCESS
    jne     .next
    xor     ecx, ecx
.cmp:
    mov     al, [r12 + rcx]
    cmp     rcx, UT_NAMESIZE            ;a full-width name has no NUL
    je      .full
    cmp     al, [record + UT_USER_OFF + rcx]
    jne     .next
    inc     ecx
    test    al, al
    jnz     .cmp
    jmp     .found
.full:
    test    al, al
    jnz     .next
.found:
    mov     byte [record + UT_LINE_OFF + UT_LINESIZE], 0
    clc
    pop     rbx
    ret
.none:
    stc
    pop     rbx
    ret
