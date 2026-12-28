; include/digest.inc -- the command line shared by the *sum digest utilities.
;
; Usage: PROG [-bt] [FILE...]            print "HEX  NAME" for each file
;        PROG -c [--status] [--quiet] [LIST...]   verify such lines
;
; "-", or no operand, is standard input. Options may follow operands.
;
; The including file defines PROG, DG_LEN (digest bytes) and DG_BLOCK (block
; bytes) and supplies:
;   digest_init     set up the state
;   digest_block    fold the DG_BLOCK bytes at dg_blk into the state
;   digest_final    finish; dg_blk holds [dg_fill] leftover bytes. The digest
;                   goes to dg_out. MD-style hashes use the md_pad macro here.
; These may clobber anything but rbx, rbp and r12-r15. Defining DG_VARLEN adds
; "-l BITS" (b2sum).

    %include "include/util.inc"
    %include "include/lines.inc"

    %define DG_RBUF 65536
    %define DG_NAME_MAX 4096

; md_pad LENGTH_BYTES, be|le: append 0x80, zeros, and the message bit length.
    %macro md_pad 2
    mov     al, 0x80
    call    dg_byte
%%zero:
    cmp     qword [dg_fill], DG_BLOCK - %1
    je      %%length
    xor     eax, eax
    call    dg_byte
    jmp     %%zero
%%length:
    mov     qword [dg_blk + DG_BLOCK - %1], 0
    mov     rax, [dg_total]
    shl     rax, 3
    %ifidn %2, be
    bswap   rax
    %endif
    mov     [dg_blk + DG_BLOCK - 8], rax
    call    digest_block
    %endmacro

section .bss
    dg_blk      resb DG_BLOCK
    dg_fill     resq 1
    dg_total    resq 1                  ;message length in bytes
    dg_out      resb 64
    dg_hex      resb 128
    dg_len      resq 1                  ;digest bytes in use
    dg_check    resb 1
    dg_status   resb 1
    dg_quiet    resb 1
    dg_failed   resq 1                  ;exit status
    dg_good     resq 1                  ;well-formed lines in the current list
    dg_bad      resq 1                  ;lines that did not match
    dg_badread  resq 1
    dg_name     resb DG_NAME_MAX
    dg_reader   resb LR_SIZE
    dg_rbuf     resb DG_RBUF

section .rodata
    dg_hexchars     db "0123456789abcdef"
    dg_dash         db "-", 0
    dg_two          db "  ", 0
    dg_ok           db ": OK", 10, 0
    dg_fail         db ": FAILED", 10, 0
    dg_failopen     db ": FAILED open or read", 10, 0
    dg_l_check      db "--check", 0
    dg_l_status     db "--status", 0
    dg_l_quiet      db "--quiet", 0
    dg_l_binary     db "--binary", 0
    dg_l_text       db "--text", 0
    dg_noformat     db ": no properly formatted checksum lines found", 10, 0

section .text
global _start

_start:
    args_init
    mov     qword [dg_len], DG_LEN
    xor     ebx, ebx                    ;operands seen

; the first pass takes the options, the second the operands
    call    dg_options
    mov     qword [opt_idx], 1
    xor     r14d, r14d                  ;set once "--" has gone by
.operand:
    call    next_arg
    test    rax, rax
    jz      .none
    mov     r12, rax
    test    r14, r14
    jnz     .take
    cmp     byte [r12], '-'
    jne     .take
    cmp     byte [r12 + 1], 0
    je      .take
    cmp     word [r12 + 1], '-'
    jne     .skip
    inc     r14
    jmp     .operand
.skip:
    %ifdef DG_VARLEN
    cmp     word [r12 + 1], 'l'         ;"-l BITS" takes the next word with it
    jne     .operand
    call    next_arg
    %endif
    jmp     .operand
.take:
    inc     ebx
    mov     rdi, r12
    call    dg_operand
    jmp     .operand
.none:
    test    ebx, ebx
    jnz     .done
    mov     rdi, dg_dash
    call    dg_operand
.done:
    finish  [dg_failed]

dg_options:
    call    next_arg
    test    rax, rax
    jz      .out
    mov     r12, rax
    cmp     byte [r12], '-'
    jne     dg_options
    cmp     word [r12 + 1], '-'
    je      .out
    cmp     byte [r12 + 1], '-'
    je      .long
