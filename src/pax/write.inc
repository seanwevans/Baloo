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
    jne     .other
    pop     r13                         ;nor is the directory that is copied to
    pop     r12
    pop     rbx
    stc
    ret
.other:
    test    edx, edx
    jnz     .below
    mov     rax, [rbx + ST_DEV]
    mov     [top_dev], rax
.below:
    call    clear_header
    mov     qword [ext_len], 0
    call    new_name
    jc      .out                        ;it is not wanted
    cmp     byte [opt_v], 0
    je      .quiet
    mov     rsi, out_name
    call    err_str
    mov     rsi, util_nl
    call    err_str
.quiet:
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
    mov     rsi, w_socket
    jmp     .complain

.file:
    mov     byte [link_new], 0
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
    cmp     byte [format], FORMAT_CPIO  ;that only has the numbers
    jae     .named
    cmp     qword [rbx + ST_NLINK], 1
    jbe     .named
    mov     rax, [rbx + ST_DEV]         ;is it in the archive already?
    mov     [file_id], rax
    mov     rax, [rbx + ST_INO]
    mov     [file_id + 8], rax
    mov     rsi, file_id
    mov     edx, 16
    call    table_find
    test    rax, rax
    jz      .named
    mov     rsi, [rax + N_VALUE]
    call    length
    cmp     rdx, 100
    jbe     .again
    cmp     byte [format], FORMAT_USTAR
    je      .named                      ;then it is there twice
.again:
    mov     byte [header + H_TYPE], '1'
    cmp     byte [linkdata], 0
    jne     .with_data
    xor     r13d, r13d
.with_data:
    call    put_link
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
    mov     rdx, rax
    cmp     byte [format], FORMAT_CPIO
    jae     .target
    cmp     rax, 100
    jbe     .fits
    cmp     byte [format], FORMAT_USTAR
    je      .badname
.fits:
    mov     rsi, in_mem
    call    put_link
    jmp     .named
.target:                                ;is the data for cpio
    mov     r13, rax
    jmp     .named
.device:
    mov     [header + H_TYPE], cl
    cmp     byte [format], FORMAT_CPIO
    jae     .named
    mov     rax, [rbx + 40]             ;st_rdev
    call    split_device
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
    cmp     byte [format], FORMAT_CPIO
    jb      .tar
    call    out_cpio
    jc      .badnumber
    movzx   eax, byte [header + H_TYPE]
    cmp     al, '0'
    je      .data
    cmp     al, '2'
    jne     .out
    mov     rsi, in_mem
    mov     rdx, r13
    call    out_buf
    call    out_pad
    jmp     .out
.tar:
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
    mov     rsi, k_uid
    call    put_number
    jc      .badnumber
    mov     eax, [rbx + 32]
    mov     rdi, header + H_GID
    mov     ecx, 7
    mov     rsi, k_gid
    call    put_number
    jc      .badnumber
    mov     rax, r13
    mov     rdi, header + H_SIZE
    mov     ecx, 11
    mov     rsi, k_size
    call    put_number
    jc      .badnumber
    call    put_times
    jc      .badnumber
    call    put_magic
    mov     edi, [rbx + 28]
    call    uid_name
    mov     rdi, header + H_UNAME
    mov     r8, k_uname
    call    .account
    mov     edi, [rbx + 32]
    call    gid_name
    mov     rdi, header + H_GNAME
    mov     r8, k_gname
    call    .account
    cmp     byte [format], FORMAT_USTAR
    je      .extended
    cmp     byte [no_rename], 0
    jne     .extended
    mov     rdi, each_o
    call    add_records
    test    r13, r13
    jz      .extended
    cmp     byte [header + H_TYPE], '1' ;only with such a header do links have
    jne     .extended                   ;data
    cmp     qword [ext_len], 0
    jne     .extended
    mov     rsi, k_link
    mov     rdx, header + H_LINK
    xor     ecx, ecx
.link_length:
    cmp     byte [rdx + rcx], 0
    je      .link_record
    inc     ecx
    cmp     ecx, 100
    jb      .link_length
.link_record:
    call    ext_add
.extended:
    mov     byte [ext_type], 'x'
    call    out_extended
    call    out_summed
    test    r12, r12
    js      .out
    cmp     byte [header + H_TYPE], '1'
    je      .data
    cmp     qword [rbx + ST_NLINK], 1
    jbe     .data
    mov     rsi, out_name               ;further links refer to this one
    mov     rdx, [new_len]
    call    keep_string
    push    rax
    mov     rsi, file_id
    mov     edx, 16
    call    table_find
    test    rax, rax
    jz      .new
    pop     rdx
    jmp     .data
