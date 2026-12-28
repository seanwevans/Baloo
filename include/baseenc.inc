; include/baseenc.inc -- the encoder and decoder behind base32, base64, baseenc.
;
; Usage: PROG [-di] [-w COLS] [FILE]
;   -d, --decode          decode instead of encoding
;   -i, --ignore-garbage  when decoding, skip bytes outside the alphabet
;   -w, --wrap=COLS       break encoded lines after COLS (default 76, 0 never)
;
; Define PROG and one of the BE_* tables below as BE_DEFAULT before including
; this file; with BE_CHOOSE defined there is no default, and an option such as
; --base32hex selects the encoding. Input is a stream of any length.

    %include "include/util.inc"

    %define BE_BITS 0                   ;bits per character
    %define BE_GROUP 1                  ;characters per padded group, 0 for none
    %define BE_ALPHABET 2

    %define BE_BUFSIZE 65536

section .bss
    be_buf      resb BE_BUFSIZE
    be_values   resb 256                ;character -> value, 0xFF when invalid
    be_name     resq 1
    be_wrap     resq 1
    be_col      resq 1
    be_fd       resq 1
    be_bits     resq 1
    be_group    resq 1
    be_mask     resq 1
    be_table    resq 1
    be_pads     resq 1
    be_decode   resb 1
    be_ignore   resb 1

section .rodata
    be_optstring db "diw:", 0
    be_dash     db "-", 0
    be_o_decode db "--decode", 0
    be_o_ignore db "--ignore-garbage", 0
    be_o_wrap   db "--wrap="
    be_o_wrap_len equ $ - be_o_wrap

BE_BASE64:
    db 6, 4, "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
BE_BASE64URL:
    db 6, 4, "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
BE_BASE32:
    db 5, 8, "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567"
BE_BASE32HEX:
    db 5, 8, "0123456789ABCDEFGHIJKLMNOPQRSTUV"
BE_BASE16:
    db 4, 0, "0123456789ABCDEF"
BE_BASE2MSBF:
    db 1, 0, "01"

    %ifdef BE_CHOOSE
    be_o_64     db "--base64", 0
    be_o_64url  db "--base64url", 0
    be_o_32     db "--base32", 0
    be_o_32hex  db "--base32hex", 0
    be_o_16     db "--base16", 0
    be_o_2      db "--base2msbf", 0
be_choices:
    dq be_o_64, BE_BASE64, be_o_64url, BE_BASE64URL, be_o_32, BE_BASE32
    dq be_o_32hex, BE_BASE32HEX, be_o_16, BE_BASE16, be_o_2, BE_BASE2MSBF, 0
    %endif

section .text
global _start

_start:
    args_init
    mov     qword [be_wrap], 76
    %ifndef BE_CHOOSE
    mov     qword [be_table], BE_DEFAULT
    %endif
.options:
    cmp     qword [opt_pos], 0
    jne     .short
    mov     rcx, [opt_idx]              ;a long option?
    cmp     rcx, [opt_argc]
    jge     .short
    mov     rax, [opt_argv]
    mov     rbx, [rax + rcx*8]
    cmp     word [rbx], "--"
    jne     .short
    cmp     byte [rbx + 2], 0
    je      .short
    inc     qword [opt_idx]
    mov     rdi, rbx
    mov     rsi, be_o_decode
    call    streq
    je      .decoding
    mov     rdi, rbx
    mov     rsi, be_o_ignore
    call    streq
    je      .ignoring
    mov     rdi, rbx
    mov     rsi, be_o_wrap
    mov     ecx, be_o_wrap_len
    repe    cmpsb
    je      .wrap
    %ifdef BE_CHOOSE
    mov     r12, be_choices
.choice:
    mov     rsi, [r12]
    test    rsi, rsi
    jz      .usage
    mov     rdi, rbx
    call    streq
    je      .chosen
    add     r12, 16
    jmp     .choice
.chosen:
    mov     rax, [r12 + 8]
    mov     [be_table], rax
    jmp     .options
    %else
    jmp     .usage
    %endif
.short:
    mov     rdi, be_optstring
    call    getopt
    test    al, al
    jz      .parsed
    cmp     al, 'd'
    je      .decoding
    cmp     al, 'i'
    je      .ignoring
    cmp     al, 'w'
    jne     .usage
    mov     rdi, [opt_arg]
.wrap:
    call    parse_uint
    jc      .badwrap
    mov     [be_wrap], rax
    jmp     .options
.decoding:
    mov     byte [be_decode], 1
    jmp     .options
.ignoring:
    mov     byte [be_ignore], 1
    jmp     .options

.parsed:
    cmp     qword [be_table], 0
    je      .noencoding
    call    next_arg
    test    rax, rax
    jnz     .file
    mov     rax, be_dash
.file:
    mov     [be_name], rax
    call    next_arg
    test    rax, rax
    jnz     .usage
    mov     rdi, [be_name]
    call    open_in
    jc      .failed
    mov     [be_fd], rax

    mov     rsi, [be_table]
    movzx   ecx, byte [rsi + BE_BITS]
    mov     [be_bits], rcx
    mov     eax, 1
    shl     eax, cl
    mov     r8d, eax                    ;characters in the alphabet
    dec     eax
    mov     [be_mask], rax
    movzx   eax, byte [rsi + BE_GROUP]
    mov     [be_group], rax
    add     rsi, BE_ALPHABET
    mov     [be_table], rsi
    mov     rdi, be_values
    mov     ecx, 256
    mov     al, 0xFF
    rep     stosb
