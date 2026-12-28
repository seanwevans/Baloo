; src/pax.asm -- pax(1): write and list archives.
; Usage: pax -w [-d] [-x ustar] [-f ARCHIVE] [FILE...]
;        pax [-f ARCHIVE]
;
;   -d  do not go into directories
;   -f  the archive, instead of standard output or input
;   -w  write an archive of the files, or of those that standard input names
;   -x  the format; ustar is the only one
;
; Without -w the names of the members are listed, as by "tar tf"; long names
; may be stored in the ways of GNU tar and POSIX pax. When writing, names have
; to fit in the 100 bytes, or 155, a slash and 100 bytes, that ustar has for
; them. The members are files, directories, symbolic links, fifos and devices;
; further links to a file are stored as files of their own.
;
; Extracting, copying, selecting members, and the pax format proper are out of
; scope.

    %include "include/sysdefs.inc"

    %define PROG "pax"

    %include "include/util.inc"
    %include "include/permute.inc"
    %include "include/lines.inc"
    %include "include/accounts.inc"
    %include "include/walk.inc"

    %define SYS_FSTAT 5
    %define BLOCK 512
    %define IN_CAP 65536

; where a header has its fields
    %define H_NAME 0
    %define H_MODE 100
    %define H_UID 108
    %define H_GID 116
    %define H_SIZE 124
    %define H_MTIME 136
    %define H_SUM 148
    %define H_TYPE 156
    %define H_LINK 157
    %define H_MAGIC 257
    %define H_UNAME 265
    %define H_GNAME 297
    %define H_MAJOR 329
    %define H_MINOR 337
    %define H_PREFIX 345

section .bss
    reader      resb LR_SIZE
    header      resb BLOCK
    st_archive  resb 144
    archive     resq 1                  ;-f, or 0
    member_stat resq 1
    long_name   resq 1                  ;from a header of its own
    long_len    resq 1
    opt_d       resb 1
    opt_w       resb 1
    status      resb 1
    in_mem      resb IN_CAP

section .rodata
    optstring   db "df:wx:", 0
    s_ustar     db "ustar", 0
    prefix      db "pax: ", 0
    m_name      db ": the name does not fit in the archive", 10, 0
    m_number    db ": the owner or the size does not fit in the archive", 10, 0
    m_socket    db ": sockets are not archived", 10, 0
    m_short     db ": the file became shorter", 10, 0
    l_path      db "path="

section .text
global _start

_start:
    args_init
.options:
    mov     rdi, optstring
    call    getopt_any
    test    al, al
    jz      .parsed
    cmp     al, 'd'
    je      .d
    cmp     al, 'f'
    je      .f
    cmp     al, 'w'
    je      .w
    cmp     al, 'x'
    jne     .usage
    mov     rdi, [opt_arg]
    mov     rsi, s_ustar
    call    streq
    je      .options
    die     1, "ustar is the only format"
.d:
    mov     byte [opt_d], 1
    jmp     .options
.f:
    mov     rax, [opt_arg]
    mov     [archive], rax
    jmp     .options
.w:
    mov     byte [opt_w], 1
    jmp     .options

.parsed:
    call    next_arg
    mov     rbx, rax
    cmp     byte [opt_w], 0
    je      .list
    mov     rdi, [archive]
    test    rdi, rdi
    jz      .opened
    mov     eax, SYS_OPEN
    mov     esi, O_WRONLY | O_CREAT | O_TRUNC
    mov     edx, 0o666
    syscall
    test    rax, rax
    js      .badarchive
    mov     rdi, rax
    mov     eax, SYS_DUP2
    mov     esi, STDOUT_FILENO
    syscall
.opened:
    mov     eax, SYS_FSTAT              ;it does not go into itself
    mov     edi, STDOUT_FILENO
    mov     rsi, st_archive
    syscall
    mov     qword [walk_pre], add_member
    mov     qword [walk_post], .nothing
    test    rbx, rbx
    jz      .names
.operand:
    call    .add
    call    next_arg
    mov     rbx, rax
    test    rax, rax
    jnz     .operand
    jmp     .finish
.names:
    mov     rdi, reader
    call    lr_next
    jc      .names_end
    mov     byte [rsi + rdx], 0
    mov     rbx, rsi
    call    .add
    jmp     .names