.short:
    inc     r12
    mov     al, [r12]
    test    al, al
    jz      dg_options
    cmp     al, 'b'
    je      .short
    cmp     al, 't'
    je      .short
    %ifdef DG_VARLEN
    cmp     al, 'l'
    je      .length
    %endif
    cmp     al, 'c'
    jne     .bad
    mov     byte [dg_check], 1
    jmp     .short
    %ifdef DG_VARLEN
.length:
    lea     rdi, [r12 + 1]
    cmp     byte [rdi], 0
    jne     .bits
    call    next_arg
    test    rax, rax
    jz      .bad
    mov     rdi, rax
.bits:
    call    parse_uint
    jc      .badlen
    test    al, 7
    jnz     .badlen
    shr     rax, 3
    jz      .full
    cmp     rax, DG_LEN
    ja      .badlen
    mov     [dg_len], rax
    jmp     dg_options
.full:
    mov     qword [dg_len], DG_LEN
    jmp     dg_options
.badlen:
    die     1, "invalid length: need a multiple of 8, at most 512"
    %endif
.long:
    mov     rsi, r12
    mov     rdi, dg_l_check
    call    streq
    mov     rcx, dg_check
    je      .set
    mov     rdi, dg_l_status
    call    streq
    mov     rcx, dg_status
    je      .set
    mov     rdi, dg_l_quiet
    call    streq
    mov     rcx, dg_quiet
    je      .set
    mov     rdi, dg_l_binary
    call    streq
    je      dg_options
    mov     rdi, dg_l_text
    call    streq
    je      dg_options
.bad:
    %ifdef DG_VARLEN
    usage   1, {PROG, " [-bct] [-l BITS] [--status] [--quiet] [FILE...]"}
    %else
    usage   1, {PROG, " [-bct] [--status] [--quiet] [FILE...]"}
    %endif
.set:
    mov     byte [rcx], 1
    jmp     dg_options
.out:
    ret

; dg_operand: rdi = file to hash, or list to verify
dg_operand:
    push    r12
    mov     r12, rdi
    cmp     byte [dg_check], 0
    jne     .list
    call    dg_file
    jc      .fail
    mov     rsi, dg_hex
    mov     rdx, [dg_len]
    add     rdx, rdx
    call    out_buf
    mov     rsi, dg_two
    call    out_str
    mov     rsi, r12
    call    out_str
    mov     al, 10
    call    out_byte
.out:
    pop     r12
    ret
.fail:
    mov     qword [dg_failed], 1
    pop     r12
    ret
.list:
    call    open_in
    jc      .fail
    push    rax
    mov     rdi, [dg_reader + LR_BUF]   ;keep the buffer, reset the rest
    mov     rsi, [dg_reader + LR_CAP]
    push    rdi
    push    rsi
    mov     rdi, dg_reader
    mov     ecx, LR_SIZE / 8
    xor     eax, eax
    rep     stosq
    pop     qword [dg_reader + LR_CAP]
    pop     qword [dg_reader + LR_BUF]
    pop     qword [dg_reader + LR_FD]
    mov     qword [dg_good], 0
.line:
    mov     rdi, dg_reader
    call    lr_next
    jc      .listed
    call    dg_verify
    jmp     .line
.listed:
    mov     rax, [dg_reader + LR_ERR]
    test    rax, rax
    jz      .read_ok
    mov     rdi, r12
    call    warn_errno
    mov     qword [dg_failed], 1
.read_ok:
    mov     rdi, [dg_reader + LR_FD]
    call    close_in
    cmp     qword [dg_good], 0
    jne     .out
    mov     qword [dg_failed], 1
    mov     rsi, util_prog
    call    err_str
    mov     rsi, util_colon
    call    err_str
    mov     rsi, r12
    call    err_str
    mov     rsi, dg_noformat
    call    err_str
    jmp     .out

; dg_verify: rsi, rdx = one "HEX  NAME" line. Lines that are not are ignored.
dg_verify:
    push    rbx
    push    r12
    push    r13
    mov     rbx, rsi                    ;expected digest
    lea     r13, [rsi + rdx]            ;end of the line
    mov     r12, rsi
