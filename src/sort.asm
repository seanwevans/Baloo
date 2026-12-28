; src/sort.asm -- sort(1): sort lines.
; Usage: sort [-bcCdfghiMmnrsuVxz] [-t C] [-o FILE] [-k KEY]... [FILE...]
;   -b  ignore blanks at the start  -n  by number, like -12.5
;   -d  only blanks, letters and    -g  by floating point number, like 1e3
;       digits count                -h  by number with a unit, like 2K
;   -f  ignore case                 -M  by month, JAN to DEC
;   -i  only printable characters   -V  by version, with numbers in the text
;       count                       -x  by hexadecimal number
;   -r  reversed
;   -k  F[.C][OPTIONS][,F[.C][OPTIONS]]: sort by the text from field and
;       character to field and character, with options as above. Without any,
;       the global ones apply
;   -t  fields are separated by C instead of by blanks before them
;   -c  only check whether the input is sorted, -C without a message
;   -m  merge files that are sorted (done by sorting)
;   -o  write to FILE, which can also be an input
;   -s  leave lines with equal keys in their order
;   -u  print only the first of equal lines
;   -z  lines end in NUL instead of newline
;
; Characters are bytes, as in the C locale. All input is held in memory. The
; exit status is 1 when -c finds disorder, and 2 for errors.

    %include "include/sysdefs.inc"

    %define PROG "sort"

    %include "include/util.inc"
    %include "include/permute.inc"
    %include "include/slurp.inc"

    %define SYS_DUP2_ID 33

; how to compare
    %define F_n 1
    %define F_g 2
    %define F_h 4
    %define F_M 8
    %define F_x 16
    %define F_V 32
    %define F_d 64
    %define F_i 128
    %define F_f 256
    %define F_b 512                     ;for the start of a key
    %define F_be 1024                   ;for its end
    %define F_r 2048
    %define F_COPY F_d | F_i | F_f

    struc key
    .sfield     resq 1                  ;fields and characters to skip
    .schar      resq 1
    .efield     resq 1                  ;-1 for the end of the line
    .echar      resq 1
    .flags      resq 1
.size:
    endstruc

    struc line                          ;an entry of the table to sort
    .start      resq 1
    .length     resq 1
.size:
    endstruc

section .bss
    keys        resq 1
    keys_end    resq 1
global_f    resq 1
    lines       resq 1
    nlines      resq 1
    spare       resq 1                  ;a second table, for merging
    copy_a      resq 1                  ;room for the longest line
    copy_b      resq 1
    outfile     resq 1
    opt_c       resb 1
    opt_s       resb 1
    opt_u       resb 1
    status      resb 1

section .data
    delim       db 10
    separator   dq -1

section .rodata
    optstring   db "bcCdfghiMmnrsuVxzk:o:t:S:T:", 0
    letters     db "nghMxVdifr"
    values      dw F_n, F_g, F_h, F_M, F_x, F_V, F_d, F_i, F_f, F_r
    NLETTERS    equ values - letters
    units       db "KMGTPEZYRQ"
    NUNITS      equ $ - units
    months      db "JANFEBMARAPRMAYJUNJULAUGSEPOCTNOVDEC"
    dash        db "-", 0
    align 8
    ten         dq 10.0

section .text
global _start

_start:
    args_init
    mov     rdi, [opt_argc]             ;at most as many keys as arguments
    inc     rdi
    imul    rdi, key.size
    call    xalloc
    mov     [keys], rax
    mov     [keys_end], rax
.options:
    mov     rdi, optstring
    call    getopt_any
    test    al, al
    jz      .parsed
    call    flag
    jc      .other
    or      [global_f], rdx
    jmp     .options
.other:
    mov     rdi, [opt_arg]
    cmp     al, 'b'
    je      .blanks
    cmp     al, 'c'
    je      .check
    cmp     al, 'C'
    je      .check
    cmp     al, 'k'
    je      .key
    cmp     al, 'm'
    je      .options
    cmp     al, 'o'
    je      .output
    cmp     al, 's'
    je      .stable
    cmp     al, 'S'
    je      .options
    cmp     al, 't'
    je      .separator
    cmp     al, 'T'
    je      .options
    cmp     al, 'u'
    je      .unique
    cmp     al, 'z'
    jne     .usage
    mov     byte [delim], 0
    jmp     .options
.blanks:
    or      qword [global_f], F_b | F_be
    jmp     .options
.check:
    mov     [opt_c], al
    jmp     .options
.key:
    call    parse_key
    jmp     .options
.output:
    mov     [outfile], rdi
    jmp     .options
.stable:
    mov     byte [opt_s], 1
    jmp     .options
.unique:
    mov     byte [opt_u], 1
    jmp     .options
.separator:
    movzx   eax, byte [rdi]
    test    al, al
    jz      .badseparator
    cmp     byte [rdi + 1], 0
    je      .set
    cmp     word [rdi], 0x305C          ;\0
    jne     .badseparator
    cmp     byte [rdi + 2], 0
    jne     .badseparator
    xor     eax, eax
