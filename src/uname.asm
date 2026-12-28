; src/uname.asm -- uname(1): print system information.
; Usage: uname [-amnoprsv]
;
; With no option the kernel name is printed, as with -s. The chosen fields are
; printed on one line, always in the same order: kernel name, node name,
; release, version, machine, processor, operating system.

    %include "include/sysdefs.inc"

    %define PROG "uname"

    %include "include/util.inc"

    %define UTS_FIELD 65

section .bss
    uts         resb UTS_FIELD * 6
    wanted      resb 8                  ;one flag per entry of letters

section .rodata
    letters     db "snrvmpo"
    optstring   db "asnrvmpo", 0
    os_name     db "GNU/Linux", 0
    align 8
    fields      dq uts, uts + UTS_FIELD, uts + UTS_FIELD * 2, uts + UTS_FIELD * 3
    dq uts + UTS_FIELD * 4, uts + UTS_FIELD * 4, os_name

section .text
global _start

_start:
    args_init
.options:
    mov     rdi, optstring
    call    getopt
    test    al, al
    jz      .parsed
    cmp     al, '?'
    je      .usage
    cmp     al, 'a'
    je      .all
    xor     ecx, ecx
.find:
    cmp     al, [letters + rcx]
    je      .set
    inc     ecx
    jmp     .find
.set:
    mov     byte [wanted + rcx], 1
    jmp     .options
.all:                                   ;everything but the redundant -p
    mov     rax, 0x01000101010101
    or      [wanted], rax
    jmp     .options
.parsed:
    call    next_arg
    test    rax, rax
    jnz     .usage
    cmp     qword [wanted], 0
    jne     .query
    mov     byte [wanted], 1
.query:
    mov     eax, SYS_UNAME
    mov     rdi, uts
    syscall
    test    rax, rax
    js      .fail
    xor     ebx, ebx
    xor     r12d, r12d                  ;set after the first field
.print:
    cmp     byte [wanted + rbx], 0
    je      .next
    test    r12d, r12d
    jz      .value
    mov     al, ' '
    call    out_byte
.value:
    mov     r12d, 1
    mov     rsi, [fields + rbx*8]
    call    out_str
.next:
    inc     ebx
    cmp     ebx, 7
    jb      .print
    mov     al, 10
    call    out_byte
    finish  0
.fail:
    xor     edi, edi
    call    warn_errno
    finish  1
.usage:
    usage   1, "uname [-amnoprsv]"