.hex:
    cmp     r12, r13
    jae     .out
    mov     al, [r12]
    cmp     al, ' '
    je      .space
    cmp     al, 9
    je      .space
    cmp     al, '0'
    jb      .out
    cmp     al, '9'
    jbe     .digit
    or      al, 0x20
    cmp     al, 'a'
    jb      .out
    cmp     al, 'f'
    ja      .out
    mov     [r12], al                   ;compare without regard to case
.digit:
    inc     r12
    jmp     .hex
.space:
    mov     rcx, r12
    sub     rcx, rbx                    ;hex digits
    %ifdef DG_VARLEN
    test    ecx, 1
    jnz     .out
    shr     rcx, 1
    jz      .out
    cmp     rcx, DG_LEN
    ja      .out
    mov     [dg_len], rcx
    %else
    cmp     rcx, DG_LEN * 2
    jne     .out
    %endif
    inc     r12
    cmp     r12, r13
    jae     .out
    cmp     byte [r12], ' '             ;the second column is the mode
    je      .mode
    cmp     byte [r12], '*'
    jne     .name
.mode:
    inc     r12
.name:
    mov     rcx, r13
    sub     rcx, r12
    jbe     .out
    cmp     rcx, DG_NAME_MAX
    jae     .out
    mov     rsi, r12
    mov     rdi, dg_name
    rep     movsb
    mov     byte [rdi], 0
    inc     qword [dg_good]
    mov     rdi, dg_name
    call    dg_file
    mov     r13, dg_failopen
    jc      .mismatch
    mov     rsi, rbx
    mov     rdi, dg_hex
    mov     rcx, [dg_len]
    add     rcx, rcx
    repe    cmpsb
    mov     r13, dg_fail
    jne     .mismatch
    mov     r13, dg_ok
    cmp     byte [dg_quiet], 0
    jne     .out
    jmp     .report
.mismatch:
    mov     qword [dg_failed], 1
.report:
    cmp     byte [dg_status], 0
    jne     .out
    mov     rsi, dg_name
    call    out_str
    mov     rsi, r13
    call    out_str
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret

; dg_file: rdi = path -> dg_hex. CF set, with the reason reported, on failure.
dg_file:
    push    rbx
    push    r12
    push    r13
    push    r14
    mov     r12, rdi
    call    open_in
    jc      .out
    mov     rbx, rax
    mov     qword [dg_fill], 0
    mov     qword [dg_total], 0
    call    digest_init
.read:
    xor     eax, eax
    mov     rdi, rbx
    mov     rsi, dg_rbuf
    mov     edx, DG_RBUF
    syscall
    cmp     rax, -EINTR
    je      .read
    test    rax, rax
    js      .bad
    jz      .eof
    add     [dg_total], rax
    mov     r13, dg_rbuf
    mov     r14, rax
; A full block is only folded in once more data turns up, because BLAKE2 has
; to treat the last block differently.
.feed:
    cmp     qword [dg_fill], DG_BLOCK
    jne     .room
    call    digest_block
    mov     qword [dg_fill], 0
.room:
    mov     rdi, [dg_fill]
    mov     ecx, DG_BLOCK
    sub     rcx, rdi
    cmp     rcx, r14
    cmova   rcx, r14
    add     [dg_fill], rcx
    sub     r14, rcx
    add     rdi, dg_blk
    mov     rsi, r13
    add     r13, rcx
    rep     movsb
    test    r14, r14
    jnz     .feed
    jmp     .read
.eof:
    mov     rdi, rbx
    call    close_in
    call    digest_final
    xor     ecx, ecx
.hex:
    movzx   eax, byte [dg_out + rcx]
    mov     edx, eax
    shr     eax, 4
    and     edx, 15
    mov     al, [dg_hexchars + rax]
    mov     ah, [dg_hexchars + rdx]
    mov     [dg_hex + rcx*2], ax
    inc     ecx
    cmp     ecx, [dg_len]
    jb      .hex
    clc
    jmp     .out
.bad:
    push    rax
    mov     rdi, rbx
    call    close_in
    pop     rax
    mov     rdi, r12
    call    warn_errno
    stc
.out:
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; dg_byte: append al to the block, folding it in first when it is full
dg_byte:
    cmp     qword [dg_fill], DG_BLOCK
    jne     .store
    push    rax
    call    digest_block
    pop     rax
    mov     qword [dg_fill], 0
.store:
    mov     rcx, [dg_fill]
    mov     [dg_blk + rcx], al
    inc     qword [dg_fill]
    ret
