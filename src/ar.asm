; src/ar.asm -- ar(1): keep files together in an archive.
; Usage: ar [-]KEY[MOD...] ARCHIVE [FILE...]
;   t  list the members            x  extract them
;   p  print their contents        r  add files, replacing members of that name
;   q  add files at the end        d  delete members
;   c  do not announce a new archive, v  say what is done
;   D  accepted (see below), s  accepted with a warning
;
; FILE limits t, p and x to those members. No symbol table is made: run ranlib
; on an archive of object files before linking with it. Members are written
; without owner or date, so the same files always make the same archive.

    %include "include/sysdefs.inc"

    %define PROG "ar"

    %include "include/util.inc"

    %define HDR 60
    %define H_MODE 40
    %define H_SIZE 48
    %define S_IFMT  0xF000
    %define S_IFREG 0x8000
    %define SYS_FSTAT 5
    %define SYS_GETPID 39
    %define PATH_CAP 4096
; a member in memory
    %define M_NAME 0
    %define M_NLEN 8
    %define M_DATA 16
    %define M_SIZE 24
    %define M_MODE 32
    %define M_ENTRY 40

section .bss
    members     resq 1
    count       resq 1
    archive     resq 1                  ;its name
    names       resq 1                  ;FILE operands...
    name_count  resq 1
    matched     resq 1                  ;...and a byte for each one found
    long_names  resq 1
    long_len    resq 1
    stat_buf    resb 160
    header      resb HDR
    temp        resb PATH_CAP + 32
    name_buf    resb PATH_CAP
    key         resb 1
    opt_c       resb 1
    opt_v       resb 1
    opt_s       resb 1
    status      resb 1

section .rodata
    magic       db "!<arch>", 10
    blank_hdr   db "                0           0     0             "
    db "          `", 10
    pre         db "ar: ", 0
    creating    db "ar: creating ", 0
    nl          db 10, 0
    no_entry    db ": no such member", 10, 0
    bad_name    db ": refusing to extract to that name", 10, 0
    not_file    db ": not a regular file", 10, 0

section .text
global _start

_start:
    args_init
    call    next_arg
    test    rax, rax
    jz      .usage
    cmp     byte [rax], '-'
    jne     .letter
    inc     rax
.letter:
    movzx   ecx, byte [rax]
    inc     rax
    test    ecx, ecx
    jz      .keyed
    mov     rdx, opt_c
    cmp     cl, 'c'
    je      .modifier
    mov     rdx, opt_v
    cmp     cl, 'v'
    je      .modifier
    cmp     cl, 'D'
    je      .letter                     ;always so here
    mov     rdx, opt_s
    cmp     cl, 's'
    je      .modifier
    cmp     cl, 't'
    je      .key
    cmp     cl, 'p'
    je      .key
    cmp     cl, 'x'
    je      .key
    cmp     cl, 'r'
    je      .key
    cmp     cl, 'q'
    je      .key
    cmp     cl, 'd'
    jne     .usage
.key:
    cmp     byte [key], 0
    jne     .usage
    mov     [key], cl
    jmp     .letter
.modifier:
    mov     byte [rdx], 1
    jmp     .letter
.keyed:
    cmp     byte [key], 0
    je      .usage
    call    next_arg
    test    rax, rax
    jz      .usage
    mov     [archive], rax
    mov     rcx, [opt_argv]
    mov     rdx, [opt_idx]
    lea     rcx, [rcx + rdx*8]
    mov     [names], rcx
    mov     rdi, [opt_argc]
    sub     rdi, rdx
    mov     [name_count], rdi
    call    xalloc
    mov     [matched], rax
    call    load_archive

    mov     al, [key]
    cmp     al, 'r'
    je      .add
    cmp     al, 'q'
    je      .add
    cmp     al, 'd'
    jne     .visit
    cmp     qword [name_count], 0       ;never "delete everything"
    je      .done
.visit:
    mov     r12, [members]
    mov     r13, [count]
.member:
    test    r13, r13
    jz      .visited
    mov     rdi, [r12 + M_NAME]
    mov     rdx, [r12 + M_NLEN]
    call    wanted
    jne     .next
    call    visit_member