.names_end:
    mov     rax, [reader + LR_ERR]
    test    rax, rax
    jz      .finish
    xor     edi, edi
    call    warn_errno
    mov     byte [status], 1
.finish:                                ;two empty blocks
    call    clear_header
    call    out_header
    call    out_header
    movzx   edi, byte [status]
    or      dil, [walk_failed]
    jmp     finish_rdi
.add:
    mov     rdi, rbx
    xor     esi, esi
    cmp     byte [opt_d], 0
    jne     .walk
    mov     esi, WALK_RECURSE
.walk:
    call    walk
.nothing:
    ret

.list:
    test    rbx, rbx
    jnz     .select
    mov     rdi, [archive]
    test    rdi, rdi
    jz      list
    mov     eax, SYS_OPEN
    xor     esi, esi
    xor     edx, edx
    syscall
    test    rax, rax
    js      .badarchive
    mov     rdi, rax
    mov     eax, SYS_DUP2
    xor     esi, esi
    syscall
    jmp     list
.badarchive:
    mov     rdi, [archive]
    call    warn_errno
    finish  1
.select:
    die     1, "selecting members is not supported"
.usage:
    usage   1, "pax -w [-d] [-x ustar] [-f ARCHIVE] [FILE...], pax [-f ARCHIVE]"

; ---------------------------------------------------------------------------
; Writing
; ---------------------------------------------------------------------------

; add_member: put walk_path, stat rsi, in the archive
add_member:
    push    rbx
    push    r12
    push    r13
    mov     rbx, rsi
    mov     [member_stat], rsi
    mov     r12, -1                     ;descriptor
    xor     r13d, r13d                  ;size
    mov     rax, [rbx + ST_DEV]
    cmp     rax, [st_archive + ST_DEV]
    jne     .other
    mov     rax, [rbx + ST_INO]
    cmp     rax, [st_archive + ST_INO]
    je      .out
.other:
    call    clear_header
    mov     eax, [rbx + ST_MODE]
    and     eax, S_IFMT
    shr     eax, 12
    mov     cl, '0'
    cmp     eax, 8
    je      .file
    mov     cl, '5'
    cmp     eax, 4
    je      .typed
    mov     cl, '2'
    cmp     eax, 10
    je      .link
    mov     cl, '6'
    cmp     eax, 1
    je      .typed
    mov     cl, '3'
    cmp     eax, 2
    je      .device
    mov     cl, '4'
    cmp     eax, 6
    je      .device
    mov     rsi, m_socket
    jmp     .complain

.file:
    mov     [header + H_TYPE], cl
    mov     eax, SYS_OPEN
    mov     rdi, walk_path
    xor     esi, esi
    xor     edx, edx
    syscall
    test    rax, rax
    js      .fail
    mov     r12, rax
    mov     eax, SYS_FSTAT              ;it may have changed
    mov     rdi, r12
    mov     rsi, rbx
    syscall
    mov     r13, [rbx + 48]
    jmp     .named
.link:
    mov     [header + H_TYPE], cl
    mov     eax, SYS_READLINK
    mov     rdi, walk_path
    mov     rsi, in_mem
    mov     edx, IN_CAP
    syscall
    test    rax, rax
    js      .fail
    cmp     rax, 100
    ja      .badname
    mov     rcx, rax
    mov     rsi, in_mem
    mov     rdi, header + H_LINK
    rep     movsb
    jmp     .named
.device:
    mov     [header + H_TYPE], cl
    mov     rax, [rbx + 40]             ;st_rdev
    mov     rdx, rax
    shr     rdx, 32
    and     edx, 0xFFFFF000
    mov     ecx, eax
    shr     ecx, 8
    and     ecx, 0xFFF
    or      edx, ecx                    ;major
    mov     rcx, rax
    shr     rcx, 12
    and     ecx, 0xFFFFFF00
    movzx   eax, al
    or      ecx, eax                    ;minor
    push    rcx
    mov     eax, edx
    mov     rdi, header + H_MAJOR
    mov     ecx, 7
    call    put_octal
    pop     rax
    jc      .badnumber
    mov     rdi, header + H_MINOR
    mov     ecx, 7
    call    put_octal
    jc      .badnumber
    jmp     .named
