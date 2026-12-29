; src/head.asm -- head(1): print the first part of files.
; Usage: head [-qv] [-n [-]LINES | -c [-]BYTES | -LINES] [FILE...]
;   -n, -c  how many lines (default 10) or bytes; with a "-", everything but
;           that many at the end. The last of the two wins.
;   -v, -q  always or never print headers (default: with several files)
;
; No more is taken from standard input than is printed, so that the command
; after this one in a script gets the rest: input that can seek is moved back,
; other input is read byte by byte.

    %include "include/sysdefs.inc"

    %define PROG "head"

    %include "include/util.inc"
    %include "include/window.inc"
    %include "include/permute.inc"
    %include "include/size.inc"

    %define BUFFER_SIZE 65536
    %define SEEK_CUR 1

section .bss
    buffer      resb BUFFER_SIZE
    count       resq 1
    bytes       resb 1                  ;count bytes, not lines
    but_last    resb 1
    headers     resb 1
    not_first   resb 1
    status      resb 1

section .rodata
    optstring   db "0123456789c:n:qv", 0
    dash        db "-", 0
    stdin_name  db "standard input", 0
    before      db "==> ", 0
    after       db " <==", 10, 0

section .text
global _start

_start:
    args_init
    mov     qword [count], 10
.options:
    mov     rdi, optstring
    call    getopt_any
    test    al, al
    jz      .parsed
    mov     rdi, [opt_arg]
    cmp     al, 'q'
    je      .headers
    cmp     al, 'v'
    je      .headers
    cmp     al, 'n'
    je      .lines
    cmp     al, 'c'
    jne     .digits
    mov     byte [bytes], 1
    jmp     .count
.lines:
    mov     byte [bytes], 0
.count:
    mov     byte [but_last], 0
    cmp     byte [rdi], '-'
    jne     .size
    mov     byte [but_last], 1
    inc     rdi
.size:
    call    parse_size
    jc      .badcount
    mov     [count], rax
    jmp     .options
.digits:                                ;"-NUM": getopt gives the digits singly
    movzx   eax, al
    sub     eax, '0'
    cmp     eax, 9
    ja      .usage
.digit:
    mov     rsi, [opt_pos]
    test    rsi, rsi
    jz      .short
    movzx   ecx, byte [rsi]
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .badcount
    imul    rax, 10
    jo      .badcount
    add     rax, rcx
    js      .badcount
    inc     rsi
    xor     edx, edx
    cmp     byte [rsi], 0
    cmove   rsi, rdx
    mov     [opt_pos], rsi
    jmp     .digit
.short:
    mov     [count], rax
    mov     byte [bytes], 0
    mov     byte [but_last], 0
    jmp     .options
.headers:
    mov     [headers], al
    jmp     .options

.parsed:
    call    next_arg
    mov     r12, rax                    ;current file
    call    next_arg
    mov     r13, rax                    ;the one after
    test    r12, r12
    jnz     .several
    mov     r12, dash
.several:
    cmp     byte [headers], 0
    jne     .file
    test    r13, r13
    setz    al
    lea     eax, [rax + rax*4]          ;'q' for a single file, 'v' otherwise
    mov     ecx, 'v'
    sub     ecx, eax
    mov     [headers], cl
.file:
    mov     rdi, r12
    call    open_in
    jc      .failed
    mov     rbx, rax
    cmp     byte [headers], 'v'
    jne     .copy
    cmp     byte [not_first], 0
    je      .header
    mov     al, 10
    call    out_byte
.header:
    mov     byte [not_first], 1
    mov     rsi, before
    call    out_str
    mov     rsi, r12
    cmp     word [r12], '-'
    jne     .named
    mov     rsi, stdin_name
.named:
    call    out_str
    mov     rsi, after
    call    out_str
.copy:
    cmp     byte [but_last], 0
    jne     .shorten
    call    copy_first
    jmp     .copied
.shorten:
    call    copy_but_last
.copied:
    test    rax, rax
    jns     .close
    mov     rdi, r12
    call    warn_errno
    mov     byte [status], 1
