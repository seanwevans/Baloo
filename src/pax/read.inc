; ---------------------------------------------------------------------------
; Reading
; ---------------------------------------------------------------------------
read_archive:
    mov     edi, META_CAP
    call    xalloc
    mov     [meta_mem], rax
    mov     eax, 201                    ;time, for lists
    xor     edi, edi
    syscall
    mov     [now], rax
.fresh:                                 ;forget the headers of the last member
    xor     eax, eax
    mov     [x_have], eax
    mov     [x_path], rax
    mov     [x_link], rax
    mov     [x_uname], rax
    mov     [x_gname], rax
    mov     [x_spname], rax
    mov     [x_mapped], rax
    mov     [sp_n], rax
    mov     [sp_left], rax
    mov     [link_body], al
    mov     [link_new], al
    mov     [meta_len], rax
    mov     rax, [in_total]
    mov     [header_at], rax
    cmp     byte [scanning], 0
    jne     .next
    mov     rdi, globals
    call    apply_records
    mov     rdi, global_o
    call    apply_records
.next:
    call    read_header
    jc      .end                        ;nothing at all is fine as well
    cmp     byte [kind], FORMAT_CPIO
    jae     .cpio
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
    mov     r12, rax
    mov     bl, [header + H_TYPE]
    cmp     bl, 'x'
    je      .extended
    cmp     bl, 'L'
    je      .longname
    cmp     bl, 'K'
    je      .longlink
    cmp     bl, 'g'
    je      .extended
    jmp     .member
.cpio:
    call    cpio_member
    jc      .end
.member:
    cmp     byte [scanning], 0
    jne     .scan
    mov     rdi, each_o
    call    apply_records
.scan:
    call    describe
    mov     rax, [m_stored]
    call    set_left
    cmp     byte [scanning], 0
    jne     .remember
    call    selected
    jc      .skip
    cmp     byte [link_new], 0          ;others may be links to this one
    je      .rename
    mov     rsi, [m_name]
    mov     rdx, [m_name + 8]
    call    keep_string
    push    rax
    call    find_link
    pop     rdi
    test    rax, rax
    jnz     .rename
    call    table_add
.rename:
    call    rename_member
    jc      .skip
    cmp     byte [opt_r], 0
    jne     .extract
    call    list_member
    jmp     .skip
.extract:
    call    extract
.skip:
    call    skip_data
    jmp     .fresh
.remember:                              ;when it was changed, for -a with -u
    cmp     byte [opt_u], 0
    je      .skip
    mov     edi, 16
    call    keep
    mov     rcx, [m_mtime]
    mov     [rax], rcx
    mov     rcx, [m_mtime + 8]
    test    dword [x_have], X_MTIME
    jnz     .exact_time
    mov     ecx, 999999999              ;it only has the second
.exact_time:
    mov     [rax + 8], rcx
    mov     rbx, rax
    mov     rsi, [m_name]
    mov     rdx, [m_name + 8]
    mov     al, 'U'
    call    find_name
    test    rax, rax
    jz      .new_time
    mov     [rax + N_VALUE], rbx
    jmp     .skip
.new_time:
    cmp     rdx, NAME_CAP
    ja      .skip
    mov     rdi, rbx
    call    table_add
    jmp     .skip
.end:
    cmp     byte [scanning], 0
    je      .all_read
    ret
.all_read:
    call    finish_queue
    mov     eax, SYS_LSEEK              ;let the writer of a pipe finish
    mov     rdi, [in_fd]
    xor     esi, esi
    mov     edx, 1
    syscall
    test    rax, rax
    jns     .drained
.drain:
    xor     eax, eax
    mov     rdi, [in_fd]
    mov     rsi, in_mem
    mov     edx, IN_CAP
    syscall
    cmp     rax, -EINTR
    je      .drain
    test    rax, rax
    jg      .drain
.drained:
    call    check_patterns
    cmp     qword [child], 0
    je      .done
.wait:
    mov     eax, SYS_WAIT4
    mov     rdi, [child]
    mov     rsi, wait_status
    xor     edx, edx
    xor     r10d, r10d
    syscall
    cmp     rax, -EINTR
    je      .wait
    cmp     dword [wait_status], 0
    je      .done
    mov     byte [status], 1
.done:
    movzx   edi, byte [status]
    jmp     finish_rdi