.new:
    mov     rsi, file_id
    mov     edx, 16
    pop     rdi
    call    table_add
.data:
    call    put_data
    jmp     .out

.account:                               ;31 bytes of rsi, rdx to rdi, or all
    jc      .unknown                    ;for the key r8
    mov     rcx, rdx
    cmp     rcx, 31
    ja      .long_account
    rep     movsb
.unknown:
    ret
.long_account:
    cmp     byte [format], FORMAT_USTAR
    je      .unknown
    cmp     rcx, 255
    ja      .unknown
    mov     rdx, rsi
    mov     rsi, r8
    jmp     ext_add

.badname:
    mov     rsi, w_name
    jmp     .complain
.badnumber:
    mov     rsi, w_number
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
    cmp     byte [opt_t], 0
    je      .close
    mov     rsi, rbx
    call    reset_atime
.close:
    mov     eax, SYS_CLOSE
    mov     rdi, r12
    syscall
.closed:
    mov     rax, [rbx + ST_DEV]
    cmp     byte [opt_X], 0
    pop     r13
    pop     r12
    pop     rbx
    je      .enter
    cmp     rax, [top_dev]
    jne     .stay
.enter:
    clc
    ret
.stay:
    stc
    ret

; reset_atime: with -t, the time of access of walk_path from its struct stat rsi
reset_atime:
    cmp     byte [opt_t], 0
    je      .out
    mov     rax, [rsi + ST_ATIME]
    mov     [time_mem], rax
    mov     rax, [rsi + ST_ATIME + 8]
    mov     [time_mem + 8], rax
    mov     qword [time_mem + 24], TIME_OMIT
    mov     eax, SYS_UTIMENSAT
    mov     rdi, AT_CWD
    mov     rsi, walk_path
    mov     rdx, time_mem
    xor     r10d, r10d
    syscall
.out:
    ret

; new_name: [out_name] = walk_path as -s and -i change it; CF set when the file
; is not wanted, for that or, with -u, as the archive has it already
new_name:
    mov     rsi, walk_path
    mov     rdx, [walk_len]
    cmp     byte [no_rename], 0
    jne     .renamed
    call    rename
    test    rdx, rdx
    jz      .no
.renamed:
    mov     [new_len], rdx
    mov     rcx, rdx
    mov     rdi, out_name
    rep     movsb
    mov     byte [rdi], 0
    cmp     byte [opt_u], 0
    je      .yes
    cmp     byte [opt_a], 0
    je      .yes
    mov     rsi, out_name
    mov     al, 'U'
    call    find_name
    test    rax, rax
    jz      .yes
    mov     rcx, [rax + N_VALUE]
    mov     rax, [rcx]
    cmp     [rbx + ST_MTIME], rax
    jg      .yes
    jl      .no
    mov     rax, [rcx + 8]
    cmp     [rbx + ST_MTIME + 8], rax
    jbe     .no
.yes:
    clc
    ret
.no:
    stc
    ret

; find_name: rax = the entry for the rdx bytes at rsi in the names of kind al, or 0;
; with slashes at the end left out. Leaves the key in rsi, rdx for table_add.
find_name:
    mov     [key_mem], al
.slash:
    test    rdx, rdx
    jz      .stripped
    cmp     byte [rsi + rdx - 1], '/'
    jne     .stripped
    dec     rdx
    jmp     .slash
.stripped:
    xor     eax, eax
    cmp     rdx, NAME_CAP
    ja      .out
    mov     rdi, key_mem + 1
    mov     rcx, rdx
    rep     movsb
    mov     rsi, key_mem
    inc     rdx
    jmp     table_find
.out:
    ret

; complain: "pax: walk_path" and then rsi
complain:
    push    rsi
    mov     rsi, s_prog
    call    err_str
    mov     rsi, walk_path
    call    err_str
    pop     rsi
    call    err_str
    mov     byte [status], 1
    ret

; put_name: out_name to the header, a directory with a slash, or to the extended
; one. CF set when it does not fit.
put_name:
    mov     rdx, [new_len]
    mov     rsi, out_name
    cmp     byte [header + H_TYPE], '5'
    jne     .measure
    cmp     byte [rsi + rdx - 1], '/'
    je      .measure
    mov     byte [rsi + rdx], '/'
    inc     rdx
    mov     [new_len], rdx
    mov     byte [rsi + rdx], 0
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
    clc
    ret