.set:
    mov     [separator], rax
    jmp     .options

.parsed:
    call    settle_keys
    cmp     byte [opt_c], 0
    je      .files
    mov     rax, [opt_argc]
    sub     rax, [opt_idx]
    cmp     rax, 1
    ja      .extra
.files:
    call    next_arg
    test    rax, rax
    jnz     .file
    mov     rax, dash
.file:
    mov     rbx, rax
    mov     rdi, rax
    call    open_in
    jc      .failed
    mov     r12, rax
    mov     rdi, rax
    call    slurp_append
    mov     rdi, r12
    call    close_in
    mov     rax, [slurp_err]
    test    rax, rax
    js      .unreadable
    mov     rax, [slurp_len]            ;end the last line, for which there is
    test    rax, rax                    ;always room
    jz      .next
    mov     rcx, [slurp_ptr]
    mov     dl, [delim]
    cmp     dl, [rcx + rax - 1]
    je      .next
    mov     [rcx + rax], dl
    inc     qword [slurp_len]
.next:
    call    next_arg
    test    rax, rax
    jnz     .file
    call    split
    cmp     byte [opt_c], 0
    jne     check
    call    sort
    cmp     qword [outfile], 0
    je      .print
    mov     eax, SYS_OPEN
    mov     rdi, [outfile]
    mov     esi, O_WRONLY | O_CREAT | O_TRUNC
    mov     edx, 0o666
    syscall
    test    rax, rax
    js      .badoutput
    mov     rdi, rax
    mov     esi, STDOUT_FILENO
    mov     eax, SYS_DUP2_ID
    syscall
.print:
    call    print
    finish  0
.badoutput:
    mov     rbx, [outfile]
.unreadable:
    mov     rdi, rbx
    call    warn_errno
.failed:
    finish  2
.extra:
    die     2, "-c takes only one file"
.badseparator:
    die     2, "the separator has to be a single byte"
.usage:
    usage   2, "sort [-bcCdfghiMmnrsuVxz] [-t C] [-o FILE] [-k KEY]... [FILE...]"

; flag: al = letter -> rdx = its F_ value. CF set when it has none.
flag:
    xor     ecx, ecx
.next:
    cmp     al, [letters + rcx]
    je      .found
    inc     ecx
    cmp     ecx, NLETTERS
    jb      .next
    stc
    ret
.found:
    movzx   edx, word [values + rcx*2]
    clc
    ret

; parse_key: add the key that the string rdi describes
parse_key:
    push    rbx
    mov     rsi, rdi
    mov     rbx, [keys_end]
    add     qword [keys_end], key.size
    or      qword [rbx + key.efield], -1
    call    .number
    dec     rax
    js      .bad
    mov     [rbx + key.sfield], rax
    cmp     byte [rsi], '.'
    jne     .start
    inc     rsi
    call    .number
    dec     rax
    js      .bad
    mov     [rbx + key.schar], rax
.start:
    mov     r8d, F_b
    call    .flags
    test    al, al
    jz      .out
    cmp     al, ','
    jne     .bad
    call    .number
    dec     rax
    js      .bad
    mov     [rbx + key.efield], rax
    cmp     byte [rsi], '.'
    jne     .end
    inc     rsi
    call    .number
    mov     [rbx + key.echar], rax
.end:
    mov     r8d, F_be
    call    .flags
    test    al, al
    jnz     .bad
    cmp     qword [rbx + key.echar], 0
    jne     .out
    inc     qword [rbx + key.efield]    ;all of that field
.out:
    pop     rbx
    ret
.bad:
    die     2, "invalid key"
.flags:                                 ;until something else -> al
    lodsb
    mov     edx, r8d
    cmp     al, 'b'
    je      .add
    call    flag
    jc      .stop
.add:
    or      [rbx + key.flags], rdx
    jmp     .flags
.stop:
    ret
.number:                                ;at rsi -> rax
    movzx   ecx, byte [rsi]
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .bad
    xor     eax, eax
.digit:
    movzx   ecx, byte [rsi]
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .numbered
    inc     rsi
    lea     rax, [rax + rax*4]
    lea     rax, [rcx + rax*2]
    bt      rax, 58
    jnc     .digit
    shr     rax, 1                      ;beyond any line
    jmp     .digit
.numbered:
    ret

; settle_keys: give the global options to keys without any, make a key of them
; if there is none, and check them
settle_keys:
    mov     rdx, [global_f]
    mov     rbx, [keys]
    cmp     rbx, [keys_end]
    jne     .key
    test    rdx, ~F_r
    jz      .out                        ;whole lines will do
    add     qword [keys_end], key.size
    or      qword [rbx + key.efield], -1
.key:
    mov     rax, [rbx + key.flags]
    test    rax, rax
    jnz     .check
    mov     rax, rdx
    mov     [rbx + key.flags], rax