.next:
    add     r12, M_ENTRY
    dec     r13
    jmp     .member
.visited:
    call    report_unmatched
    cmp     byte [key], 'd'
    jne     .done
    call    save_archive
    jmp     .done
.add:
    call    add_files
    cmp     byte [status], 0
    jne     .done                       ;leave the archive as it was
    call    save_archive
    cmp     byte [opt_s], 0
    je      .done
    warnx   "no symbol table was made, run ranlib to add one"
.done:
    movzx   edi, byte [status]
    jmp     finish_rdi
.usage:
    usage   1, "ar [-]{t|p|x|r|q|d}[cvDs] ARCHIVE [FILE...]"

; complain: rsi, rdx = a name, rdi = what is wrong with it
complain:
    push    rdi
    push    rsi
    push    rdx
    mov     byte [status], 1
    call    out_flush
    mov     rsi, pre
    call    err_str
    pop     rdx
    pop     rsi
    mov     eax, SYS_WRITE
    mov     edi, STDERR_FILENO
    syscall
    pop     rsi
    jmp     err_str

; load_archive: read [archive] into [members]
load_archive:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    mov     eax, SYS_OPEN
    mov     rdi, [archive]
    xor     esi, esi
    xor     edx, edx
    syscall
    test    rax, rax
    jns     .opened
    cmp     rax, -ENOENT
    jne     .error
    cmp     byte [key], 'r'
    je      .new
    cmp     byte [key], 'q'
    jne     .error
.new:
    cmp     byte [opt_c], 0
    jne     .empty
    mov     rsi, creating
    call    err_str
    mov     rsi, [archive]
    call    err_str
    mov     rsi, nl
    call    err_str
.empty:
    xor     r13d, r13d
    jmp     .table
.opened:
    mov     rbx, rax
    mov     rdi, rax
    call    slurp
    mov     r12, rax
    mov     r13, rdx
    mov     rdi, rbx
    call    close_in
    mov     rax, [slurp_err]
    test    rax, rax
    js      .error
    cmp     r13, 8
    jb      .invalid
    mov     rax, [magic]
    cmp     [r12], rax
    jne     .invalid
.table:
    mov     rax, r13                    ;room for all there can be
    xor     edx, edx
    mov     ecx, HDR
    div     rcx
    add     rax, [name_count]
    lea     rdi, [rax + 1]
    imul    rdi, M_ENTRY
    call    xalloc
    mov     [members], rax
    mov     r15, rax                    ;next entry
    test    r13, r13
    jz      .out
    add     r13, r12                    ;end
    add     r12, 8
.member:
    mov     rax, r13
    sub     rax, r12
    cmp     rax, 1                      ;at most the padding is left
    jbe     .out
    cmp     rax, HDR
    jb      .invalid
    cmp     word [r12 + 58], 0x0A60     ;the "`\n" that ends a header
    jne     .invalid
    lea     rsi, [r12 + H_SIZE]
    mov     ecx, 10
    mov     r8d, 10
    call    field
    jc      .invalid
    mov     r14, rax                    ;size
    lea     rsi, [r12 + H_MODE]
    mov     ecx, 8
    mov     r8d, 8
    call    field
    jc      .invalid
    mov     [r15 + M_MODE], rax
    lea     rbx, [r12 + HDR]            ;contents
    mov     rax, r13
    sub     rax, rbx
    cmp     r14, rax
    ja      .invalid
    mov     [r15 + M_DATA], rbx
    mov     [r15 + M_SIZE], r14
    add     rbx, r14
    call    member_name
    jc      .invalid
    mov     r12, rbx                    ;members start on even offsets
    mov     rax, r12
    sub     rax, [slurp_ptr]
    and     eax, 1
    add     r12, rax
    cmp     qword [r15 + M_NLEN], 0     ;a symbol table or the long names
    je      .member
    inc     qword [count]
    add     r15, M_ENTRY
    jmp     .member
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret
.error:
    mov     rdi, [archive]
    call    warn_errno
    finish  1
.invalid:
    die     1, "malformed archive"

; field: the number in the rcx bytes at rsi, base r8, padded with blanks ->
; rax. CF set when there is anything else.
field:
    xor     eax, eax