.typed:
    mov     [header + H_TYPE], cl
.named:
    call    put_name
    jc      .badname
    mov     eax, [rbx + ST_MODE]
    and     eax, 0o7777
    mov     rdi, header + H_MODE
    mov     ecx, 7
    call    put_octal
    mov     eax, [rbx + 28]
    mov     rdi, header + H_UID
    mov     ecx, 7
    call    put_octal
    jc      .badnumber
    mov     eax, [rbx + 32]
    mov     rdi, header + H_GID
    mov     ecx, 7
    call    put_octal
    jc      .badnumber
    mov     rax, r13
    mov     rdi, header + H_SIZE
    mov     ecx, 11
    call    put_octal
    jc      .badnumber
    mov     rax, [rbx + 88]             ;before 1970 is not possible either
    test    rax, rax
    jns     .time
    xor     eax, eax
.time:
    mov     rdi, header + H_MTIME
    mov     ecx, 11
    call    put_octal
    jc      .badnumber
    mov     dword [header + H_MAGIC], 'usta'
    mov     dword [header + H_MAGIC + 4], 0x30300072 ;"r", 0, "00"
    mov     edi, [rbx + 28]
    call    uid_name
    mov     rdi, header + H_UNAME
    call    .account
    mov     edi, [rbx + 32]
    call    gid_name
    mov     rdi, header + H_GNAME
    call    .account
    call    checksum
    mov     rdi, header + H_SUM
    mov     ecx, 6
    call    put_octal
    mov     word [header + H_SUM + 6], 0x2000 ;0, " "
    call    out_header
    test    r12, r12
    js      .out
    call    put_data
    jmp     .out

.account:                               ;31 bytes of rsi, rdx to rdi
    jc      .unknown
    mov     rcx, rdx
    cmp     rcx, 31
    ja      .unknown
    rep     movsb
.unknown:
    ret

.badname:
    mov     rsi, m_name
    jmp     .complain
.badnumber:
    mov     rsi, m_number
.complain:
    call    complain
    jmp     .out
.fail:
    mov     rdi, walk_path
    call    warn_errno
    mov     byte [status], 1
.out:
    test    r12, r12
    js      .closed
    mov     eax, SYS_CLOSE
    mov     rdi, r12
    syscall
.closed:
    pop     r13
    pop     r12
    pop     rbx
    clc
    ret

; complain: "pax: walk_path" and then rsi
complain:
    push    rsi
    mov     rsi, prefix
    call    err_str
    mov     rsi, walk_path
    call    err_str
    pop     rsi
    call    err_str
    mov     byte [status], 1
    ret

; put_name: walk_path to the header, a directory with a slash. CF set when it
; does not fit.
put_name:
    mov     rdx, [walk_len]
    mov     rsi, walk_path
    cmp     byte [header + H_TYPE], '5'
    jne     .measure
    cmp     byte [rsi + rdx - 1], '/'
    je      .measure
    cmp     rdx, WALK_PATH_CAP - 1
    jae     .bad
    mov     byte [rsi + rdx], '/'       ;for a moment
    inc     rdx
.measure:
    mov     rcx, rdx
    cmp     rdx, 100
    jbe     .short
    sub     rcx, 101                    ;the first slash that leaves 100
.slash:
    cmp     rcx, 155
    ja      .no
    lea     rax, [rcx + 1]
    cmp     rax, rdx
    jae     .no
    cmp     byte [rsi + rcx], '/'
    je      .split
    inc     rcx
    jmp     .slash
.split:
    test    rcx, rcx
    jz      .no
    push    rcx
    mov     rdi, header + H_PREFIX
    rep     movsb
    pop     rax
    inc     rsi
    mov     rcx, rdx
    sub     rcx, rax
    dec     rcx
.short:
    mov     rdi, header + H_NAME
    rep     movsb
    call    .restore
    clc
    ret
.no:
    call    .restore
.bad:
    stc
    ret
.restore:
    mov     rcx, [walk_len]
    mov     byte [walk_path + rcx], 0
    ret

; put_data: r13 bytes of the descriptor r12, padded to whole blocks
put_data:
    push    r14
    mov     r14, r13