.check:
    mov     ecx, eax
    and     ecx, F_n | F_g | F_h | F_M | F_x
    test    eax, F_V | F_d | F_i
    jz      .count
    or      ecx, F_V
.count:
    lea     esi, [rcx - 1]
    test    ecx, esi                    ;at most one of them
    jnz     .incompatible
    add     rbx, key.size
    cmp     rbx, [keys_end]
    jb      .key
.out:
    ret
.incompatible:
    die     2, "incompatible options for a key"

; split: make the table of lines
split:
    mov     rdi, [slurp_ptr]
    mov     r8, [slurp_len]
    add     r8, rdi
    xor     edx, edx                    ;count them
    mov     al, [delim]
.count:
    mov     rcx, r8
    sub     rcx, rdi
    jz      .counted
    repne   scasb
    inc     rdx
    jmp     .count
.counted:
    mov     [nlines], rdx
    push    r8
    lea     rdi, [rdx + 1]
    shl     rdi, 4                      ;line.size
    push    rdi
    call    xalloc
    mov     [lines], rax
    pop     rdi
    call    xalloc
    mov     [spare], rax
    pop     r8
    mov     rsi, [lines]
    mov     rdi, [slurp_ptr]
    mov     al, [delim]
    xor     edx, edx                    ;longest
.next:
    mov     rcx, r8
    sub     rcx, rdi
    jz      .done
    mov     [rsi + line.start], rdi
    mov     r9, rdi
    repne   scasb
    mov     rcx, rdi
    sub     rcx, r9
    dec     rcx
    mov     [rsi + line.length], rcx
    cmp     rcx, rdx
    cmova   rdx, rcx
    add     rsi, line.size
    jmp     .next
.done:
    lea     rdi, [rdx + 1]
    push    rdi
    call    xalloc
    mov     [copy_a], rax
    pop     rdi
    call    xalloc
    mov     [copy_b], rax
    ret

; check: the end of the program for -c and -C
check:
    mov     rbx, [lines]
    mov     r12, [nlines]
    mov     r13d, 1                     ;line number
.next:
    inc     r13
    cmp     r13, r12
    ja      .sorted
    mov     rdi, rbx
    add     rbx, line.size
    mov     rsi, rbx
    call    compare
    movzx   ecx, byte [opt_u]           ;with -u, equal lines are wrong too
    add     eax, ecx
    jle     .next
    cmp     byte [opt_c], 'C'
    je      .disorder
    mov     rsi, .text
    call    err_str
    mov     rax, r13
    call    fmt_uint
    mov     edi, STDERR_FILENO
    call    write_all
    mov     rsi, .separator
    call    err_str
    mov     rsi, [rbx + line.start]
    mov     rdx, [rbx + line.length]
    mov     edi, STDERR_FILENO
    call    write_all
    mov     rsi, .newline
    call    err_str
.disorder:
    finish  1
.sorted:
    finish  0
.text:
    db PROG, ": disorder in line ", 0
.separator:
    db ": ", 0
.newline:
    db 10, 0

; print: print the lines, with -u only one of those that are equal
print:
    mov     rbx, [lines]
    mov     r12, [nlines]
    mov     r13, rbx                    ;the last printed one
    shl     r12, 4
    add     r12, rbx
    cmp     rbx, r12
    je      .out
.line:
    mov     r13, rbx
    mov     rsi, [rbx + line.start]
    mov     rdx, [rbx + line.length]
    inc     rdx                         ;with its delimiter
    call    out_buf
.next:
    add     rbx, line.size
    cmp     rbx, r12
    jae     .out
    cmp     byte [opt_u], 0
    je      .line
    mov     rdi, r13
    mov     rsi, rbx
    call    compare
    test    eax, eax
    jnz     .line
    jmp     .next
.out:
    ret

; sort: sort the table, by merging runs of 1, 2, 4, ... lines into the spare
; one and back. Within: rbx, r12 = positions in two runs, r13, r14 = their
; ends, r15 = position in the output
sort:
    push    rbp
    mov     rbp, line.size              ;length of the runs
.pass:
    mov     rax, [nlines]
    shl     rax, 4
    cmp     rbp, rax
    jae     .done
    mov     rbx, [lines]
    mov     r15, [spare]
    add     rax, rbx
    push    rax                         ;end of the table
.pair:
    lea     r12, [rbx + rbp]
    cmp     r12, [rsp]
    cmova   r12, [rsp]
    mov     r13, r12
    lea     r14, [r12 + rbp]
    cmp     r14, [rsp]
    cmova   r14, [rsp]
    cmp     r12, r14                    ;in order already? Then only copy
    je      .merge
    lea     rdi, [r12 - line.size]
    mov     rsi, r12
    call    compare
    test    eax, eax
    jg      .merge
    mov     r13, r14
    mov     r12, r14
.merge:
    cmp     rbx, r13
    jae     .second
    cmp     r12, r14
    jae     .first
    mov     rdi, rbx
    mov     rsi, r12
    call    compare
    test    eax, eax
    jg      .second
    movdqu  xmm0, [rbx]
    add     rbx, line.size
    jmp     .store