.digit:
    movzx   edx, byte [rsi]
    cmp     dl, ' '
    je      .blank
    sub     edx, '0'
    cmp     edx, r8d
    jae     .bad
    imul    rax, r8
    add     rax, rdx
    inc     rsi
    dec     ecx
    jnz     .digit
    ret                                 ;CF is clear
.blank:
    cmp     byte [rsi], ' '
    jne     .bad
    inc     rsi
    dec     ecx
    jnz     .blank
    clc
    ret
.bad:
    stc
    ret

; member_name: set M_NAME and M_NLEN of entry r15 from the header at r12, a
; length of 0 for the special members. CF set when the name is malformed.
member_name:
    mov     qword [r15 + M_NLEN], 0
    cmp     byte [r12], '/'
    je      .special
    mov     eax, [r12]
    and     eax, 0xFFFFFF
    cmp     eax, "#1/"
    je      .bsd
    mov     rsi, r12
    mov     ecx, 16                     ;"name/", or blanks after it
.trim:
    cmp     byte [rsi + rcx - 1], ' '
    jne     .slash
    dec     ecx
    jnz     .trim
    jmp     .bad
.slash:
    cmp     byte [rsi + rcx - 1], '/'
    jne     .set
    dec     ecx
    jz      .bad
.set:
    mov     [r15 + M_NAME], rsi
    mov     [r15 + M_NLEN], rcx
.ok:
    clc
    ret
.special:
    movzx   eax, byte [r12 + 1]
    cmp     al, '/'
    je      .table
    sub     eax, '0'
    cmp     eax, 9
    ja      .ok                         ;"/" or "/SYM64/": the symbol table
    lea     rsi, [r12 + 1]              ;"/N": at offset N of the long names
    mov     ecx, 15
    mov     r8d, 10
    call    field
    jc      .bad
    mov     rdx, [long_len]
    cmp     rax, rdx
    jae     .bad
    mov     rsi, [long_names]
    add     rdx, rsi
    add     rsi, rax
    xor     ecx, ecx
.long:
    lea     rax, [rsi + rcx]
    cmp     rax, rdx
    jae     .bad
    cmp     byte [rax], 10
    je      .ended
    inc     ecx
    jmp     .long
.ended:
    test    ecx, ecx
    jz      .bad
    jmp     .slash
.table:
    mov     rax, [r15 + M_DATA]
    mov     [long_names], rax
    mov     rax, [r15 + M_SIZE]
    mov     [long_len], rax
    jmp     .ok
.bsd:                                   ;"#1/N": N bytes before the contents
    lea     rsi, [r12 + 3]
    mov     ecx, 13
    mov     r8d, 10
    call    field
    jc      .bad
    cmp     rax, [r15 + M_SIZE]
    ja      .bad
    mov     rsi, [r15 + M_DATA]
    add     [r15 + M_DATA], rax
    sub     [r15 + M_SIZE], rax
    mov     rcx, rax
.nuls:
    test    ecx, ecx
    jz      .bad
    cmp     byte [rsi + rcx - 1], 0
    jne     .set
    dec     ecx
    jmp     .nuls
.bad:
    stc
    ret

; base_name: rdi = path -> rdi, rdx = what follows its last slash
base_name:
    mov     rsi, rdi
    xor     edx, edx
.char:
    mov     al, [rsi]
    test    al, al
    jz      .out
    inc     rsi
    inc     rdx
    cmp     al, '/'
    jne     .char
    mov     rdi, rsi
    xor     edx, edx
    jmp     .char
.out:
    ret

; same_name: rdi, rdx = a name; ZF set when it is entry rbx's
same_name:
    cmp     rdx, [rbx + M_NLEN]
    jne     .out
    mov     rcx, rdx
    mov     rsi, [rbx + M_NAME]
    repe    cmpsb
.out:
    ret

; wanted: ZF set when there are no FILE operands or the member named rdi, rdx
; is one of them
wanted:
    push    rbx
    push    r12
    push    r13
    push    r14
    mov     r12, rdi
    mov     r13, rdx
    mov     rbx, [name_count]
    test    rbx, rbx
    jz      .out
    or      r14d, -1                    ;not yet
