; src/csplit.asm -- csplit(1): split a file at certain lines.
; Usage: csplit [-ksz] [-f PREFIX] [-n DIGITS] FILE PATTERN...
;   PATTERN  N         split before line N
;            /BRE/[K]  split before the next line that matches, or K lines
;                      after (+K) or before (-K) that
;            %BRE%[K]  the same, but leave out the lines up to there
;            {N}, {*}  repeat the last pattern N times, or while it matches
;   -f  names start with PREFIX instead of xx
;   -n  and end in that many digits instead of two
;   -k  keep files after an error
;   -s  do not print the sizes of files
;   -z  leave out empty files
;
; See include/regex.inc for the regular expressions.

    %include "include/sysdefs.inc"

    %define PROG "csplit"

    %include "include/util.inc"
    %include "include/permute.inc"
    %include "include/slurp.inc"
    %include "include/regex.inc"

    %define PATHCAP 4096

section .bss
    prefix      resq 1
    digits      resq 1
    file        resq 1
    starts      resq 1                  ;where each line starts, and the end
    nlines      resq 1
    first       resq 1                  ;the first line not used yet, from 1
    current     resq 1                  ;searches start after this line
    files       resq 1                  ;number of files made
    out_fd      resq 1
    opt_k       resb 1
    opt_s       resb 1
    opt_z       resb 1
; a pattern
    kind        resb 1                  ;'N', '/' or '%'
    text        resq 1                  ;for messages
    number      resq 1                  ;N or K
    regex       resq 1
    repeat      resq 1                  ;-1 for {*}
    path        resb PATHCAP + 8

section .rodata
    optstring   db "f:kn:sz", 0
    xx          db "xx", 0

section .text
global _start

; r12 = next pattern
_start:
    args_init
    mov     qword [prefix], xx
    mov     qword [digits], 2
.options:
    mov     rdi, optstring
    call    getopt_any
    test    al, al
    jz      .parsed
    mov     rdi, [opt_arg]
    cmp     al, 'f'
    je      .prefix
    cmp     al, 'n'
    je      .digits
    mov     rcx, opt_k
    cmp     al, 'k'
    je      .flag
    mov     rcx, opt_s
    cmp     al, 's'
    je      .flag
    mov     rcx, opt_z
    cmp     al, 'z'
    jne     .usage
.flag:
    mov     byte [rcx], 1
    jmp     .options
.prefix:
    mov     [prefix], rdi
    jmp     .options
.digits:
    call    parse_uint
    jc      .baddigits
    cmp     rax, 255
    ja      .baddigits
    mov     [digits], rax
    jmp     .options
.parsed:
    call    next_arg
    test    rax, rax
    jz      .usage
    mov     [file], rax
    mov     rax, [opt_idx]
    mov     rcx, [opt_argv]
    lea     r12, [rcx + rax*8]
    cmp     qword [r12], 0
    je      .usage

    push    r12                         ;are they all valid?
    xor     r13d, r13d                  ;the last line number
.check:
    cmp     qword [r12], 0
    je      .checked
    call    parse_pattern
    cmp     byte [kind], 'N'
    jne     .check
    cmp     r13, [number]
    ja      .backwards
    mov     r13, [number]
    jmp     .check
.checked:
    pop     r12

    mov     rdi, [file]
    call    open_in
    jc      .failed
    mov     rdi, rax
    call    slurp
    mov     rax, [slurp_err]
    test    rax, rax
    js      .unreadable
    call    find_lines
    mov     qword [first], 1
.pattern:
    cmp     qword [r12], 0
    je      .rest
    call    parse_pattern
    xor     r13d, r13d                  ;repetition
.again:
    cmp     byte [kind], 'N'
    je      .number
    call    split_at_match
    jmp     .repeat
.number:
    lea     rax, [r13 + 1]
    mul     qword [number]
    jo      out_of_range
    cmp     rax, [nlines]
    ja      out_of_range
    lea     rcx, [rax - 1]
    mov     [current], rcx
    mov     dl, 1
    call    split_at
.repeat:
    inc     r13
    cmp     r13, [repeat]               ;unsigned: -1 is never reached
    jbe     .again
    jmp     .pattern
.rest:
    mov     rax, [nlines]
    inc     rax
    mov     dl, 1
    call    split_at
    finish  0