.no:
    cmp     byte [format], FORMAT_USTAR
    je      .bad
    push    rsi
    mov     rcx, rdx
    mov     rdx, rsi
    mov     rsi, k_path
    call    ext_add
    pop     rsi
    mov     edx, 99                     ;for programs that ignore that
    mov     ecx, 99
    jmp     .short
.bad:
    stc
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
    mov     rsi, w_short
    call    complain
.pad:                                   ;also for what could not be read
    call    pad_mask
    mov     rcx, r13
    neg     rcx
    and     rcx, rax
    add     r14, rcx
    add     rcx, r13
    add     [written], rcx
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

; pad_mask: rax = 1 less than what the size of data in the archive is a multiple of
pad_mask:
    mov     eax, BLOCK - 1
    cmp     byte [format], FORMAT_CPIO
    jb      .out
    mov     eax, 0
    je      .out
    mov     eax, 3
.out:
    ret

; out_pad: zeros after data of r13 bytes, which are counted here
out_pad:
    push    rbx
    call    pad_mask
    mov     rbx, r13
    neg     rbx
    and     rbx, rax
    lea     rax, [rbx + r13]
    add     [written], rax
.zero:
    dec     rbx
    js      .out
    xor     eax, eax
    call    out_byte
    jmp     .zero
.out:
    pop     rbx
    ret

; split_device: the st_rdev rax -> edx = major, ecx = minor number
split_device:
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
    ret

; add_records: those of the list rdi, for the extended header
add_records:
    push    rbx
    mov     rbx, [rdi]
.next:
    test    rbx, rbx
    jz      .out
    mov     rsi, [rbx + L_VALUE]
    call    length
    mov     rcx, rdx
    mov     rdx, rsi
    mov     rsi, [rbx + L_KEY]
    call    ext_add
    mov     rbx, [rbx + L_NEXT]
    jmp     .next
.out:
    pop     rbx
    ret

; out_global: the global header with what -o has for it
out_global:
    cmp     byte [format], FORMAT_PAX
    jne     .out
    mov     qword [ext_len], 0
    mov     rdi, global_o
    call    add_records
    mov     byte [ext_type], 'g'
    call    out_extended
.out:
    ret

; header_name: that of the extended header, as -o has it
header_name:
    push    rbx
    push    r12
    mov     r12, header + H_NAME
    mov     rbx, [ext_name]
    cmp     byte [ext_type], 'g'
    jne     .which
    mov     rbx, [glob_name]
    test    rbx, rbx
    jnz     .next
    mov     rbx, s_global
    jmp     .next
.which:
    test    rbx, rbx
    jnz     .next
    mov     rsi, s_extended
    mov     rdi, r12
    mov     ecx, s_extended_len
    rep     movsb
    jmp     .out
.next:
    mov     al, [rbx]
    inc     rbx
    test    al, al
    jz      .out
    cmp     al, '%'
    jne     .char
    mov     al, [rbx]
    inc     rbx
    test    al, al
    jz      .out
    cmp     al, 'd'
    je      .directory
    cmp     al, 'f'
    je      .base
    cmp     al, 'p'
    je      .process
    cmp     al, 'n'
    jne     .char
    mov     eax, 1
    jmp     .number
.char:
    mov     [one], al
    mov     rsi, one
    mov     edx, 1
.add:                                   ;as much as there is room for
    mov     rcx, header + H_NAME + 100
    sub     rcx, r12
    cmp     rdx, rcx
    cmova   rdx, rcx
    mov     rcx, rdx
    mov     rdi, r12
    rep     movsb
    mov     r12, rdi
    jmp     .next
.process:
    mov     eax, SYS_GETPID
    syscall
.number:
    mov     rdi, time_mem
    call    to_digits
    mov     rsi, time_mem
    mov     rdx, rdi
    sub     rdx, rsi
    jmp     .add
.base:
    call    .split
    jmp     .add
.directory:
    call    .split
    mov     rdx, rsi
    mov     rsi, out_name
    sub     rdx, rsi
    jz      .here
    cmp     rdx, 1
    je      .add
    dec     rdx                         ;without the slash
    jmp     .add
.here:
    mov     al, '.'
    jmp     .char
.split:                                 ;rsi, rdx = the last part of out_name
    mov     rdx, [new_len]