.bad:
    call    finish_queue
    die     1, "this is not an archive of tar or cpio, or it is damaged"
.short:
    call    finish_queue
    die     1, "the archive is incomplete"

; a header with the name of the next member: just that in GNU's format...
.longname:
    mov     rbp, x_path
    jmp     .long
.longlink:
    mov     rbp, x_link
.long:
    call    load
    mov     rsi, rax
    call    length
    mov     [rbp], rsi
    mov     [rbp + 8], rdx
    jmp     .next
; ...and in that of POSIX records "LENGTH KEY=VALUE" with a newline
.extended:
    mov     byte [link_body], 1
    mov     al, [header + H_TYPE]
    mov     [ext_type], al
    call    load
    mov     rbx, rax                    ;record
    lea     r12, [rax + r13]            ;end of all
.record:
    cmp     rbx, r12
    jae     .next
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
    cmp     rsi, rbp
    jae     .bad
    mov     byte [rbp - 1], 0
    push    rsi
    call    record
    pop     rsi
    cmp     byte [ext_type], 'g'
    jne     .recorded
    cmp     byte [scanning], 0
    jne     .recorded
    mov     rdx, rbp                    ;it is for all that follow as well
    sub     rdx, rsi
    dec     rdx
    call    keep_string
    push    rax
    mov     edi, L_SIZE
    push    rbx
    mov     rbx, globals
    call    add_node
    pop     rbx
    pop     qword [rax + L_TEXT]
    mov     rsi, [rax + L_TEXT]
    call    length
    mov     [rax + L_LEN], rdx
.recorded:
    mov     rbx, rbp
    jmp     .record

; apply_records: those of the list rdi, as if they were in front of a member
apply_records:
    push    rbx
    push    rbp
    mov     rbx, [rdi]
.next:
    test    rbx, rbx
    jz      .out
    mov     rsi, [rbx + L_TEXT]
    mov     rbp, [rbx + L_LEN]
    lea     rbp, [rsi + rbp + 1]
    call    record
    mov     rbx, [rbx + L_NEXT]
    jmp     .next
.out:
    pop     rbp
    pop     rbx
    ret

; sp_add: one more number, rax, for the map of a sparse file
sp_add:
    mov     rcx, [sp_n]
    cmp     rcx, [sp_cap]
    jb      .store
    push    rax
    lea     rdi, [rcx*2 + 1024]
    cmp     rdi, 1 << 26                ;no file has that many parts
    ja      read_archive.bad
    mov     [sp_cap], rdi
    shl     rdi, 3
    call    xalloc
    mov     rdi, rax
    mov     rsi, [sp_vals]
    mov     rcx, [sp_n]
    mov     [sp_vals], rax
    rep     movsq
    pop     rax
    mov     rcx, [sp_n]
.store:
    test    rax, rax
    js      read_archive.bad
    mov     rdi, [sp_vals]
    mov     [rdi + rcx*8], rax
    inc     qword [sp_n]
    ret

; record: rsi = "KEY=VALUE", which ends at rbp - 1
record:
    cmp     qword [deletes], 0
    je      .wanted
    push    rsi
    mov     rdi, key_mem                ;is it to be ignored?
    mov     ecx, NAME_CAP
.key_byte:
    lodsb
    cmp     al, '='
    je      .has_key
    test    al, al
    jz      .has_key
    stosb
    dec     ecx
    jnz     .key_byte
.has_key:
    mov     byte [rdi], 0
    mov     rdi, key_mem
    call    deleted
    pop     rsi
    jnc     .wanted
    ret
.wanted:
    mov     rdi, k_path
    mov     rax, x_path
    call    .key
    je      .string
    mov     rdi, k_link
    mov     rax, x_link
    call    .key
    je      .string
    mov     ecx, X_SIZE
    mov     rdi, k_size
    mov     rax, x_size
    call    .key
    je      .number
    mov     ecx, X_UID
    mov     rdi, k_uid
    mov     rax, x_uid
    call    .key
    je      .number
    mov     ecx, X_GID
    mov     rdi, k_gid
    mov     rax, x_gid
    call    .key
    je      .number
    mov     ecx, X_MTIME
    mov     rdi, k_mtime
    mov     rax, x_mtime
    call    .key
    je      .time
    mov     ecx, X_ATIME
    mov     rdi, k_atime
    mov     rax, x_atime
    call    .key
    je      .time
    mov     rdi, k_uname
    mov     rax, x_uname
    call    .key
    je      .string
    mov     rdi, k_gname
    mov     rax, x_gname
    call    .key
    je      .string
    mov     rdi, k_sp_name
    mov     rax, x_spname
    call    .key
    je      .string
    mov     ecx, X_SPARSE
    mov     rax, x_real
    mov     rdi, k_sp_size
    call    .key
    je      .number
    mov     rdi, k_sp_real
    call    .key
    je      .number
    mov     rax, x_mapped
    mov     rdi, k_sp_major
    call    .key
    je      .number
    mov     rdi, k_sp_offset
    call    .key
    je      .region
    mov     rdi, k_sp_bytes
    call    .key
    je      .region
    mov     rdi, k_sp_map
    call    .key
    je      .region
