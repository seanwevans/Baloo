; src/uudecode.asm -- uudecode(1): decode a file made by uuencode(1).
; Usage: uudecode [-o OUTFILE] [FILE]                   ("-" = stdin)
;   -o  write to OUTFILE rather than to the name in the file; "-" and
;       /dev/stdout are standard output
;
; Both formats are known, the old one and base64 (uuencode -m). What comes
; before the "begin" line is skipped, as it may be the header of a mail.

    %include "include/sysdefs.inc"

    %define PROG "uudecode"

    %include "include/util.inc"
    %include "include/permute.inc"
    %include "include/lines.inc"

    %define SYS_FCHMOD 91

section .bss
    reader      resb LR_SIZE
    in_name     resq 1
    out_name    resq 1
    out_fd      resq 1
    mode        resd 1
    base64      resb 1
    dec_table   resb 256

section .rodata
    optstring   db "o:", 0
    dash        db "-", 0
    stdout_name db "/dev/stdout", 0
    begin_old   db "begin "
    begin_64    db "begin-base64 "
    end_old     db "end"
    end_64      db "===="
    base64_table db BASE64_TABLE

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
    mov     rax, [opt_arg]
    mov     [out_name], rax
    jmp     .options
.parsed:
    call    next_arg
    test    rax, rax
    jnz     .input
    mov     rax, dash
.input:
    mov     [in_name], rax
    call    next_arg
    test    rax, rax
    jnz     .usage
    mov     rdi, [in_name]
    call    open_in
    jc      .failed
    mov     [reader + LR_FD], rax

.header:                                ;"begin MODE NAME"
    call    line
    jc      .nobegin
    mov     rdi, begin_old
    mov     ecx, 6
    call    starts
    je      .old
    mov     rdi, begin_64
    mov     ecx, 13
    call    starts
    jne     .header
    mov     byte [base64], 1
.old:
    lea     rbx, [rsi + rcx]            ;the mode
    lea     r12, [rsi + rdx]            ;the end of the line
    xor     eax, eax
.mode:
    cmp     rbx, r12
    jae     .header
    movzx   ecx, byte [rbx]
    inc     rbx
    cmp     ecx, ' '
    je      .name
    sub     ecx, '0'
    cmp     ecx, 7
    ja      .header
    lea     eax, [rcx + rax*8]
    jmp     .mode
.name:
    and     eax, 0o777
    mov     [mode], eax
    cmp     rbx, r12
    jae     .header
    cmp     byte [r12 - 1], 13
    jne     .terminate
    dec     r12
.terminate:
    mov     byte [r12], 0
    cmp     qword [out_name], 0
    jne     .open
    mov     rdi, r12                    ;the line will not stay
    sub     rdi, rbx
    inc     rdi
    push    rdi
    call    xalloc
    pop     rcx
    mov     [out_name], rax
    mov     rdi, rax
    mov     rsi, rbx
    rep     movsb

.open:
    mov     rdi, [out_name]
    mov     rsi, stdout_name
    call    streq
    mov     rdi, [out_name]
    mov     eax, STDOUT_FILENO
    je      .opened
    cmp     word [rdi], '-'
    je      .opened
    mov     eax, SYS_OPEN
    mov     esi, O_WRONLY | O_CREAT | O_TRUNC
    mov     edx, 0o666
    syscall
    test    rax, rax
    js      .outfail
.opened:
    mov     [out_fd], rax
    cmp     byte [base64], 0
    jne     decode_base64

.data:
    call    line
    jc      .noend
    mov     rdi, end_old
    mov     ecx, 3
    call    starts
    jne     .decode
    cmp     rdx, 3
    je      .complete
    cmp     byte [rsi + 3], 13
    je      .complete
.decode:
    test    rdx, rdx
    jz      .data
    lea     rbp, [rsi + rdx]            ;end of the line
    movzx   r12d, byte [rsi]
    sub     r12d, 32
    and     r12d, 63                    ;bytes on it
    inc     rsi
    mov     rdi, rsi                    ;decode in place
    mov     rbx, rsi