.operand:
    dec     rbx
    js      .result
    mov     rax, [names]
    mov     rdi, [rax + rbx*8]
    call    base_name
    cmp     rdx, r13
    jne     .operand
    mov     rcx, rdx
    mov     rsi, r12
    repe    cmpsb
    jne     .operand
    mov     rax, [matched]
    mov     byte [rax + rbx], 1
    xor     r14d, r14d
    jmp     .operand
.result:
    test    r14d, r14d
.out:
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; report_unmatched: complain about the operands no member had
report_unmatched:
    push    rbx
    xor     ebx, ebx
.operand:
    cmp     rbx, [name_count]
    jae     .out
    mov     rax, [matched]
    cmp     byte [rax + rbx], 0
    jne     .next
    mov     rax, [names]
    mov     rdi, [rax + rbx*8]
    call    base_name
    mov     rsi, rdi
    mov     rdi, no_entry
    call    complain
.next:
    inc     rbx
    jmp     .operand
.out:
    pop     rbx
    ret

; say: with v, print "<al> - NAME" for entry r12
say:
    cmp     byte [opt_v], 0
    je      .out
    call    out_byte
    mov     al, ' '
    call    out_byte
    mov     al, '-'
    call    out_byte
    mov     al, ' '
    call    out_byte
    mov     rsi, [r12 + M_NAME]
    mov     rdx, [r12 + M_NLEN]
    call    out_buf
    mov     al, 10
    call    out_byte
.out:
    ret

; visit_member: do what t, p, x or d asks to entry r12
visit_member:
    mov     al, [key]
    cmp     al, 'p'
    je      .print
    cmp     al, 'x'
    je      extract
    cmp     al, 'd'
    je      .delete
    mov     rsi, [r12 + M_NAME]
    mov     rdx, [r12 + M_NLEN]
    call    out_buf
    mov     al, 10
    jmp     out_byte
.print:
    cmp     byte [opt_v], 0
    je      .contents
    mov     al, 10
    call    out_byte
    mov     al, '<'
    call    out_byte
    mov     rsi, [r12 + M_NAME]
    mov     rdx, [r12 + M_NLEN]
    call    out_buf
    mov     al, '>'
    call    out_byte
    mov     al, 10
    call    out_byte
    mov     al, 10
    call    out_byte
.contents:
    mov     rsi, [r12 + M_DATA]
    mov     rdx, [r12 + M_SIZE]
    jmp     out_buf
.delete:
    mov     al, 'd'
    call    say
    mov     qword [r12 + M_NLEN], 0     ;skipped when the archive is saved
    ret

; extract: write entry r12 to a file of its name in the current directory. A
; name that would end up elsewhere is refused.
extract:
    push    rbx
    mov     rcx, [r12 + M_NLEN]
    cmp     rcx, PATH_CAP
    jae     .refuse
    mov     rsi, [r12 + M_NAME]
    mov     rdi, name_buf
.copy:
    mov     al, [rsi]
    cmp     al, '/'
    je      .refuse
    test    al, al
    jz      .refuse
    mov     [rdi], al
    inc     rsi
    inc     rdi
    dec     rcx
    jnz     .copy
    mov     byte [rdi], 0
    mov     eax, SYS_UNLINK             ;so that a link there is not followed
    mov     rdi, name_buf
    syscall
    mov     eax, SYS_OPEN
    mov     rdi, name_buf
    mov     esi, O_WRONLY | O_CREAT | O_TRUNC
    mov     rdx, [r12 + M_MODE]
    and     edx, 0o777
    syscall
    test    rax, rax
    js      .error
    mov     rbx, rax
    mov     rdi, rax
    mov     rsi, [r12 + M_DATA]
    mov     rdx, [r12 + M_SIZE]
    call    write_all
    jc      .error
    mov     rdi, rbx
    call    close_in
    mov     al, 'x'
    pop     rbx
    jmp     say
.error:
    mov     rdi, name_buf
    call    warn_errno
    mov     byte [status], 1
    pop     rbx
    ret
