; src/hostid.asm -- hostid(1): print the host's 32-bit identifier in hex.
;
; Like gethostid(3): the first four bytes of /etc/hostid when that exists,
; otherwise the host's IPv4 address with its halves swapped. The address is
; looked up in /etc/hosts only (there is no DNS client here); a host missing
; from it is taken to be 127.0.1.1.

    %include "include/sysdefs.inc"

    %define PROG "hostid"

    %include "include/util.inc"
    %include "include/lines.inc"

section .bss
    id_bytes    resb 8
    uts         resb 390
    reader      resb LR_SIZE

section .rodata
    id_path     db HOSTID_PATH, 0
    hosts_path  db "/etc/hosts", 0
    hex_chars   db "0123456789abcdef"

section .text
global _start

_start:
    args_init
    mov     eax, SYS_OPEN
    mov     rdi, id_path
    xor     esi, esi
    xor     edx, edx
    syscall
    test    rax, rax
    js      .address
    mov     rdi, rax
    xor     eax, eax
    mov     rsi, id_bytes
    mov     edx, 4
    syscall
    cmp     rax, 4
    jne     .address
    mov     eax, [id_bytes]
    jmp     .print

.address:
    mov     r12d, 0x0101007f            ;127.0.1.1 in network byte order
    mov     eax, SYS_UNAME
    mov     rdi, uts
    syscall
    mov     eax, SYS_OPEN
    mov     rdi, hosts_path
    xor     esi, esi
    xor     edx, edx
    syscall
    test    rax, rax
    js      .swap
    mov     [reader + LR_FD], rax
.line:
    mov     rdi, reader
    call    lr_next
    jc      .swap
    lea     rbx, [rsi + rdx]            ;end of line
    call    parse_ipv4                  ;eax = address, rsi past it
    jc      .line
    mov     r13d, eax
.name:
    call    word_is_host
    jc      .line
    jne     .name
    mov     r12d, r13d
.swap:
    mov     eax, r12d
    rol     eax, 16

.print:
    mov     ebx, eax
    mov     r12d, 8
.digit:
    rol     ebx, 4
    mov     eax, ebx
    and     eax, 15
    mov     al, [hex_chars + rax]
    call    out_byte
    dec     r12d
    jnz     .digit
    mov     al, 10
    call    out_byte
    finish  0

; parse_ipv4: rsi = text ending at rbx -> eax = address in network byte order.
; CF set when the line does not start with one.
parse_ipv4:
    xor     eax, eax
    mov     r8d, 4
.part:
    xor     ecx, ecx
    xor     r9d, r9d                    ;digits in this part
.digit:
    cmp     rsi, rbx
    jae     .end
    movzx   edx, byte [rsi]
    sub     edx, '0'
    cmp     edx, 9
    ja      .end
    imul    ecx, ecx, 10
    add     ecx, edx
    cmp     ecx, 255
    ja      .bad
    inc     r9d
    inc     rsi
    jmp     .digit
.end:
    test    r9d, r9d
    jz      .bad
    shl     eax, 8
    or      eax, ecx
    dec     r8d
    jz      .out
    cmp     rsi, rbx
    jae     .bad
    cmp     byte [rsi], '.'
    jne     .bad
    inc     rsi
    jmp     .part
.out:
    bswap   eax
    clc
    ret
.bad:
    stc
    ret

; word_is_host: take the next word from rsi. CF set when there is none, ZF set
; when it is this host's node name.
word_is_host:
    cmp     rsi, rbx
    jae     .none
    mov     al, [rsi]
    cmp     al, '#'
    je      .none
    cmp     al, ' '
    ja      .word
    inc     rsi
    jmp     word_is_host
.word:
    mov     rdi, uts + 65               ;.nodename
    xor     edx, edx                    ;set on a mismatch
.cmp:
    cmp     rsi, rbx
    jae     .end
    mov     al, [rsi]
    cmp     al, ' '
    jbe     .end
    cmp     al, [rdi]
    je      .same
    mov     edx, 1
.same:
    cmp     byte [rdi], 0
    je      .hold
    inc     rdi
.hold:
    inc     rsi
    jmp     .cmp
.end:
    movzx   eax, byte [rdi]
    or      eax, edx
    clc
    ret
.none:
    stc
    ret