.first:
    mov     rsi, rbx                    ;the rest of one run
    mov     rcx, r13
    jmp     .rest
.second:
    cmp     r12, r14
    jae     .merged
    cmp     rbx, r13
    jae     .last
    movdqu  xmm0, [r12]
    add     r12, line.size
.store:
    movdqu  [r15], xmm0
    add     r15, line.size
    jmp     .merge
.last:
    mov     rsi, r12
    mov     rcx, r14
.rest:
    mov     rdi, r15
    sub     rcx, rsi
    rep     movsb
    mov     r15, rdi
.merged:
    mov     rbx, r14
    cmp     rbx, [rsp]
    jb      .pair
    pop     rax
    mov     rax, [lines]
    mov     rcx, [spare]
    mov     [lines], rcx
    mov     [spare], rax
    add     rbp, rbp
    jmp     .pass
.done:
    pop     rbp
    ret

; compare: compare the lines that the entries rdi and rsi are for -> eax = -1,
; 0 or 1
compare:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    mov     r12, rdi
    mov     r13, rsi
    mov     rbx, [keys]
    cmp     rbx, [keys_end]
    je      .whole
.key:
    mov     rdi, r13
    call    find_key
    mov     r14, rsi
    mov     r15, rdx
    mov     rdi, r12
    call    find_key
    mov     rdi, r14
    mov     rcx, r15
    mov     eax, [rbx + key.flags]
    test    eax, F_COPY
    jz      .ready
    push    rdi
    push    rcx
    mov     rdi, [copy_a]
    mov     rcx, rdx
    call    filter
    mov     r14, rdx
    pop     rcx
    pop     rsi
    mov     rdi, [copy_b]
    call    filter
    mov     rcx, rdx
    mov     rdi, [copy_b]
    mov     rdx, r14
    mov     rsi, [copy_a]
    mov     eax, [rbx + key.flags]
.ready:
    mov     r8, by_number
    test    eax, F_n
    jnz     .by
    mov     r8, by_unit
    test    eax, F_h
    jnz     .by
    mov     r8, by_float
    test    eax, F_g
    jnz     .by
    mov     r8, by_month
    test    eax, F_M
    jnz     .by
    mov     r8, by_hex
    test    eax, F_x
    jnz     .by
    mov     r8, by_version
    test    eax, F_V
    jnz     .by
    mov     r8, by_text
.by:
    call    r8
    test    eax, eax
    jnz     .decided
    add     rbx, key.size
    cmp     rbx, [keys_end]
    jb      .key
    mov     cl, [opt_s]                 ;equal by all keys
    or      cl, [opt_u]
    jnz     .out
.whole:
    mov     rsi, [r12 + line.start]
    mov     rdx, [r12 + line.length]
    mov     rdi, [r13 + line.start]
    mov     rcx, [r13 + line.length]
    call    by_text
    mov     rbx, global_f - key.flags
.decided:
    test    dword [rbx + key.flags], F_r
    jz      .out
    neg     eax
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; blank: ZF set when al is a blank
blank:
    cmp     al, ' '
    je      .out
    cmp     al, 9
    je      .out
    cmp     al, 10
.out:
    ret

; find_key: the key rbx of the line rdi -> rsi, rdx. Clobbers rax, rcx, r8-r11.
find_key:
    mov     rsi, [rdi + line.start]
    mov     r9, rsi
    mov     r8, [rdi + line.length]
    add     r8, rsi                     ;end of the line
    mov     rdx, [separator]
    mov     r10, [rbx + key.efield]
    mov     r11, r8                     ;end of the key
    cmp     r10, -1
    je      .start
    mov     rcx, r10
    mov     r10, [rbx + key.echar]
    call    .fields
    test    r10, r10
    jz      .ended
    test    dword [rbx + key.flags], F_be
    jz      .echar
    call    .blanks
.echar:
    add     rsi, r10
    cmp     rsi, r8
    cmova   rsi, r8
.ended:
    mov     r11, rsi
.start:
    mov     rsi, r9
    mov     rcx, [rbx + key.sfield]
    mov     r10d, 1
    call    .fields
    test    dword [rbx + key.flags], F_b
    jz      .schar
    call    .blanks
.schar:
    add     rsi, [rbx + key.schar]
    cmp     rsi, r8
    cmova   rsi, r8
    mov     rdx, r11
    sub     rdx, rsi
    jae     .out
    xor     edx, edx
.out:
    ret
.fields:                                ;skip rcx fields from rsi on, and the
    cmp     rdx, -1                     ;last separator only if r10 is not 0
    je      .words
.field:
    dec     rcx
    js      .out
.byte:
    cmp     rsi, r8
    jae     .out
    cmp     [rsi], dl
    je      .separator
    inc     rsi
    jmp     .byte
.separator:
    mov     rax, rcx
    or      rax, r10
    jz      .out
    inc     rsi
    jmp     .field