.out:
    ret
.region:                                ;one number, or more with commas
    or      dword [x_have], X_SPARSE
.region_number:
    xor     eax, eax
    cmp     byte [rdx], 0
    je      .out
.region_digit:
    movzx   ecx, byte [rdx]
    inc     rdx
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .region_end
    imul    rax, rax, 10
    jo      read_archive.bad
    add     rax, rcx
    jo      read_archive.bad
    jmp     .region_digit
.region_end:
    push    rcx
    push    rdx
    call    sp_add
    pop     rdx
    pop     rcx
    cmp     ecx, ',' - '0'
    je      .region_number
    ret
.key:                                   ;ZF set and rdx = value if it is rdi
    xor     edx, edx
.char:
    mov     r8b, [rdi + rdx]
    test    r8b, r8b
    jz      .equal
    cmp     r8b, [rsi + rdx]
    jne     .no
    inc     edx
    jmp     .char
.equal:
    cmp     byte [rsi + rdx], '='
    lea     rdx, [rsi + rdx + 1]
.no:
    ret
.string:
    mov     [rax], rdx
    mov     rcx, rbp
    sub     rcx, rdx
    dec     rcx
    mov     [rax + 8], rcx
    cmp     rcx, 0                      ;an empty one is as if it were not there
    jne     .out
    mov     qword [rax], 0
    ret
.number:
    or      [x_have], ecx
    xor     r8d, r8d
.digit:
    movzx   ecx, byte [rdx]
    inc     rdx
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .numbered
    imul    r8, r8, 10
    jo      read_archive.bad
    add     r8, rcx
    jo      read_archive.bad
    jmp     .digit
.numbered:
    mov     [rax], r8
    ret
.time:
    or      [x_have], ecx
    xor     r8d, r8d                    ;seconds
    xor     r9d, r9d                    ;1 when it is negative
    cmp     byte [rdx], '-'
    jne     .second
    inc     r9d
    inc     rdx
.second:
    movzx   ecx, byte [rdx]
    inc     rdx
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .point
    lea     r8, [r8 + r8*4]
    lea     r8, [rcx + r8*2]
    jmp     .second
.point:
    xor     r10d, r10d                  ;nanoseconds
    mov     r11d, 100000000             ;what the next digit is worth
    cmp     ecx, '.' - '0'
    jne     .sign
.fraction:
    movzx   ecx, byte [rdx]
    inc     rdx
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .sign
    imul    ecx, r11d
    add     r10d, ecx
    push    rax
    push    rdx
    mov     eax, r11d
    xor     edx, edx
    mov     ecx, 10
    div     ecx
    mov     r11d, eax
    pop     rdx
    pop     rax
    jmp     .fraction
.sign:
    test    r9d, r9d
    jz      .timed
    neg     r8
    test    r10d, r10d
    jz      .timed
    dec     r8
    neg     r10d
    add     r10d, 1000000000
.timed:
    mov     [rax], r8
    mov     [rax + 8], r10
    ret

; load: the r12 bytes of a member -> rax, r13 = their number, and a 0 after them
load:
    mov     r13, r12
    cmp     r12, 1 << 24                ;no name is that long
    ja      read_archive.bad
    call    in_mask
    mov     rcx, r12
    neg     rcx
    and     rcx, rax
    add     r12, rcx
.padded:                                ;r13 bytes, r12 with what fills them up
    mov     rax, [meta_len]
    lea     rcx, [rax + r12 + 1]
    cmp     rcx, META_CAP
    ja      read_archive.bad
    mov     [meta_len], rcx
    add     rax, [meta_mem]
    push    rax
    mov     rsi, rax
    mov     rdx, r12
    call    read_full
    pop     rax
    jc      read_archive.short
    mov     byte [rax + r13], 0
    ret