.slash:
    cmp     rdx, 1
    jbe     .stripped
    cmp     byte [out_name + rdx - 1], '/'
    jne     .stripped
    dec     rdx
    jmp     .slash
.stripped:
    mov     rcx, rdx
.look:
    test    rcx, rcx
    jz      .found
    cmp     byte [out_name + rcx - 1], '/'
    je      .found
    dec     rcx
    jmp     .look
.found:
    lea     rsi, [out_name + rcx]
    sub     rdx, rcx
    ret
.out:
    pop     r12
    pop     rbx
    ret

; out_end: the end of the archive, and zeros until its size is right
out_end:
    push    rbx
    cmp     byte [format], FORMAT_CPIO
    jae     .cpio
    call    clear_header                ;two empty blocks
    call    out_header
    call    out_header
    mov     ebx, 10240
    jmp     .fill
.cpio:
    mov     rsi, s_trailer
    mov     rdi, out_name
    mov     ecx, 11
    rep     movsb
    mov     qword [new_len], 10
    mov     rdi, cf
    mov     ecx, 13
    xor     eax, eax
    rep     stosq
    mov     qword [cf + 5 * 8], 1
    call    out_fields
    mov     ebx, 5120
.fill:
    cmp     byte [no_rename], 0
    jne     .out
    mov     rcx, [block_size]
    test    rcx, rcx
    cmovnz  rbx, rcx
    mov     rax, [written]
    xor     edx, edx
    div     rbx
    test    rdx, rdx
    jz      .out
    sub     rbx, rdx
.zero:
    xor     eax, eax
    call    out_byte
    dec     rbx
    jnz     .zero
.out:
    pop     rbx
    ret

; out_cpio: the header for the file rbx with r13 bytes; CF set when a number does
; not fit. [cf] has them in the order of the old format: device, inode, mode,
; uid, gid, links, special device, mtime, length of the name, size; and then
; the major and the minor number of the special device.
out_cpio:
    push    r12
    mov     eax, [rbx + ST_MODE]
    mov     [cf + 2 * 8], rax
    mov     eax, [rbx + 28]
    mov     [cf + 3 * 8], rax
    mov     eax, [rbx + 32]
    mov     [cf + 4 * 8], rax
    mov     rax, [rbx + ST_NLINK]
    mov     [cf + 5 * 8], rax
    mov     rax, [rbx + ST_MTIME]
    xor     ecx, ecx
    test    rax, rax
    cmovs   rax, rcx
    mov     [cf + 7 * 8], rax
    mov     [cf + 9 * 8], r13
    mov     [cf + 6 * 8], rcx
    mov     [cf + 10 * 8], rcx
    mov     [cf + 11 * 8], rcx
    movzx   eax, byte [header + H_TYPE]
    sub     al, '3'
    cmp     al, 1
    ja      .number
    mov     rax, [rbx + 40]
    call    split_device
    mov     [cf + 10 * 8], rdx
    mov     [cf + 11 * 8], rcx
    mov     rax, rdx
    shl     rax, 8
    or      rax, rcx
    cmp     rcx, 256
    jb      .special
    or      rax, 1 << 30                ;more than there is room for
.special:
    mov     [cf + 6 * 8], rax
.number:                                ;links have to have the same number
    mov     r12, [id_next]
    cmp     byte [header + H_TYPE], '0'
    jne     .new
    cmp     qword [rbx + ST_NLINK], 1
    jbe     .new
    mov     rax, [rbx + ST_DEV]
    mov     [link_key], rax
    mov     rax, [rbx + ST_INO]
    mov     [link_key + 8], rax
    call    find_link
    test    rax, rax
    jz      .first
    mov     r12, [rax + N_VALUE]
    jmp     .known
.first:
    mov     rdi, r12
    call    table_add
.new:
    inc     qword [id_next]
.known:
    mov     rax, r12
    shr     rax, 18
    mov     [cf], rax
    and     r12d, (1 << 18) - 1
    mov     [cf + 8], r12
    pop     r12
; out_fields: write [cf] and out_name
out_fields:
    push    rbx
    push    r12
    push    r13
    mov     rax, [new_len]
    inc     rax
    mov     [cf + 8 * 8], rax
    mov     r12, cf_raw
    xor     ebx, ebx
    cmp     byte [format], FORMAT_NEW
    je      .hex
    mov     rsi, s_cpio_old
    call    .magic