.close:
    mov     rdi, rbx
    call    close_in
    jmp     .next
.failed:
    mov     byte [status], 1
.next:
    mov     r12, r13
    test    r12, r12
    jz      .done
    call    next_arg
    mov     r13, rax
    jmp     .file
.done:
    movzx   edi, byte [status]
    jmp     finish_rdi
.badcount:
    die     1, "invalid number"
.usage:
    usage   1, "head [-qv] [-n LINES | -c BYTES] [FILE...]"

; copy_first: print the first [count] lines or bytes of rbx -> rax < 0 when
; reading fails
copy_first:
    push    r12
    push    r13
    push    r14
    mov     r12, [count]
    mov     eax, SYS_LSEEK
    mov     rdi, rbx
    xor     esi, esi
    mov     edx, SEEK_CUR
    syscall
    mov     r13d, BUFFER_SIZE           ;how much to read at a time
    test    rax, rax
    jns     .read
    cmp     byte [bytes], 0
    jne     .read
    mov     r13d, 1
.read:
    test    r12, r12
    jz      .done
    cmp     byte [bytes], 0
    je      .sized
    cmp     r13, r12
    jbe     .sized
    mov     r13, r12
.sized:
    xor     eax, eax
    mov     rdi, rbx
    mov     rsi, buffer
    mov     rdx, r13
    syscall
    cmp     rax, -EINTR
    je      .sized
    test    rax, rax
    jle     .out
    mov     r14, rax
    mov     rdx, rax
    cmp     byte [bytes], 0
    je      .scan
    sub     r12, rax
    jmp     .print
.scan:                                  ;up to the last newline wanted
    mov     rdi, buffer
    mov     rcx, r14
.line:
    mov     al, 10
    repne   scasb
    jne     .print
    dec     r12
    jz      .enough
    test    rcx, rcx
    jnz     .line
    jmp     .print
.enough:
    mov     rdx, rdi
    sub     rdx, buffer
.print:
    push    rdx
    mov     rsi, buffer
    call    out_buf
    pop     rdx
    cmp     r13, 1
    jne     .excess
    cmp     byte [buffer], 10           ;input arriving slowly is shown by line
    jne     .read
    call    out_flush
    jmp     .read
.excess:
    mov     rsi, rdx                    ;give back what was not printed
    sub     rsi, r14
    jz      .read
    mov     eax, SYS_LSEEK
    mov     rdi, rbx
    mov     edx, SEEK_CUR
    syscall
    jmp     .read
.done:
    xor     eax, eax
.out:
    pop     r14
    pop     r13
    pop     r12
    ret

; Retain only the last N units. A byte following N complete lines starts
; another line, even if that line never gets a final newline.
copy_but_last:
    push    r12
    push    r13
    push    r14
    xor     r12d, r12d                  ;first retained byte
    xor     r13d, r13d                  ;end of input so far
    xor     r14d, r14d                  ;retained newlines
.read:
    mov     rdi, rbx
    mov     rsi, r12
    mov     rdx, r13
    call    window_read
    test    rax, rax
    jle     .out
    mov     r12, rsi
    mov     r13, rdx
    cmp     qword [count], 0
    je      .emit
    cmp     byte [bytes], 0
    je      .lines
    sub     rdx, rsi
    sub     rdx, [count]
    jbe     .read
    add     rdx, rsi
    jmp     .emit
.lines:
    mov     rdx, rsi
.scan:
    cmp     r14, [count]
    jb      .keep
.drop:
    inc     rdx
    cmp     byte [rdx - 1], 10
    jne     .drop
    dec     r14
.keep:
    cmp     byte [rcx], 10
    jne     .next
    inc     r14
.next:
    inc     rcx
    cmp     rcx, r13
    jb      .scan
.emit:
    mov     r12, rdx
    sub     rdx, rsi
    jz      .read
    call    out_buf
    call    out_flush
    jmp     .read
.out:
    pop     r14
    pop     r13
    pop     r12
    ret