; set_left: rax bytes and what fills their last block are to be read
set_left:
    test    rax, rax
    js      read_archive.bad
    mov     rdx, rax
    call    in_mask
    add     rdx, rax
    js      read_archive.bad
    not     rax
    and     rdx, rax
    mov     [data_left], rdx
    ret

; in_mask: rax = 1 less than what the size of data is a multiple of
in_mask:
    movzx   ecx, byte [kind]
    mov     eax, BLOCK - 1
    cmp     ecx, FORMAT_CPIO
    jb      .out
    mov     eax, 0
    je      .out
    mov     eax, 3
    cmp     ecx, FORMAT_NEW
    je      .out
    mov     eax, 1
.out:
    ret

; read_data: up to IN_CAP of that to in_mem, rax = their number
read_data:
    mov     edx, IN_CAP
    cmp     rdx, [data_left]
    jbe     .read
    mov     rdx, [data_left]
.read:
    mov     rsi, in_mem
    call    read_full
    jc      read_archive.short
    sub     [data_left], rax
    ret

skip_data:
    cmp     qword [data_left], 0
    je      .out
    call    read_data
    jmp     skip_data
.out:
    ret

; read_header: the next one, or of cpio the first 6 bytes; CF set at the end
read_header:
    mov     rsi, header
    mov     edx, 6
    call    read_full
    jnc     .kind
    test    rax, rax
    jnz     read_archive.short
    stc
    ret
.kind:
    cmp     byte [kind], FORMAT_ANY
    jne     .known
    mov     al, FORMAT_BINARY
    cmp     word [header], 0o070707
    je      .set
    mov     al, FORMAT_USTAR
    cmp     dword [header], '0707'
    jne     .set
    mov     al, FORMAT_CPIO
    cmp     word [header + 4], '07'
    je      .set
    mov     al, FORMAT_NEW
    cmp     word [header + 4], '01'
    je      .set
    cmp     word [header + 4], '02'     ;with a checksum, that is not checked
    je      .set
    mov     al, FORMAT_USTAR
.set:
    mov     [kind], al
.known:
    cmp     byte [kind], FORMAT_CPIO
    jae     .out
    mov     rsi, header + 6
    mov     edx, BLOCK - 6
    call    read_full
    jc      read_archive.short
.out:
    clc
    ret

; cpio_member: read the rest of a cpio header and the name, and put it in the header
; for describe; CF set when it is the end. r12 = size of the data
cpio_member:
    cmp     byte [kind], FORMAT_NEW
    je      .new
    ja      .binary
    cmp     dword [header], '0707'
    jne     read_archive.bad
    cmp     word [header + 4], '07'
    jne     read_archive.bad
    mov     edx, 70
    call    .raw
    mov     r13, cf_raw
    xor     ebx, ebx
.old:
    movzx   ecx, byte [f_old + rbx]
    test    ecx, ecx
    jz      .old_done
    mov     rsi, r13
    add     r13, rcx
    call    get_octal
    mov     [cf + rbx*8], rax
    inc     ebx
    jmp     .old
.old_done:
    mov     rax, [cf]
    shl     rax, 18
    or      rax, [cf + 8]
    call    .number
    mov     rdi, [cf + 6 * 8]
    jmp     .small_device
.binary:
    cmp     word [header], 0o070707
    jne     read_archive.bad
    mov     edx, 20
    call    .raw
    movzx   eax, word [header + 2]
    mov     [cf], rax
    movzx   eax, word [header + 4]
    mov     [cf + 8], rax
    xor     ebx, ebx
.short:
    movzx   eax, word [cf_raw + rbx*2]  ;mode, uid, gid, links, device
    mov     [cf + rbx*8 + 16], rax
    inc     ebx
    cmp     ebx, 5
    jb      .short
    mov     eax, [cf_raw + 10]
    rol     eax, 16
    mov     [cf + 7 * 8], rax
    movzx   eax, word [cf_raw + 14]
    mov     [cf + 8 * 8], rax
    mov     eax, [cf_raw + 16]
    rol     eax, 16
    mov     [cf + 9 * 8], rax
    mov     rdi, [cf + 6 * 8]