.words:
    dec     rcx
    js      .out
    call    .blanks
.letter:
    cmp     rsi, r8
    jae     .out
    mov     al, [rsi]
    call    blank
    je      .words
    inc     rsi
    jmp     .letter
.blanks:
    cmp     rsi, r8
    jae     .out
    mov     al, [rsi]
    call    blank
    jne     .out
    inc     rsi
    jmp     .blanks

; filter: copy what counts of rcx bytes at rsi to rdi -> rdx = length.
; Preserves rbx, r12-r15.
filter:
    mov     r9d, [rbx + key.flags]
    mov     r8, rdi
.next:
    dec     rcx
    js      .done
    lodsb
    test    r9d, F_d
    jz      .printable
    call    blank
    je      .keep
    mov     dl, al
    sub     dl, '0'
    cmp     dl, 9
    jbe     .keep
    mov     dl, al
    or      dl, 32
    sub     dl, 'a'
    cmp     dl, 25
    ja      .next
    jmp     .keep
.printable:
    test    r9d, F_i
    jz      .keep
    mov     dl, al
    sub     dl, ' '
    cmp     dl, '~' - ' '
    ja      .next
.keep:
    test    r9d, F_f
    jz      .store
    mov     dl, al
    sub     dl, 'a'
    cmp     dl, 25
    ja      .store
    sub     al, 32
.store:
    stosb
    jmp     .next
.done:
    mov     rdx, rdi
    sub     rdx, r8
    ret

; The functions below compare the text rsi, rdx to rdi, rcx -> eax = -1, 0, 1.
; They preserve rbx and r12-r15.
by_text:
    mov     r8, rdx
    cmp     rcx, rdx
    cmovb   rdx, rcx                    ;the shorter length
    xor     eax, eax
.block:
    lea     r9, [rax + 8]
    cmp     r9, rdx
    ja      .byte
    mov     r10, [rsi + rax]
    cmp     r10, [rdi + rax]
    jne     .byte
    mov     rax, r9
    jmp     .block
.byte:
    cmp     rax, rdx
    jae     .length
    mov     r10b, [rsi + rax]
    cmp     r10b, [rdi + rax]
    jne     order
    inc     rax
    jmp     .byte
.length:
    cmp     r8, rcx
; order: eax from the flags of an unsigned comparison
order:
    seta    al
    setb    cl
    sub     al, cl
    movsx   eax, al
    ret

; skip_blanks: skip blanks in rsi, rdx
skip_blanks:
    test    rdx, rdx
    jz      .out
    mov     al, [rsi]
    call    blank
    jne     .out
    inc     rsi
    dec     rdx
    jmp     skip_blanks
.out:
    ret

; number: take apart the number at rsi, rdx: r8d = -1, 0 or 1 for its sign,
; r9, r10 = its digits before the point, without leading zeros, r11, rax =
; those after it, without trailing zeros. rsi, rdx: what follows
number:
    call    skip_blanks
    mov     r8d, 1
    test    rdx, rdx
    jz      .digits
    cmp     byte [rsi], '-'
    jne     .digits
    neg     r8d
    inc     rsi
    dec     rdx
.digits:
    mov     r9, rsi
.zeros:
    test    rdx, rdx
    jz      .whole
    cmp     byte [rsi], '0'
    jne     .whole
    inc     rsi
    dec     rdx
    jmp     .zeros
.whole:
    mov     r9, rsi
    call    .skip
    mov     r10, rsi
    sub     r10, r9
    mov     r11, rsi
    xor     eax, eax
    test    rdx, rdx
    jz      .sign
    cmp     byte [rsi], '.'
    jne     .sign
    inc     rsi
    dec     rdx
    mov     r11, rsi
    call    .skip
    mov     rax, rsi
    sub     rax, r11
.trailing:
    jz      .sign
    cmp     byte [r11 + rax - 1], '0'
    jne     .sign
    dec     rax
    jmp     .trailing
.sign:
    push    rax
    or      rax, r10
    pop     rax
    jnz     .out
    xor     r8d, r8d
.out:
    ret
.skip:
    test    rdx, rdx
    jz      .out
    mov     al, [rsi]
    sub     al, '0'
    cmp     al, 9
    ja      .out
    inc     rsi
    dec     rdx
    jmp     .skip

by_number:
    push    r12
    push    r13
    push    r14
    push    r15
    push    rbx
    push    rdi
    push    rcx
    call    number
    mov     ebx, r8d
    mov     r12, r9
    mov     r13, r10
    mov     r14, r11
    mov     r15, rax
    pop     rdx
    pop     rsi
    call    number
    cmp     ebx, r8d
    jne     .signs
    push    rax
    push    r11
    mov     rsi, r12
    mov     rdx, r13
    mov     rdi, r9
    mov     rcx, r10
    cmp     r13, r10                    ;more digits, larger number
    je      .digits
    call    order
    jmp     .whole
.digits:
    call    by_text