.value:
    movzx   eax, byte [rsi + rcx]
    mov     [be_values + rax], cl
    inc     ecx
    cmp     ecx, r8d
    jb      .value

; r12 = bits not yet written, r13 = how many, r14 = characters in the group,
; r15 = cursor, rbx = end of the buffer
    xor     r12d, r12d
    xor     r13d, r13d
    xor     r14d, r14d
.read:
    xor     eax, eax
    mov     rdi, [be_fd]
    mov     rsi, be_buf
    mov     edx, BE_BUFSIZE
    syscall
    cmp     rax, -EINTR
    je      .read
    test    rax, rax
    js      .unreadable
    jz      .eof
    mov     r15, be_buf
    lea     rbx, [r15 + rax]
    cmp     byte [be_decode], 0
    jne     .decode

.encode:
    movzx   eax, byte [r15]
    inc     r15
    shl     r12, 8
    or      r12, rax
    add     r13, 8
.chars:
    cmp     r13, [be_bits]
    jb      .encoded
    sub     r13, [be_bits]
    mov     rax, r12
    mov     rcx, r13
    shr     rax, cl
    call    be_char
    jmp     .chars
.encoded:
    cmp     r15, rbx
    jb      .encode
    jmp     .read

.decode:
    movzx   eax, byte [r15]
    inc     r15
    movzx   edx, byte [be_values + rax]
    cmp     dl, 0xFF
    je      .other
    cmp     qword [be_pads], 0          ;nothing may follow padding in a group
    jne     .invalid
    mov     rcx, [be_bits]
    shl     r12, cl
    or      r12, rdx
    add     r13, rcx
    inc     r14
    cmp     r13, 8
    jb      .full
    sub     r13, 8
    mov     rax, r12
    mov     rcx, r13
    shr     rax, cl
    call    out_byte
.full:
    cmp     r14, [be_group]
    jne     .decoded
.reset:
    xor     r12d, r12d
    xor     r13d, r13d
    xor     r14d, r14d
    mov     qword [be_pads], 0
    jmp     .decoded
.other:
    cmp     al, 10
    je      .decoded
    cmp     al, '='
    jne     .garbage
    cmp     qword [be_group], 0
    je      .garbage
    cmp     qword [be_pads], 0
    jne     .pad
    mov     rax, r14                    ;padding has to follow a whole byte...
    imul    rax, [be_bits]
    cmp     rax, 8
    jb      .invalid
    cmp     r13, [be_bits]              ;...that needed the last character
    jae     .invalid
.pad:
    inc     qword [be_pads]
    inc     r14
    cmp     r14, [be_group]
    je      .reset
    jmp     .decoded
.garbage:
    cmp     byte [be_ignore], 0
    je      .invalid
.decoded:
    cmp     r15, rbx
    jb      .decode
    jmp     .read

.eof:
    cmp     byte [be_decode], 0
    jne     .decode_eof
    test    r13, r13
    jz      .pad_out
    mov     rcx, [be_bits]              ;left-align the last few bits
    sub     rcx, r13
    mov     rax, r12
    shl     rax, cl
    call    be_char
.pad_out:
    cmp     qword [be_group], 0
    je      .newline
.padding:
    mov     rax, r14
    xor     edx, edx
    div     qword [be_group]
    test    rdx, rdx
    jz      .newline
    mov     al, '='
    call    be_put
    jmp     .padding
.newline:
    cmp     qword [be_wrap], 0
    je      .done
    cmp     qword [be_col], 0
    je      .done
    mov     al, 10
    call    out_byte
.done:
    finish  0
.decode_eof:
    cmp     qword [be_group], 0         ;without groups, only whole bytes count
    je      .whole
    test    r14, r14
    jz      .done
    jmp     .invalid
.whole:
    test    r13, r13
    jz      .done
.invalid:
    die     1, "invalid input"
.unreadable:
    mov     rdi, [be_name]
    call    warn_errno
.failed:
    finish  1
.badwrap:
    die     1, "invalid wrap size"
.noencoding:
    die     1, "missing encoding type, such as --base64"
.usage:
    %ifdef BE_CHOOSE
    usage   1, "baseenc ENCODING [-di] [-w COLS] [FILE]"
    %else
    usage   1, {PROG, " [-di] [-w COLS] [FILE]"}
    %endif

; be_char: write the character for the low bits of rax
be_char:
    and     eax, [be_mask]
    add     rax, [be_table]
    mov     al, [rax]
; be_put: write al, breaking the line first when it is full
be_put:
    mov     rcx, [be_wrap]
    test    rcx, rcx
    jz      .put
    cmp     [be_col], rcx
    jb      .put
    mov     qword [be_col], 0
    push    rax
    mov     al, 10
    call    out_byte
    pop     rax
.put:
    inc     qword [be_col]
    inc     r14
    jmp     out_byte