.small_device:
    mov     rax, rdi
    shr     rax, 8
    mov     [cf + 10 * 8], rax
    movzx   eax, dil
    mov     [cf + 11 * 8], rax
    mov     r12, [cf + 8 * 8]           ;the length of the name
    mov     r13, r12
    call    in_mask
    and     rax, r12                    ;to an even number, or not at all
    add     r12, rax
    jmp     .name
.new:
    cmp     dword [header], '0707'
    jne     read_archive.bad
    cmp     byte [header + 4], '0'
    jne     read_archive.bad
    mov     edx, 104
    call    .raw
    mov     rsi, cf_raw
    xor     ebx, ebx
.each:
    xor     eax, eax
    mov     ecx, 8
.hex:
    movzx   edx, byte [rsi]
    inc     rsi
    sub     edx, '0'
    cmp     edx, 9
    jbe     .hexed
    or      edx, 32
    sub     edx, 'a' - '0'
    cmp     edx, 5
    ja      read_archive.bad
    add     edx, 10
.hexed:
    shl     eax, 4
    or      eax, edx
    dec     ecx
    jnz     .hex
    movzx   edx, byte [.order + rbx]
    mov     [cf + rdx*8], rax
    inc     ebx
    cmp     ebx, 13
    jb      .each
    mov     rax, [cf + 8]
    call    .number
    mov     rax, [cf + 12 * 8]          ;the device it was on
    shl     rax, 32
    or      rax, [cf + 13 * 8]
    mov     [cf], rax
    mov     r13, [cf + 8 * 8]
    lea     rcx, [r13 + 110]
    neg     rcx
    and     ecx, 3
    lea     r12, [r13 + rcx]

.name:
    test    r13, r13
    jz      read_archive.bad
    cmp     r13, 1 << 24
    ja      read_archive.bad
    call    load.padded
    mov     rsi, rax
    call    length
    mov     [x_path], rsi
    mov     [x_path + 8], rdx
    mov     rdi, rsi
    mov     rsi, s_trailer
    call    streq
    je      .end
    call    clear_header
    mov     eax, [cf + 2 * 8]
    and     eax, 0o7777
    mov     rdi, header + H_MODE
    mov     ecx, 7
    call    put_octal
    mov     rax, [cf + 10 * 8]
    mov     rdi, header + H_MAJOR
    mov     ecx, 7
    call    put_octal
    mov     rax, [cf + 11 * 8]
    mov     rdi, header + H_MINOR
    mov     ecx, 7
    call    put_octal
    mov     rax, [cf + 3 * 8]
    mov     [x_uid], rax
    mov     rax, [cf + 4 * 8]
    mov     [x_gid], rax
    mov     rax, [cf + 7 * 8]
    mov     [x_mtime], rax
    mov     qword [x_mtime + 8], 0
    mov     rax, [cf + 9 * 8]
    mov     [x_size], rax
    or      dword [x_have], X_SIZE | X_UID | X_GID | X_MTIME
    mov     eax, [cf + 2 * 8]
    shr     eax, 12
    and     eax, 15
    mov     al, [.types + rax]
    mov     [header + H_TYPE], al
    cmp     al, '2'
    je      .symlink
    cmp     al, '0'
    jne     .out
    cmp     qword [cf + 5 * 8], 1
    jbe     .out
    mov     rax, [cf]                   ;is it a link to one that was here?
    mov     [link_key], rax
    mov     rax, [cf + 8]
    mov     [link_key + 8], rax
    call    find_link
    test    rax, rax
    jz      .first
    mov     byte [header + H_TYPE], '1'
    mov     byte [link_body], 1
    mov     rsi, [rax + N_VALUE]
    call    length
    mov     [x_link], rsi
    mov     [x_link + 8], rdx
    jmp     .out
.first:
    mov     byte [link_new], 1
    jmp     .out
.symlink:
    mov     r12, [x_size]
    mov     qword [x_size], 0
    call    load
    mov     rsi, rax
    call    length
    mov     [x_link], rsi
    mov     [x_link + 8], rdx
.out:
    mov     r12, [x_size]
    clc
    ret
.end:
    stc
    ret
.raw:
    mov     rsi, cf_raw
    call    read_full
    jc      read_archive.short
    ret
.number:                                ;new files get higher ones
    cmp     rax, [id_next]
    jb      .lower
    inc     rax
    mov     [id_next], rax