.refuse:
    mov     rsi, [r12 + M_NAME]
    mov     rdx, [r12 + M_NLEN]
    mov     rdi, bad_name
    call    complain
    pop     rbx
    ret

; add_files: read every FILE operand into the member table
add_files:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    mov     r14, [names]
    mov     r15, [name_count]
.file:
    test    r15, r15
    jz      .out
    mov     eax, SYS_OPEN
    mov     rdi, [r14]
    xor     esi, esi
    xor     edx, edx
    syscall
    test    rax, rax
    js      .error
    mov     r13, rax
    mov     rdi, rax
    mov     eax, SYS_FSTAT
    mov     rsi, stat_buf
    syscall
    mov     eax, [stat_buf + 24]
    and     eax, S_IFMT
    cmp     eax, S_IFREG
    jne     .irregular
    mov     qword [slurp_ptr], 0        ;each file keeps its own buffer
    mov     rdi, r13
    call    slurp
    push    rax
    push    rdx
    mov     rdi, r13
    call    close_in
    pop     r13                         ;size
    pop     r12                         ;contents
    mov     rax, [slurp_err]
    test    rax, rax
    js      .error

    mov     rdi, [r14]
    call    base_name
    test    rdx, rdx
    jz      .irregular
    mov     r8, rdi                     ;name
    mov     r9, rdx
    mov     rbx, [members]
    mov     r10, [count]
    cmp     byte [key], 'q'
    je      .append
.find:
    test    r10, r10
    jz      .new
    mov     rdi, r8
    mov     rdx, r9
    call    same_name
    je      .replace
    add     rbx, M_ENTRY
    dec     r10
    jmp     .find
.append:
    imul    r10, M_ENTRY
    add     rbx, r10
.new:
    inc     qword [count]
    mov     al, 'a'
    jmp     .store
.replace:
    mov     al, 'r'
.store:
    mov     [rbx + M_NAME], r8
    mov     [rbx + M_NLEN], r9
    mov     [rbx + M_DATA], r12
    mov     [rbx + M_SIZE], r13
    mov     qword [rbx + M_MODE], 0o644
    mov     r12, rbx
    call    say
    jmp     .next
.irregular:
    mov     rdi, [r14]
    call    base_name
    mov     rsi, [r14]
    lea     rdx, [rdi + rdx]
    sub     rdx, rsi
    mov     rdi, not_file
    call    complain
    jmp     .next
.error:
    mov     rdi, [r14]
    call    warn_errno
    mov     byte [status], 1
.next:
    add     r14, 8
    dec     r15
    jmp     .file
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; put_field: write rax in decimal at rdi, which already holds blanks
put_field:
    push    rdi
    call    fmt_uint
    pop     rdi
    mov     rcx, rdx
    rep     movsb
    ret

; fresh_header: start a member header, contents of rax bytes
fresh_header:
    push    rax
    mov     rsi, blank_hdr
    mov     rdi, header
    mov     ecx, HDR
    rep     movsb
    pop     rax
    mov     rdi, header + H_SIZE
    jmp     put_field

; put_header: write it
put_header:
    mov     rsi, header
    mov     edx, HDR
    jmp     out_buf

; put_even: a newline after an odd number of bytes rax
put_even:
    test    al, 1
    jz      .out
    mov     al, 10
    call    out_byte
.out:
    ret

; save_archive: write the members to a new file and move it over [archive], so
; that a failure on the way leaves the old one alone
save_archive:
    push    rbx
    push    r12
    push    r13
    push    r14
    call    out_flush                   ;what v printed; stdout moves below
    mov     rsi, [archive]
    mov     rdi, temp
    xor     ecx, ecx