.whole:
    pop     rdi
    pop     rcx
    test    eax, eax
    jnz     .decided
    mov     rsi, r14
    mov     rdx, r15
    call    by_text
.decided:
    imul    eax, ebx
    jmp     .out
.signs:
    mov     eax, 1
    mov     ecx, -1
    cmovl   eax, ecx
.out:
    pop     rbx
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    ret

by_unit:
    push    rbx
    push    rsi
    push    rdx
    push    rdi
    push    rcx
    call    .unit
    mov     ebx, eax
    mov     rsi, [rsp + 8]
    mov     rdx, [rsp]
    call    .unit
    cmp     ebx, eax
    pop     rcx
    pop     rdi
    pop     rdx
    pop     rsi
    pop     rbx
    je      by_number
    mov     eax, 1
    mov     ecx, -1
    cmovl   eax, ecx
    ret
.unit:                                  ;the number of the unit, with the sign
    call    number
    xor     eax, eax
    test    rdx, rdx
    jz      .signed
    mov     al, [rsi]
    cmp     al, 'k'
    jne     .search
    mov     al, 'K'
.search:
    mov     rdi, units
    mov     ecx, NUNITS + 1
    repne   scasb
    mov     eax, NUNITS + 1
    sub     eax, ecx
    cmp     ecx, 0                      ;0: not there
    mov     ecx, 0
    cmove   eax, ecx
.signed:
    imul    eax, r8d
    ret

by_month:
    push    rdi
    push    rcx
    call    .month
    pop     rdx
    pop     rsi
    push    rax
    call    .month
    pop     rcx
    cmp     ecx, eax
    jmp     order
.month:                                 ;rsi, rdx -> eax, 0 for none
    call    skip_blanks
    xor     eax, eax
    cmp     rdx, 3
    jb      .out
    movzx   ecx, word [rsi]
    movzx   eax, byte [rsi + 2]
    shl     eax, 16
    or      ecx, eax
    and     ecx, 0xDFDFDF               ;upper case
    xor     eax, eax
.next:
    lea     r8d, [rax + rax*2]
    mov     r9d, [months + r8]
    and     r9d, 0xFFFFFF
    inc     eax
    cmp     r9d, ecx
    je      .out
    cmp     eax, 12
    jb      .next
    xor     eax, eax
.out:
    ret

; hexdigit: al = character -> eax = its value. CF set when it is none.
hexdigit:
    movzx   eax, al
    sub     eax, '0'
    cmp     eax, 10
    jb      .ok
    or      eax, 32
    sub     eax, 'a' - '0' - 10
    cmp     eax, 10
    jb      .none
    cmp     eax, 16
    jae     .none
.ok:
    clc
    ret
.none:
    stc
    ret

by_hex:
    push    rdi
    push    rcx
    call    .value
    pop     rdx
    pop     rsi
    push    r8
    call    .value
    pop     rcx
    cmp     rcx, r8
    jmp     order
.value:
    call    skip_blanks
    xor     r8d, r8d
    cmp     rdx, 2
    jb      .digit
    movzx   eax, word [rsi]
    or      eax, 0x2000
    cmp     eax, "0x"
    jne     .digit
    add     rsi, 2
    sub     rdx, 2
.digit:
    dec     rdx
    js      .out
    lodsb
    call    hexdigit
    jc      .out
    shl     r8, 4
    or      r8, rax
    jmp     .digit
.out:
    ret

; by_float: what is not a number comes first, then "nan"
by_float:
    push    rdi
    push    rcx
    call    float_at                    ;r8d = kind, st0 = value
    pop     rdx
    pop     rsi
    push    r8
    call    float_at
    pop     rcx
    cmp     ecx, r8d
    jne     .kinds
    fcomip  st0, st1                    ;the second with the first
    fstp    st0
    seta    al
    setb    cl
    sub     cl, al
    movsx   eax, cl
    ret
.kinds:
    fstp    st0
    fstp    st0
    jmp     order

; float_at: read the number at rsi, rdx -> st0, and r8d = 0 when there is none,
; 1 for nan (with st0 = 0) and 2 otherwise
float_at:
    push    rbx
    push    r12
    push    r13
    call    skip_blanks
    lea     r9, [rsi + rdx]             ;end
    xor     r12d, r12d                  ;negative
    cmp     rsi, r9
    jae     .none
    cmp     byte [rsi], '-'
    je      .minus
    cmp     byte [rsi], '+'
    jne     .start
    jmp     .sign
.minus:
    inc     r12d
.sign:
    inc     rsi
.start:
    lea     rax, [rsi + 3]
    cmp     rax, r9
    ja      .number
    movzx   ecx, word [rsi]
    movzx   eax, byte [rsi + 2]
    shl     eax, 16
    or      ecx, eax
    and     ecx, 0xDFDFDF
    cmp     ecx, "NAN"
    je      .nan
    cmp     ecx, "INF"
    je      .inf
    movzx   eax, word [rsi]
    or      eax, 0x2000
    cmp     eax, "0x"
    jne     .number
    mov     al, [rsi + 2]
    call    hexdigit
    jc      .number
    add     rsi, 2
    fldz