.lower:
    ret
section .rodata
.order:                                 ;where the numbers go in [cf]
    db      1, 2, 3, 4, 5, 7, 9, 12, 13, 10, 11, 8, 14
.types:
    db      "0630504000200000"
section .text

; describe: fill in the member from its header, whose size is r12, and those
; that were in front of it
describe:
    mov     al, [header + H_TYPE]
    test    al, al
    jz      .file
    cmp     al, 'S'
    jne     .not_sparse
    call    old_sparse
    jmp     .file
.not_sparse:
    cmp     al, '7'
    jne     .typed
.file:
    mov     al, '0'
.typed:
    mov     [m_type], al
    mov     rsi, [x_spname]
    mov     rdx, [x_spname + 8]
    test    rsi, rsi
    jnz     .named
    mov     rsi, [x_path]
    mov     rdx, [x_path + 8]
    test    rsi, rsi
    jnz     .named
    mov     rdi, own_name
    cmp     dword [header + H_MAGIC], 'usta'
    jne     .name
    cmp     word [header + H_MAGIC + 4], 'r' ;GNU's own has other things there
    jne     .name
    cmp     byte [header + H_PREFIX], 0
    je      .name
    mov     rsi, header + H_PREFIX
    mov     ecx, 155
    call    .field
    mov     byte [rdi], '/'
    inc     rdi
.name:
    mov     rsi, header + H_NAME
    mov     ecx, 100
    call    .field
    mov     rsi, own_name
    mov     rdx, rdi
    sub     rdx, rsi
.named:
    mov     [m_name], rsi
    mov     [m_name + 8], rdx
    cmp     byte [m_type], '0'          ;old archives have directories like this
    jne     .link
    cmp     byte [rsi + rdx - 1], '/'
    jne     .link
    mov     byte [m_type], '5'
.link:
    mov     rsi, [x_link]
    mov     rdx, [x_link + 8]
    test    rsi, rsi
    jnz     .linked
    mov     rdi, own_link
    mov     rsi, header + H_LINK
    mov     ecx, 100
    call    .field
    mov     rsi, own_link
    mov     rdx, rdi
    sub     rdx, rsi
.linked:
    mov     [m_link], rsi
    mov     [m_link + 8], rdx
    mov     rax, r12
    test    dword [x_have], X_SIZE
    jz      .size
    mov     rax, [x_size]
.size:
    movzx   ecx, byte [m_type]          ;links, directories and so on have no
    sub     ecx, '1'                    ;data, whatever the size is
    cmp     ecx, 5
    ja      .sized
    test    ecx, ecx
    jnz     .no_data
    cmp     byte [link_body], 0
    jne     .sized
.no_data:
    xor     eax, eax
.sized:
    mov     [m_size], rax
    mov     [m_stored], rax
    test    dword [x_have], X_SPARSE
    jz      .whole
    mov     rax, [x_real]
    test    rax, rax
    js      read_archive.bad
    mov     [m_size], rax
.whole:
    mov     rsi, header + H_MODE
    mov     ecx, 8
    call    get_octal
    and     eax, 0o7777
    mov     [meta + M_MODE], eax
    mov     dword [meta + M_FLAGS], 0
    mov     rsi, header + H_UID
    mov     ecx, 8
    call    get_octal
    test    dword [x_have], X_UID
    cmovnz  rax, [x_uid]
    mov     [meta + M_UID], eax
    mov     rsi, header + H_GID
    mov     ecx, 8
    call    get_octal
    test    dword [x_have], X_GID
    cmovnz  rax, [x_gid]
    mov     [meta + M_GID], eax
    mov     rsi, header + H_MTIME
    mov     ecx, 12
    call    get_octal
    xor     edx, edx
    test    dword [x_have], X_MTIME
    cmovnz  rax, [x_mtime]
    cmovnz  rdx, [x_mtime + 8]
    mov     [m_mtime], rax
    mov     [m_mtime + 8], rdx
    mov     ecx, TIME_OMIT
    cmp     byte [keep_mtime], 0
    cmove   rdx, rcx
    mov     [meta + M_TIMES + 16], rax
    mov     [meta + M_TIMES + 24], rdx
    mov     qword [meta + M_TIMES + 8], TIME_OMIT
    test    dword [x_have], X_ATIME
    jz      .owner
    cmp     byte [keep_atime], 0
    je      .owner
    mov     rax, [x_atime]
    mov     rdx, [x_atime + 8]
    mov     [meta + M_TIMES], rax
    mov     [meta + M_TIMES + 8], rdx