.old:
    movzx   ecx, byte [f_old + rbx]
    test    ecx, ecx
    jz      .put
    mov     rax, [cf + rbx*8]
    mov     rdi, r12
    add     r12, rcx
    inc     ebx
    call    put_octal
    jnc     .old
.bad:
    stc
    jmp     .out
.hex:
    mov     rsi, s_cpio_new
    call    .magic
.each:
    mov     al, [.order + rbx]
    movzx   eax, al
    mov     rax, [cf + rax*8]
    test    ebx, ebx
    jnz     .digits
    mov     rcx, [cf]                   ;the whole number
    shl     rcx, 18
    or      rax, rcx
.digits:
    mov     rcx, rax
    shr     rcx, 32
    jnz     .bad
    mov     ecx, 8
.digit:
    rol     eax, 4
    mov     edx, eax
    and     edx, 15
    mov     dl, [hex_digits + rdx]
    mov     [r12], dl
    inc     r12
    dec     ecx
    jnz     .digit
    inc     ebx
    cmp     ebx, 13
    jb      .each
.put:
    mov     rsi, cf_raw
    mov     rdx, r12
    sub     rdx, rsi
    mov     r12, rdx
    call    out_buf
    mov     rsi, out_name
    mov     rdx, [new_len]
    inc     rdx
    lea     r13, [r12 + rdx]
    call    out_buf
    call    out_pad
    clc
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret
.magic:
    mov     rdi, r12
    mov     ecx, 6
    rep     movsb
    mov     r12, rdi
    ret
section .rodata
.order:                                 ;of the numbers in the new format; 12 is 0
    db      1, 2, 3, 4, 5, 7, 9, 12, 12, 10, 11, 8, 12
section .text

; find_link: rax = the entry for the file with the numbers [link_key], or 0
find_link:
    mov     byte [key_mem], 'H'
    mov     rax, [link_key]
    mov     [key_mem + 1], rax
    mov     rax, [link_key + 8]
    mov     [key_mem + 9], rax
    mov     rsi, key_mem
    mov     edx, 17
    jmp     table_find

clear_header:
    mov     rdi, header
    xor     eax, eax
    mov     ecx, BLOCK
    rep     stosb
    ret

out_header:
    mov     rsi, header
    mov     edx, BLOCK
    add     [written], rdx
    jmp     out_buf

; put_link: rdx bytes at rsi as the target of the link
put_link:
    cmp     rdx, 100
    jbe     .short
    push    rsi
    mov     rcx, rdx
    mov     rdx, rsi
    mov     rsi, k_link
    call    ext_add
    pop     rsi
    mov     edx, 99
.short:
    mov     rcx, rdx
    mov     rdi, header + H_LINK
    rep     movsb
    ret

; put_number: like put_octal, but one that does not fit goes to the extended
; header as rsi, if there can be one
put_number:
    push    rax
    push    rdi
    push    rcx
    call    put_octal
    pop     rcx
    pop     rdi
    pop     rax
    jnc     .out
    cmp     byte [format], FORMAT_USTAR
    je      .bad
    push    rsi
    push    rax
    xor     eax, eax
    call    put_octal
    pop     rax
    mov     rdi, time_mem
    call    to_digits
    pop     rsi
    mov     rdx, time_mem
    mov     rcx, rdi
    sub     rcx, rdx
    call    ext_add
    clc
.out:
    ret
.bad:
    stc
    ret

; to_digits: the number rax to rdi, which goes past it
to_digits:
    mov     ecx, 10
    xor     esi, esi
.digit:
    xor     edx, edx
    div     rcx
    add     edx, '0'
    push    rdx
    inc     esi
    test    rax, rax
    jnz     .digit
.store:
    pop     rax
    stosb
    dec     esi
    jnz     .store
    ret

; put_times: those of the stat rbx. ustar has whole seconds from 1970 on.
; CF set when that is not enough.
put_times:
    mov     rax, [rbx + ST_MTIME]
    test    rax, rax
    js      .odd
    mov     rdi, header + H_MTIME
    mov     ecx, 11
    call    put_octal
    jc      .odd
    cmp     byte [format], FORMAT_PAX
    je      .both
    clc
    ret
.odd:
    xor     eax, eax
    mov     rdi, header + H_MTIME
    mov     ecx, 11
    call    put_octal
    cmp     byte [format], FORMAT_USTAR
    jne     .extended
    bt      qword [rbx + ST_MTIME], 63
    cmc                                 ;before 1970 it is just 1970
    ret