.name:
    mov     al, [rsi + rcx]
    mov     [rdi + rcx], al
    inc     ecx
    cmp     ecx, PATH_CAP
    ja      .long
    test    al, al
    jnz     .name
    lea     rbx, [temp + rcx - 1]
    mov     dword [rbx], ".tmp"
    mov     eax, SYS_GETPID
    syscall
    call    fmt_uint
    lea     rdi, [rbx + 4]
    mov     rcx, rdx
    rep     movsb
    mov     byte [rdi], 0
    mov     eax, SYS_OPEN
    mov     rdi, temp
    mov     esi, O_WRONLY | O_CREAT | 0x80 ;O_EXCL
    mov     edx, 0o666
    syscall
    test    rax, rax
    js      .error
    mov     rdi, rax
    mov     eax, SYS_DUP2
    mov     esi, STDOUT_FILENO
    syscall
    mov     eax, SYS_STAT               ;keep the permissions it had
    mov     rdi, [archive]
    mov     rsi, stat_buf
    syscall
    test    rax, rax
    js      .created
    mov     eax, 91                     ;fchmod
    mov     edi, STDOUT_FILENO
    mov     esi, [stat_buf + 24]
    and     esi, 0o777
    syscall
.created:
    mov     rsi, magic
    mov     edx, 8
    call    out_buf

    mov     rbx, [members]              ;names over 15 bytes go in a table
    mov     r12, [count]
    xor     r13d, r13d
.measure:
    test    r12, r12
    jz      .measured
    mov     rax, [rbx + M_NLEN]
    add     rbx, M_ENTRY
    dec     r12
    cmp     rax, 15
    jbe     .measure
    lea     r13, [r13 + rax + 2]
    jmp     .measure
.measured:
    test    r13, r13
    jz      .members
    lea     rax, [r13 + 1]
    and     rax, -2
    mov     r14, rax
    call    fresh_header
    mov     rdi, header                 ;just "//" and the size
    mov     ecx, H_SIZE
    mov     al, ' '
    rep     stosb
    mov     word [header], "//"
    call    put_header
    mov     rbx, [members]
    mov     r12, [count]
.long_name:
    test    r12, r12
    jz      .long_end
    mov     rdx, [rbx + M_NLEN]
    cmp     rdx, 15
    jbe     .short
    mov     rsi, [rbx + M_NAME]
    call    out_buf
    mov     al, '/'
    call    out_byte
    mov     al, 10
    call    out_byte
.short:
    add     rbx, M_ENTRY
    dec     r12
    jmp     .long_name
.long_end:
    mov     rax, r13
    call    put_even
.members:
    mov     rbx, [members]
    mov     r12, [count]
    xor     r13d, r13d                  ;offset in the name table
.member:
    test    r12, r12
    jz      .written
    cmp     qword [rbx + M_NLEN], 0
    je      .next
    mov     rax, [rbx + M_SIZE]
    call    fresh_header
    mov     rax, [rbx + M_MODE]         ;in octal, at most seven digits
    and     eax, 0x1FFFFF
    bsr     ecx, eax
    jz      .moded
    mov     r8d, eax
    mov     eax, ecx
    xor     edx, edx
    mov     r9d, 3
    div     r9d
    lea     rdi, [header + H_MODE + rax] ;the last digit goes here
.octal:
    mov     eax, r8d
    and     eax, 7
    add     al, '0'
    mov     [rdi], al
    dec     rdi
    shr     r8d, 3
    jnz     .octal
.moded:
    mov     rcx, [rbx + M_NLEN]
    mov     rsi, [rbx + M_NAME]
    mov     rdi, header
    cmp     rcx, 15
    ja      .indirect
    rep     movsb
    mov     byte [rdi], '/'
    jmp     .header
.indirect:
    mov     byte [rdi], '/'
    inc     rdi
    lea     r14, [r13 + rcx + 2]
    mov     rax, r13
    mov     r13, r14
    call    put_field
.header:
    call    put_header
    mov     rsi, [rbx + M_DATA]
    mov     rdx, [rbx + M_SIZE]
    call    out_buf
    mov     rax, [rbx + M_SIZE]
    call    put_even
.next:
    add     rbx, M_ENTRY
    dec     r12
    jmp     .member
.written:
    call    out_flush
    mov     eax, SYS_RENAME
    mov     rdi, temp
    mov     rsi, [archive]
    syscall
    test    rax, rax
    jns     .out
    push    rax
    mov     eax, SYS_UNLINK
    mov     rdi, temp
    syscall
    pop     rax
.error:
    mov     rdi, [archive]
    call    warn_errno
    mov     byte [status], 1
.out:
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret
.long:
    die     1, "archive name too long"