.more:
    test    r14, r14
    jz      .pad
    mov     eax, SYS_READ
    mov     rdi, r12
    mov     rsi, in_mem
    mov     edx, IN_CAP
    cmp     rdx, r14
    jbe     .read
    mov     rdx, r14
.read:
    syscall
    cmp     rax, -EINTR
    je      .more
    test    rax, rax
    js      .fail
    jz      .ended
    sub     r14, rax
    mov     rdx, rax
    mov     rsi, in_mem
    call    out_buf
    jmp     .more
.fail:
    mov     rdi, walk_path
    call    warn_errno
    mov     byte [status], 1
    jmp     .pad
.ended:
    mov     rsi, m_short
    call    complain
.pad:                                   ;also for what could not be read
    lea     rcx, [r13 + BLOCK - 1]
    and     rcx, -BLOCK
    sub     rcx, r13
    add     r14, rcx
.zero:
    test    r14, r14
    jz      .out
    xor     eax, eax
    call    out_byte
    dec     r14
    jmp     .zero
.out:
    pop     r14
    ret

clear_header:
    mov     rdi, header
    xor     eax, eax
    mov     ecx, BLOCK
    rep     stosb
    ret

out_header:
    mov     rsi, header
    mov     edx, BLOCK
    jmp     out_buf

; put_octal: rcx digits of rax at rdi; CF set when that is not enough
put_octal:
    mov     edx, eax
    and     edx, 7
    add     dl, '0'
    mov     [rdi + rcx - 1], dl
    shr     rax, 3
    dec     rcx
    jnz     put_octal
    neg     rax                         ;CF = is there anything left?
    ret

; checksum: eax = that of the header, where its own field counts as spaces
checksum:
    xor     eax, eax
    xor     ecx, ecx
.byte:
    movzx   edx, byte [header + rcx]
    lea     esi, [rcx - H_SUM]
    cmp     esi, 8
    jae     .add
    mov     edx, ' '
.add:
    add     eax, edx
    inc     ecx
    cmp     ecx, BLOCK
    jb      .byte
    ret

; ---------------------------------------------------------------------------
; Listing
; ---------------------------------------------------------------------------
list:
    call    read_header
    jc      .end                        ;nothing at all is fine as well
    cmp     byte [header], 0
    je      .end
    call    checksum
    mov     ebx, eax
    mov     rsi, header + H_SUM
    mov     ecx, 8
    call    get_octal
    cmp     rax, rbx
    jne     .bad
    mov     rsi, header + H_SIZE
    mov     ecx, 12
    call    get_octal
    test    rax, rax
    js      .bad
    mov     r12, rax
    mov     bl, [header + H_TYPE]
    cmp     bl, 'x'
    je      .extended
    cmp     bl, 'L'
    je      .longname
    cmp     bl, 'g'
    je      .skip
    cmp     bl, 'K'
    je      .skip
    mov     rsi, [long_name]
    mov     rdx, [long_len]
    test    rsi, rsi
    jz      .own
    mov     qword [long_name], 0
    call    out_buf
    jmp     .listed
.own:
    cmp     dword [header + H_MAGIC], 'usta'
    jne     .name
    cmp     word [header + H_MAGIC + 4], 'r' ;GNU's own has other things there
    jne     .name
    cmp     byte [header + H_PREFIX], 0
    je      .name
    mov     rsi, header + H_PREFIX
    mov     ecx, 155
    call    out_field
    mov     al, '/'
    call    out_byte
.name:
    mov     rsi, header + H_NAME
    mov     ecx, 100
    call    out_field
.listed:
    mov     al, 10
    call    out_byte
    sub     bl, '1'                     ;links, directories and so on have no
    cmp     bl, 6 - 1                   ;data, whatever the size is
    ja      .skip
    xor     r12d, r12d
.skip:
    add     r12, BLOCK - 1
    jc      .bad
    and     r12, -BLOCK
.data:
    test    r12, r12
    jz      list
    mov     edx, IN_CAP
    cmp     rdx, r12
    jbe     .read
    mov     rdx, r12
.read:
    mov     rsi, in_mem
    call    read_full
    jc      .short
    sub     r12, rax
    jmp     .data
.end:
    finish  0