.hex:
    cmp     rsi, r9
    jae     .value
    mov     al, [rsi]
    call    hexdigit
    jc      .value
    inc     rsi
    push    16
    fimul   dword [rsp]
    mov     [rsp], rax
    fiadd   dword [rsp]
    pop     rax
    jmp     .hex
.none:
    fldz
    xor     r8d, r8d
    jmp     .out
.nan:
    fldz
    mov     r8d, 1
    jmp     .out
.inf:
    fld1
    fldz
    fdivp
    jmp     .value

.number:
    xor     ebx, ebx                    ;up to 19 digits
    xor     r10d, r10d                  ;exponent
    xor     r11d, r11d                  ;any digits
    xor     r13d, r13d                  ;after the point
.digit:
    cmp     rsi, r9
    jae     .digits
    movzx   eax, byte [rsi]
    cmp     al, '.'
    je      .point
    sub     eax, '0'
    cmp     eax, 9
    ja      .digits
    inc     rsi
    mov     r11d, 1
    mov     rcx, 1000000000000000000
    cmp     rbx, rcx
    jae     .more
    lea     rbx, [rbx + rbx*4]
    lea     rbx, [rax + rbx*2]
    sub     r10, r13
    jmp     .digit
.more:                                  ;further ones only scale it
    inc     r10
    sub     r10, r13
    jmp     .digit
.point:
    test    r13d, r13d
    jnz     .digits
    inc     r13d
    inc     rsi
    jmp     .digit
.digits:
    test    r11d, r11d
    jz      .none
    lea     rax, [rsi + 1]
    cmp     rax, r9
    jae     .scale
    mov     cl, [rsi]
    or      cl, 32
    cmp     cl, 'e'
    jne     .scale
    xor     r11d, r11d                  ;negative exponent
    mov     cl, [rax]
    cmp     cl, '-'
    sete    r11b
    je      .expsign
    cmp     cl, '+'
    jne     .exponent
.expsign:
    inc     rax
.exponent:
    xor     r13d, r13d
.expdigit:
    cmp     rax, r9
    jae     .expended
    movzx   ecx, byte [rax]
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .expended
    inc     rax
    cmp     r13d, 100000
    ja      .expdigit
    lea     r13d, [r13 + r13*4]
    lea     r13d, [rcx + r13*2]
    jmp     .expdigit
.expended:
    test    r11d, r11d
    jz      .expadd
    neg     r13
.expadd:
    add     r10, r13
.scale:
    push    rbx
    fild    qword [rsp]                 ;taken as signed: right the high bit
    pop     rax
    test    rax, rax
    jns     .loaded
    mov     eax, 1 << 30
    push    rax
    fild    dword [rsp]
    fadd    st0, st0
    fimul   dword [rsp]
    fadd    st0, st0
    fadd    st0, st0
    fadd    st0, st0
    pop     rax
    faddp
.loaded:
    test    rbx, rbx                    ;st0 * 10^r10
    jz      .value
    mov     rax, r10
    test    rax, rax
    jns     .power
    neg     rax
.power:
    cmp     rax, 20000
    jb      .bounded
    mov     eax, 20000
.bounded:
    fld1
    fld     qword [ten]
.square:                                ;st0 = 10^2^n, st1 = the power so far
    shr     rax, 1
    jnc     .even
    fmul    st1, st0
.even:
    fmul    st0, st0
    test    rax, rax
    jnz     .square
    fstp    st0
    test    r10, r10
    js      .divide
    fmulp
    jmp     .value
.divide:
    fdivp
.value:
    test    r12d, r12d
    jz      .positive
    fchs
.positive:
    mov     r8d, 2
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret

; by_version: compare without suffixes like .tar.gz first, then with them.
; "", ".", ".." and other names that start with a point come first
by_version:
    push    r12
    push    r13
    push    r14
    push    r15
    mov     r12, rsi
    mov     r13, rdx
    mov     r14, rdi
    mov     r15, rcx
    call    .class
    push    rax
    mov     rsi, r14
    mov     rdx, r15
    call    .class
    pop     rcx
    cmp     ecx, eax
    jne     .classes
    cmp     ecx, 3
    jb      .equal
    mov     rsi, r14
    mov     rdx, r15
    call    .stem
    push    rax
    mov     rsi, r12
    mov     rdx, r13
    call    .stem
    mov     rdx, rax
    pop     rcx
    lea     r8, [r13 + r15]
    sub     r8, rdx
    sub     r8, rcx
    push    r8                          ;length of both suffixes
    mov     rsi, r12
    mov     rdi, r14
    call    .compare
    pop     r8
    test    eax, eax
    jnz     .out
    test    r8, r8
    jz      .out
    mov     rsi, r12
    mov     rdx, r13
    mov     rdi, r14
    mov     rcx, r15
    call    .compare
    jmp     .out
.classes:
    call    order
    jmp     .out