.group:
    test    r12d, r12d
    jle     .write
    xor     edx, edx
    mov     ecx, 4
.char:                                  ;spaces at the end may have been lost
    mov     eax, ' '
    cmp     rsi, rbp
    jae     .value
    movzx   eax, byte [rsi]
.value:
    inc     rsi
    sub     eax, 32
    and     eax, 63
    shl     edx, 6
    or      edx, eax
    dec     ecx
    jnz     .char
    bswap   edx
    shr     edx, 8
    mov     [rdi], edx                  ;at most one byte into what is read
    mov     eax, 3
    cmp     r12d, eax
    cmovl   eax, r12d
    add     rdi, rax
    sub     r12d, eax
    jmp     .group
.write:
    mov     rsi, rbx
    mov     rdx, rdi
    sub     rdx, rbx
    call    put
    jmp     .data

.complete:
    mov     rdi, [out_fd]
    cmp     rdi, STDOUT_FILENO
    je      .done
    mov     eax, SYS_FCHMOD
    mov     esi, [mode]
    syscall
    test    rax, rax
    js      .outfail
    mov     eax, SYS_CLOSE
    mov     rdi, [out_fd]
    syscall
    test    rax, rax
    js      .outfail
.done:
    finish  0
.outfail:
    mov     rdi, [out_name]
    call    warn_errno
.failed:
    finish  1
.nobegin:
    die     1, "no begin line"
.noend:
    die     1, "no end line, the input is incomplete"
.usage:
    usage   1, "uudecode [-o OUTFILE] [FILE]"

decode_base64:
    xor     ecx, ecx
    mov     rdi, dec_table
    mov     al, 0xFF
    mov     ecx, 256
    rep     stosb
.fill:
    movzx   eax, byte [base64_table + rcx]
    mov     [dec_table + rax], cl
    inc     ecx
    cmp     ecx, 64
    jb      .fill
    xor     r12d, r12d                  ;bits
    xor     r13d, r13d                  ;their number
.line:
    call    line
    jc      _start.noend
    mov     rdi, end_64
    mov     ecx, 4
    call    starts
    je      _start.complete
    lea     rbp, [rsi + rdx]
    mov     rdi, rsi
    mov     rbx, rsi
.char:
    cmp     rsi, rbp
    jae     .write
    movzx   eax, byte [rsi]
    inc     rsi
    cmp     al, '='                     ;what is left is padding
    je      .pad
    movzx   eax, byte [dec_table + rax]
    cmp     al, 0xFF
    je      .char
    shl     r12d, 6
    or      r12d, eax
    add     r13d, 6
    cmp     r13d, 8
    jb      .char
    sub     r13d, 8
    mov     eax, r12d
    mov     ecx, r13d
    shr     eax, cl
    mov     [rdi], al
    inc     rdi
    jmp     .char
.pad:
    xor     r12d, r12d
    xor     r13d, r13d
    jmp     .char
.write:
    mov     rsi, rbx
    mov     rdx, rdi
    sub     rdx, rbx
    call    put
    jmp     .line

; line: the next line -> rsi, rdx; CF set at the end
line:
    mov     rdi, reader
    call    lr_next
    jnc     .out
    mov     rax, [reader + LR_ERR]
    test    rax, rax
    jz      .end
    mov     rdi, [in_name]
    call    warn_errno
    finish  1
.end:
    stc
.out:
    ret

; starts: ZF set when the line rsi, rdx starts with the rcx bytes at rdi
starts:
    cmp     rdx, rcx
    jb      .out                        ;ZF is clear
    push    rsi
    push    rcx
    repe    cmpsb
    pop     rcx
    pop     rsi
.out:
    ret

put:
    mov     rdi, [out_fd]
    call    write_all
    jnc     .out
    mov     rdi, [out_name]
    call    warn_errno
    finish  1
.out:
    ret