.owner:
    cmp     byte [opt_r], 0             ;names mean more than numbers, unless
    je      .out                        ;this is the same system
    cmp     byte [keep_owner], 0
    je      .out
    cmp     qword [child], 0
    jne     .out
    call    user_field
    jz      .group
    mov     rdi, account_mem
    call    name_uid
    jc      .group
    mov     [meta + M_UID], eax
.group:
    call    group_field
    jz      .out
    mov     rdi, account_mem
    call    name_gid
    jc      .out
    mov     [meta + M_GID], eax
.out:
    ret
.field:                                 ;up to ecx bytes of a string to rdi
    mov     al, [rsi]
    test    al, al
    jz      .ended
    mov     [rdi], al
    inc     rsi
    inc     rdi
    dec     ecx
    jnz     .field
.ended:
    mov     byte [rdi], 0
    ret

; user_field, group_field: account_mem = the name of the owner or the group, up to
; rdi; ZF set when there is none
user_field:
    mov     rsi, [x_uname]
    mov     rdx, header + H_UNAME
    jmp     account_field
group_field:
    mov     rsi, [x_gname]
    mov     rdx, header + H_GNAME
account_field:
    mov     ecx, 255
    test    rsi, rsi
    jnz     .copy
    mov     rsi, rdx
    mov     ecx, 32
.copy:
    mov     rdi, account_mem
    call    describe.field
    cmp     byte [account_mem], 0
    ret

; old_sparse: the map in the header of a sparse file, and in the blocks after it
old_sparse:
    push    rbx
    push    r13
    or      dword [x_have], X_SPARSE
    mov     rsi, header + 483
    mov     ecx, 12
    call    get_octal
    mov     [x_real], rax
    mov     rbx, header + 386
    mov     r13d, 4
    call    .entries
    cmp     byte [header + 482], 0
    je      .out
.block:
    mov     rsi, sp_block
    mov     edx, BLOCK
    call    read_full
    jc      read_archive.short
    mov     rbx, sp_block
    mov     r13d, 21
    call    .entries
    cmp     byte [sp_block + 504], 0
    jne     .block
.out:
    pop     r13
    pop     rbx
    ret
.entries:
    cmp     byte [rbx + 12], 0
    je      .ended
    mov     rsi, rbx
    mov     ecx, 12
    call    get_octal
    call    sp_add
    lea     rsi, [rbx + 12]
    mov     ecx, 12
    call    get_octal
    call    sp_add
    add     rbx, 24
    dec     r13d
    jnz     .entries
.ended:
    ret

; rename_member: do -s and -i to the member, and use the new name of the file that a
; link is to; CF set when it is to be left out
rename_member:
    push    rbx
    mov     rsi, [m_name]
    mov     [m_source], rsi
    mov     rax, [subs]
    or      al, [opt_i]
    test    rax, rax
    jz      .yes
    mov     rdx, [m_name + 8]
    call    rename
    test    rdx, rdx
    jz      .no
    cmp     rsi, [m_name]
    je      .link
    push    qword [m_name + 8]
    mov     [m_name], rsi
    mov     [m_name + 8], rdx
    call    keep_string
    mov     rbx, rax
    mov     rsi, [m_source]             ;for links to this one
    pop     rdx
    mov     al, 'R'
    call    find_name
    test    rax, rax
    jz      .new
    mov     [rax + N_VALUE], rbx
    jmp     .link
.new:
    cmp     rdx, NAME_CAP
    ja      .link
    mov     rdi, rbx
    call    table_add
.link:
    cmp     byte [m_type], '1'
    jne     .yes
    mov     rsi, [m_link]
    mov     rdx, [m_link + 8]
    mov     al, 'R'
    call    find_name
    test    rax, rax
    jz      .yes
    mov     rsi, [rax + N_VALUE]
    call    length
    mov     [m_link], rsi
    mov     [m_link + 8], rdx
.yes:
    pop     rbx
    clc
    ret
.no:
    pop     rbx
    stc
    ret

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
    cmp     ecx, 8
    jne     .out
    btr     rax, 63                     ;the mark is in there
    ret