.equal:
    xor     eax, eax
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    ret
.class:                                 ;0 "", 1 ".", 2 "..", 3 ".x", 4 "x"
    xor     eax, eax
    test    rdx, rdx
    jz      .classed
    mov     eax, 4
    cmp     byte [rsi], '.'
    jne     .classed
    mov     eax, 1
    cmp     rdx, 1
    je      .classed
    mov     eax, 3
    cmp     rdx, 2
    jne     .classed
    cmp     byte [rsi + 1], '.'
    jne     .classed
    mov     eax, 2
.classed:
    ret
.stem:                                  ;rsi, rdx -> rax = length of it
    xor     ecx, ecx
.position:
    mov     rax, rcx                    ;so far
    cmp     rcx, rdx
    je      .classed
    inc     rcx
    mov     rax, rcx
.suffix:
    lea     r8, [rcx + 1]
    cmp     r8, rdx
    jae     .stemmed
    cmp     byte [rsi + rcx], '.'
    jne     .stemmed
    mov     r9b, [rsi + rcx + 1]
    call    .letter
    jne     .stemmed
    add     rcx, 2
.inner:
    cmp     rcx, rdx
    jae     .stemmed
    mov     r9b, [rsi + rcx]
    call    .letter
    je      .more
    sub     r9b, '0'
    cmp     r9b, 9
    ja      .suffix
.more:
    inc     rcx
    jmp     .inner
.stemmed:
    cmp     rcx, rdx
    jne     .position
    ret
.letter:                                ;ZF set when r9b is one, or "~"
    cmp     r9b, '~'
    je      .is
    mov     r10b, r9b
    or      r10b, 32
    sub     r10b, 'a'
    cmp     r10b, 25
    ja      .not
    cmp     r10b, r10b
.is:
    ret
.not:
    or      r10b, 1
    ret

.compare:                               ;texts and numbers in turn
    lea     r8, [rsi + rdx]
    lea     r9, [rdi + rcx]
.part:
    cmp     rsi, r8
    jne     .text
    cmp     rdi, r9
    je      .same
.text:
    call    .digits                     ;until both are at a number or the end
    jnc     .numbers
    push    rsi
    mov     r11, r8
    call    .weight
    mov     r10d, eax
    mov     rsi, rdi
    mov     r11, r9
    call    .weight
    pop     rsi
    cmp     r10d, eax
    jne     .signed
    inc     rsi
    inc     rdi
    jmp     .text
.signed:
    mov     eax, 1
    mov     ecx, -1
    cmovl   eax, ecx
    ret
.numbers:
    cmp     rsi, r8
    jae     .zeros
    cmp     byte [rsi], '0'
    jne     .zeros
    inc     rsi
    jmp     .numbers
.zeros:
    cmp     rdi, r9
    jae     .compared
    cmp     byte [rdi], '0'
    jne     .compared
    inc     rdi
    jmp     .zeros
.compared:
    xor     r10d, r10d                  ;the first difference
.digitpair:
    xor     eax, eax                    ;1 for a digit here, 2 for one there
    cmp     rsi, r8
    jae     .other
    mov     cl, [rsi]
    sub     cl, '0'
    cmp     cl, 9
    ja      .other
    inc     eax
.other:
    cmp     rdi, r9
    jae     .which
    mov     dl, [rdi]
    sub     dl, '0'
    cmp     dl, 9
    ja      .which
    or      eax, 2
.which:
    cmp     eax, 3
    jne     .longer
    test    r10d, r10d
    jnz     .next
    movzx   r10d, cl
    movzx   edx, dl
    sub     r10d, edx
.next:
    inc     rsi
    inc     rdi
    jmp     .digitpair
.longer:                                ;more digits, larger number
    cmp     eax, 1
    je      .decided
    ja      .smaller
    cmp     r10d, 0
    jne     .signed
    jmp     .part
.smaller:
    mov     eax, -1
.decided:
    ret
.same:
    xor     eax, eax
    ret
.digits:                                ;CF set unless both are at a digit or
    cmp     rsi, r8                     ;at the end
    jae     .second
    mov     al, [rsi]
    sub     al, '0'
    cmp     al, 10
    cmc
    jc      .classed
.second:
    cmp     rdi, r9
    jae     .ended
    mov     al, [rdi]
    sub     al, '0'
    cmp     al, 10
    cmc
    ret
.ended:
    clc
    ret
.weight:                                ;of the character at rsi, unless that
    mov     eax, -1                     ;is r11, the end -> eax
    cmp     rsi, r11
    jae     .classed
    movzx   eax, byte [rsi]
    lea     ecx, [rax - '0']
    cmp     ecx, 9
    ja      .nodigit
    xor     eax, eax
    ret
.nodigit:
    cmp     al, '~'
    jne     .notilde
    mov     eax, -2
    ret
.notilde:
    mov     ecx, eax
    or      ecx, 32
    sub     ecx, 'a'
    cmp     ecx, 25
    jbe     .classed
    add     eax, 256
    ret