.bad:
    die     1, "this is not a tar archive, or it is damaged"
.short:
    die     1, "the archive is incomplete"

; a header with the name of the next member: just that in GNU's format...
.longname:
    call    load
    mov     rsi, rax
    xor     edx, edx
.measure:
    cmp     rdx, r13
    jae     .keep
    cmp     byte [rsi + rdx], 0
    je      .keep
    inc     rdx
    jmp     .measure
.keep:
    mov     [long_name], rsi
    mov     [long_len], rdx
    jmp     list
; ...and in that of POSIX records "LENGTH KEY=VALUE" with a newline
.extended:
    call    load
    mov     rbx, rax                    ;record
    lea     r12, [rax + r13]            ;end of all
.record:
    cmp     rbx, r12
    jae     list
    xor     eax, eax
    mov     rsi, rbx
.length:
    movzx   ecx, byte [rsi]
    inc     rsi
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .lengthened
    lea     rax, [rax + rax*4]
    lea     rax, [rcx + rax*2]
    cmp     rax, r13
    ja      .bad
    jmp     .length
.lengthened:
    lea     rbp, [rbx + rax]            ;end of this one
    cmp     rbp, r12
    ja      .bad
    lea     rcx, [rsi + 5]
    cmp     rsi, rbp
    jae     .bad
    cmp     rcx, rbp
    jae     .nextrecord
    push    rsi
    mov     rdi, l_path
    mov     ecx, 5
    repe    cmpsb
    pop     rsi
    jne     .nextrecord
    add     rsi, 5
    mov     rdx, rbp
    sub     rdx, rsi
    dec     rdx
    mov     [long_name], rsi
    mov     [long_len], rdx
.nextrecord:
    mov     rbx, rbp
    jmp     .record

; load: the r12 bytes of a member -> rax, r13 = their number
load:
    mov     r13, r12
    cmp     r12, 1 << 24                ;no name is that long
    ja      list.bad
    add     r12, BLOCK - 1
    and     r12, -BLOCK
    lea     rdi, [r12 + 1]
    call    xalloc
    push    rax
    mov     rsi, rax
    mov     rdx, r12
    call    read_full
    pop     rax
    jc      list.short
    ret

; read_header: the next one; CF set at the end
read_header:
    mov     rsi, header
    mov     edx, BLOCK
    call    read_full
    jnc     .out
    test    rax, rax
    jnz     list.short
    stc
.out:
    ret

; read_full: rdx bytes to rsi; CF set and rax = their number if there are less
read_full:
    push    rbx
    push    r12
    push    r13
    xor     ebx, ebx
    mov     r12, rsi
    mov     r13, rdx
.more:
    cmp     rbx, r13
    jae     .full
    mov     eax, SYS_READ
    xor     edi, edi
    lea     rsi, [r12 + rbx]
    mov     rdx, r13
    sub     rdx, rbx
    syscall
    cmp     rax, -EINTR
    je      .more
    test    rax, rax
    js      .fail
    jz      .ended
    add     rbx, rax
    jmp     .more
.ended:
    stc
    jmp     .out
.full:
    clc
.out:
    mov     rax, rbx
    pop     r13
    pop     r12
    pop     rbx
    ret
.fail:
    mov     rdi, [archive]
    call    warn_errno
    finish  1

; get_octal: the number in the rcx bytes at rsi -> rax; also as GNU tar stores
; it when it is too large for that
get_octal:
    xor     eax, eax
    test    byte [rsi], 0x80
    jnz     .binary
.blank:
    cmp     byte [rsi], ' '
    jne     .digit
    inc     rsi
    dec     ecx
    jnz     .blank
    ret
.digit:
    movzx   edx, byte [rsi]
    inc     rsi
    sub     edx, '0'
    cmp     edx, 7
    ja      .out
    lea     rax, [rdx + rax*8]
    dec     ecx
    jnz     .digit
.out:
    ret
.binary:
    mov     rax, [rsi + rcx - 8]
    bswap   rax
    ret

; out_field: the string in the rcx bytes at rsi
out_field:
    xor     edx, edx
.char:
    cmp     byte [rsi + rdx], 0
    je      .out
    inc     edx
    cmp     edx, ecx
    jb      .char
.out:
    jmp     out_buf