.both:
    mov     rsi, k_atime
    lea     rdi, [rbx + ST_ATIME]
    call    .put
.extended:
    mov     rsi, k_mtime
    lea     rdi, [rbx + ST_MTIME]
.put:
    push    rsi
    mov     rax, [rdi]
    mov     r8, [rdi + 8]
    mov     rdi, time_mem
    test    rax, rax
    jns     .positive
    mov     byte [rdi], '-'
    inc     rdi
    neg     rax
    test    r8, r8
    jz      .positive
    dec     rax
    neg     r8
    add     r8, 1000000000
.positive:
    call    to_digits
    mov     byte [rdi], '.'
    lea     rsi, [rdi + 9]
    lea     rdx, [rdi + 10]
    push    rdx
    mov     rax, r8
    mov     ecx, 10
.fraction:
    xor     edx, edx
    div     rcx
    add     dl, '0'
    mov     [rsi], dl
    dec     rsi
    cmp     rsi, rdi
    ja      .fraction
    pop     rcx
    pop     rsi
    mov     rdx, time_mem
    sub     rcx, rdx
    call    ext_add
    clc
    ret

put_magic:
    mov     dword [header + H_MAGIC], 'usta'
    mov     dword [header + H_MAGIC + 4], 0x30300072 ;"r", 0, "00"
    ret

; ext_add: a record for the extended header, rsi = key, the value is the rcx
; bytes at rdx
ext_add:
    push    rbx
    push    r12
    push    r13
    mov     rbx, rsi
    mov     r12, rdx
    mov     r13, rcx
    mov     rdi, rsi
    call    deleted
    jc      .out
    mov     rsi, rbx
    call    length
    mov     rax, [ext_len]
    add     rax, rdx
    add     rax, r13
    cmp     rax, 2 * WALK_PATH_CAP + IN_CAP
    ja      .full
    lea     r8, [rdx + r13 + 3]         ;" ", "=" and a newline
    mov     ecx, 1                      ;the length counts its own digits
    mov     eax, 10
.digits:
    lea     r9, [r8 + rcx]
    cmp     r9, rax
    jb      .counted
    inc     ecx
    lea     rax, [rax + rax*4]
    add     rax, rax
    jmp     .digits
.counted:
    mov     r10, rdx
    mov     rax, r9
    mov     rdi, [ext_len]
    add     rdi, ext_mem
    add     [ext_len], r9
    call    to_digits
    mov     al, ' '
    stosb
    mov     rsi, rbx
    mov     rcx, r10
    rep     movsb
    mov     al, '='
    stosb
    mov     rsi, r12
    mov     rcx, r13
    rep     movsb
    mov     al, 10
    stosb
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret
.full:
    die     1, "the records of -o are too long"

; out_extended: the extended header, when there are records for it
out_extended:
    cmp     qword [ext_len], 0
    je      .out
    mov     rsi, header
    mov     rdi, saved_header
    mov     ecx, BLOCK
    rep     movsb
    call    clear_header
    call    header_name
    mov     al, [ext_type]
    mov     [header + H_TYPE], al
    mov     eax, 0o644
    mov     rdi, header + H_MODE
    mov     ecx, 7
    call    put_octal
    xor     eax, eax
    mov     rdi, header + H_UID
    mov     ecx, 7
    call    put_octal
    xor     eax, eax
    mov     rdi, header + H_GID
    mov     ecx, 7
    call    put_octal
    mov     rax, [ext_len]
    mov     rdi, header + H_SIZE
    mov     ecx, 11
    call    put_octal
    xor     eax, eax
    mov     rdi, header + H_MTIME
    mov     ecx, 11
    call    put_octal
    call    put_magic
    call    out_summed
    mov     rcx, [ext_len]              ;zeros up to the end of the block
    lea     rdi, [ext_mem + rcx]
    neg     rcx
    and     ecx, BLOCK - 1
    lea     rdx, [rcx + rdi]
    sub     rdx, ext_mem
    add     [written], rdx
    xor     eax, eax
    rep     stosb
    mov     rsi, ext_mem
    call    out_buf
    mov     rsi, saved_header
    mov     rdi, header
    mov     ecx, BLOCK
    rep     movsb
.out:
    ret

; out_summed: the header, with its checksum
out_summed:
    call    checksum
    mov     rdi, header + H_SUM
    mov     ecx, 6
    call    put_octal
    mov     word [header + H_SUM + 6], 0x2000 ;0, " "
    jmp     out_header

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