.unreadable:
    mov     rdi, [file]
    call    warn_errno
.failed:
    finish  1
.backwards:
    die     1, "line numbers have to increase"
.baddigits:
    die     1, "invalid number of digits"
.usage:
    usage   1, "csplit [-ksz] [-f PREFIX] [-n DIGITS] FILE PATTERN..."

; parse_pattern: take the pattern at [r12] and a repetition after it
parse_pattern:
    push    rbx
    mov     rbx, [r12]
    add     r12, 8
    mov     [text], rbx
    mov     qword [repeat], 0
    mov     al, [rbx]
    mov     [kind], al
    cmp     al, '/'
    je      .regex
    cmp     al, '%'
    je      .regex
    mov     byte [kind], 'N'
    mov     rdi, rbx
    call    parse_uint
    jc      .bad
    test    rax, rax
    jz      .bad
    mov     [number], rax
    jmp     .repetition
.regex:                                 ;up to the last delimiter
    inc     rbx
    xor     ecx, ecx
    xor     edx, edx
.char:
    mov     ah, [rbx + rcx]
    test    ah, ah
    jz      .ended
    cmp     ah, al
    jne     .nochar
    lea     rdx, [rbx + rcx + 1]
.nochar:
    inc     rcx
    jmp     .char
.ended:
    test    rdx, rdx
    jz      .bad
    mov     qword [number], 0
    cmp     byte [rdx], 0
    je      .compile
    push    rdx
    mov     rdi, rdx
    call    parse_int
    pop     rdx
    jc      .bad
    mov     rcx, rax                    ;far beyond any line
    neg     rcx
    cmovs   rcx, rax
    shr     rcx, 60
    jnz     .bad
    mov     [number], rax
.compile:
    mov     rsi, rbx
    sub     rdx, rbx
    dec     rdx
    xor     edi, edi
    call    rx_compile
    jc      .badregex
    mov     [regex], rax
.repetition:
    mov     rbx, [r12]
    test    rbx, rbx
    jz      .out
    cmp     byte [rbx], '{'
    jne     .out
    add     r12, 8
    mov     [text], rbx
    cmp     word [rbx + 1], "*}"
    je      .forever
    xor     eax, eax
.digit:
    inc     rbx
    movzx   ecx, byte [rbx]
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .brace
    lea     rax, [rax + rax*4]
    lea     rax, [rcx + rax*2]
    bt      rax, 58
    jnc     .digit
    jmp     .bad
.brace:
    cmp     word [rbx], '}'             ;and the end
    jne     .bad
    cmp     byte [rbx - 1], '{'
    je      .bad
    mov     [repeat], rax
    jmp     .out
.forever:
    cmp     byte [rbx + 3], 0
    jne     .bad
    or      qword [repeat], -1
.out:
    pop     rbx
    ret
.badregex:
    mov     rdi, rsi
    jmp     fail
.bad:
    mov     rdi, .text
    jmp     fail
.text:
    db "invalid pattern", 0

; out_of_range, no_match: end the program, with the rest in one more file
out_of_range:
    mov     rdi, .text
    jmp     fail_with_rest
.text:
    db "line number out of range", 0
no_match:
    mov     rdi, .text
    jmp     fail_with_rest
.text:
    db "no match", 0
fail_with_rest:
    push    rdi
    mov     rax, [nlines]
    inc     rax
    mov     dl, 1
    cmp     byte [kind], '%'
    jne     .split
    xor     edx, edx
.split:
    call    split_at
    pop     rdi
; fail: complain about the pattern [text] with the message rdi, remove the
; files and end the program
fail:
    push    rdi
    call    out_flush
    mov     rsi, .program
    call    err_str
    mov     rsi, [text]
    call    err_str
    mov     rsi, .colon
    call    err_str
    pop     rsi
    call    err_str
    mov     rsi, .newline
    call    err_str
clean_up:
    cmp     byte [opt_k], 0
    jne     .out
.next:
    dec     qword [files]
    js      .out
    call    make_name
    mov     eax, SYS_UNLINK
    mov     rdi, path
    syscall
    jmp     .next
.out:
    finish  1
fail.program:
    db PROG, ": ", 0
