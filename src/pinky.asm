; src/pinky.asm -- pinky(1): show who is logged in, with their full names.
; Usage: pinky [-f] [USER...]
;   -f  leave out the line of headings
;
; With names, only those users are shown. Times are local, as TZ says.

    %include "include/sysdefs.inc"

    %define PROG "pinky"

    %include "include/util.inc"
    %include "include/slurp.inc"
    %include "include/utmp.inc"
    %include "include/timezone.inc"
    %include "include/datefmt.inc"

section .bss
    opt_f       resb 1
    records     resq 1
    count       resq 1

section .rodata
    optstring   db "f", 0
    s_when      db "%Y-%m-%d %H:%M", 0
    passwd      db "/etc/passwd", 0
    headings    db "Login    Name                 TTY          When             "
    db "Where", 10, 0

section .text
global _start

; rbx = record, r12 = records left
_start:
    args_init
.options:
    mov     rdi, optstring
    call    getopt
    test    al, al
    jz      .parsed
    cmp     al, 'f'
    jne     .usage
    mov     byte [opt_f], 1
    jmp     .options
.parsed:
    mov     rdi, [opt_envp]
    call    tz_init
    xor     edi, edi
    call    utmp_load
    jc      .failed
    mov     [count], rax
    mov     rax, [slurp_ptr]
    mov     [records], rax
    mov     qword [slurp_ptr], 0        ;keep these, and read the other file
    mov     qword [slurp_cap], 0
    mov     qword [slurp_len], 0
    mov     rdi, passwd
    call    open_in
    jc      .loaded
    mov     rdi, rax
    call    slurp
.loaded:
    cmp     byte [opt_f], 0
    jne     .start
    mov     rsi, headings
    call    out_str
.start:
    mov     rbx, [records]
    mov     r12, [count]
.next:
    dec     r12
    js      .done
    mov     r14, rbx
    add     rbx, UTMP_SIZE
    cmp     word [r14 + UT_TYPE_OFF], USER_PROCESS
    jne     .next
    call    wanted
    jne     .next
    lea     rsi, [r14 + UT_USER_OFF]
    mov     edx, UT_NAMESIZE
    mov     r8d, 8
    call    out_field
    mov     al, ' '
    call    out_byte
    call    full_name
    mov     r8d, 20
    call    out_field
    mov     al, ' '
    call    out_byte
    lea     rsi, [r14 + UT_LINE_OFF]
    mov     edx, UT_LINESIZE
    mov     r8d, 12
    call    out_field
    mov     al, ' '
    call    out_byte
    mov     edi, [r14 + UT_TV_OFF]
    call    local_time
    mov     rsi, s_when
    call    date_text
    mov     rsi, date_out
    call    out_str
    cmp     byte [r14 + UT_HOST_OFF], 0
    je      .end
    mov     al, ' '
    call    out_byte
    lea     rsi, [r14 + UT_HOST_OFF]
    mov     edx, UT_HOSTSIZE
    xor     r8d, r8d
    call    out_field
.end:
    mov     al, 10
    call    out_byte
    jmp     .next
.done:
    finish  0
.failed:
    finish  1
.usage:
    usage   1, "pinky [-f] [USER...]"

; wanted: ZF set when the record r14 is of one of the users asked for
wanted:
    mov     rdx, [opt_argv]
    mov     rax, [opt_idx]
    lea     rdx, [rdx + rax*8]
    cmp     qword [rdx], 0
    je      .out
.name:
    mov     rdi, [rdx]
    add     rdx, 8
    test    rdi, rdi
    jz      .none
    xor     ecx, ecx
.char:
    mov     al, [rdi + rcx]
    cmp     al, [r14 + UT_USER_OFF + rcx]
    jne     .name
    test    al, al
    jz      .out
    inc     ecx
    cmp     ecx, UT_NAMESIZE
    jb      .char
    cmp     byte [rdi + rcx], 0
    jne     .name
.out:
    ret
.none:
    or      al, 1
    ret

; full_name: the full name of the user of the record r14 -> rsi, rdx, from
; the first part of the fifth field in /etc/passwd
full_name:
    mov     rsi, [slurp_ptr]
    mov     rdi, rsi
    add     rdi, [slurp_len]
.line:
    cmp     rsi, rdi
    jae     .none
    xor     ecx, ecx
.char:
    cmp     rsi, rdi
    jae     .none
    mov     al, [rsi]
    cmp     al, ':'
    je      .named
    cmp     ecx, UT_NAMESIZE
    jae     .skip
    cmp     al, [r14 + UT_USER_OFF + rcx]
    jne     .skip
    inc     ecx
    inc     rsi
    jmp     .char
.named:
    cmp     ecx, UT_NAMESIZE
    jae     .found
    cmp     byte [r14 + UT_USER_OFF + rcx], 0
    je      .found
.skip:
    cmp     rsi, rdi
    jae     .none
    inc     rsi
    cmp     byte [rsi - 1], 10
    jne     .skip
    jmp     .line
.found:
    mov     ecx, 4
.field:
    cmp     rsi, rdi
    jae     .none
    mov     al, [rsi]
    inc     rsi
    cmp     al, 10
    je      .none
    cmp     al, ':'
    jne     .field
    dec     ecx
    jnz     .field
    mov     rdx, rsi
.length:
    cmp     rdx, rdi
    jae     .end
    mov     al, [rdx]
    cmp     al, ':'
    je      .end
    cmp     al, ','
    je      .end
    cmp     al, 10
    je      .end
    inc     rdx
    jmp     .length
.end:
    sub     rdx, rsi
    ret
.none:
    xor     edx, edx
    ret