fail.colon:
    db ": ", 0
fail.newline:
    db 10, 0

; find_lines: make the table of where lines start
find_lines:
    mov     rdi, [slurp_ptr]
    mov     r8, rdi
    add     r8, [slurp_len]
    xor     edx, edx
.count:
    mov     rcx, r8
    sub     rcx, rdi
    jz      .counted
    inc     rdx
    mov     al, 10
    repne   scasb
    jmp     .count
.counted:
    mov     [nlines], rdx
    push    r8
    lea     rdi, [rdx*8 + 8]
    call    xalloc
    pop     r8
    mov     [starts], rax
    mov     rsi, rax
    mov     rdi, [slurp_ptr]
.line:
    mov     [rsi], rdi
    add     rsi, 8
    mov     rcx, r8
    sub     rcx, rdi
    jz      .out
    mov     al, 10
    repne   scasb
    jmp     .line
.out:
    ret

; split_at_match: look for [regex] and split there
split_at_match:
.line:
    mov     rax, [current]
    cmp     rax, [nlines]
    jae     .none
    inc     qword [current]
    mov     rcx, [starts]
    mov     rsi, [rcx + rax*8]
    mov     rdx, [rcx + rax*8 + 8]
    cmp     byte [rdx - 1], 10
    jne     .whole
    dec     rdx
.whole:
    sub     rdx, rsi
    mov     rdi, [regex]
    xor     ecx, ecx
    call    rx_search
    jc      .line
    mov     rax, [current]
    add     rax, [number]
    cmp     qword [number], 0
    jle     .split
    mov     [current], rax
.split:
    cmp     rax, [first]
    jl      .before
    mov     rcx, [nlines]
    inc     rcx
    cmp     rax, rcx
    ja      out_of_range
    xor     edx, edx
    cmp     byte [kind], '%'
    setne   dl
    jmp     split_at
.before:
    mov     rdi, out_of_range.text
    jmp     fail
.none:
    cmp     qword [repeat], -1
    jne     no_match
    cmp     byte [kind], '%'
    je      .ended
    mov     rax, [nlines]
    inc     rax
    mov     dl, 1
    call    split_at
.ended:
    finish  0

; split_at: use the lines up to but not including number rax, and write them to
; a file if dl is 1
split_at:
    push    rbx
    push    r12
    mov     rsi, [first]
    cmp     rax, rsi
    jae     .forward
    mov     rax, rsi
.forward:
    mov     [first], rax
    test    dl, dl
    jz      .out
    mov     rcx, [starts]
    mov     rbx, [rcx + rsi*8 - 8]
    mov     r12, [rcx + rax*8 - 8]
    sub     r12, rbx
    jnz     .write
    cmp     byte [opt_z], 0
    jne     .out
.write:
    call    make_name
    mov     eax, SYS_OPEN
    mov     rdi, path
    mov     esi, O_WRONLY | O_CREAT | O_TRUNC
    mov     edx, 0o666
    syscall
    test    rax, rax
    js      .failed
    inc     qword [files]
    mov     [out_fd], rax
    mov     rdi, rax
    mov     rsi, rbx
    mov     rdx, r12
    call    write_all
    jc      .failed
    mov     eax, SYS_CLOSE
    mov     rdi, [out_fd]
    syscall
    test    rax, rax
    js      .failed
    cmp     byte [opt_s], 0
    jne     .out
    mov     rax, r12
    call    out_uint
    mov     al, 10
    call    out_byte
.out:
    pop     r12
    pop     rbx
    ret
.failed:
    mov     rdi, path
    call    warn_errno
    jmp     clean_up

; make_name: set [path] to the name of file number [files]
make_name:
    mov     rsi, [prefix]
    mov     rdi, path
.prefix:
    lodsb
    test    al, al
    jz      .digits
    stosb
    cmp     rdi, path + PATHCAP - 260
    jb      .prefix
    die     1, "the prefix is too long"
.digits:
    push    rdi
    mov     rax, [files]
    call    fmt_uint
    pop     rdi
    mov     rcx, [digits]
    sub     rcx, rdx
    jbe     .number
    mov     al, '0'
    rep     stosb
.number:
    mov     rcx, rdx
    rep     movsb
    mov     byte [rdi], 0
    ret
