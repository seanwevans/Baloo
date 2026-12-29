; ---------------------------------------------------------------------------
; Extracting
; ---------------------------------------------------------------------------

; complain_of: "pax: rdi" and then rsi
complain_of:
    push    rsi
    push    rdi
    mov     rsi, s_prog
    call    err_str
    pop     rsi
    call    err_str
    pop     rsi
    call    err_str
    mov     byte [status], 1
    ret

; clean_name: the name rsi to rdi without "//", "." and slashes at the ends;
; rdx = its length. CF set after a message when it has "..", or is too long.
clean_name:
    push    rbx
    push    r12
    mov     rbx, rsi
    mov     r12, rdi
    mov     r8, rdi
    lea     r9, [rdi + WALK_PATH_CAP - 1]
.component:
    cmp     byte [rsi], '/'
    jne     .start
    inc     rsi
    jmp     .component
.start:
    mov     al, [rsi]
    test    al, al
    jz      .end
    cmp     al, '.'
    jne     .slash
    mov     al, [rsi + 1]
    test    al, al
    jz      .end
    cmp     al, '/'
    je      .dot
    cmp     al, '.'
    jne     .slash
    mov     al, [rsi + 2]
    test    al, al
    jz      .dots
    cmp     al, '/'
    je      .dots
.slash:
    cmp     r8, r12
    je      .copy
    mov     byte [r8], '/'
    inc     r8
.copy:
    mov     al, [rsi]
    test    al, al
    jz      .end
    cmp     al, '/'
    je      .component
    cmp     r8, r9
    jae     .long
    mov     [r8], al
    inc     r8
    inc     rsi
    jmp     .copy
.dot:
    inc     rsi
    jmp     .component
.end:
    mov     byte [r8], 0
    mov     rdx, r8
    sub     rdx, r12
    clc
.out:
    pop     r12
    pop     rbx
    ret
.dots:
    mov     rdi, rbx
    mov     rsi, r_dots
    call    complain_of
    stc
    jmp     .out
.long:
    mov     rdi, rbx
    mov     rax, -ENAMETOOLONG
    call    warn_errno
    mov     byte [status], 1
    stc
    jmp     .out

; extract: make the file that the member describes
extract:
    push    rbx
    push    r12
    push    r13
    mov     rsi, [m_name]
    mov     rdi, dest
    call    clean_name
    jc      .out
    mov     r12, rdx                    ;length of the name
    test    rdx, rdx
    jnz     .named
    cmp     byte [m_type], '5'          ;"./" is the current directory
    jne     .out
    mov     word [dest], '.'
    inc     r12
.named:
    movzx   eax, byte [m_type]          ;a volume, or for an older GNU tar
    cmp     al, 'V'
    je      .out
    cmp     al, 'M'
    je      .out
    cmp     al, 'D'
    je      .out

    xor     r13d, r13d                  ;type of the file that is there
    mov     eax, SYS_LSTAT
    mov     rdi, dest
    mov     rsi, st_old
    syscall
    test    rax, rax
    js      .examined
    mov     r13d, [st_old + ST_MODE]
    and     r13d, S_IFMT
    cmp     byte [opt_k], 0
    jne     .out
    cmp     byte [m_type], '5'
    je      .examined
    cmp     byte [opt_u], 0
    je      .same
    mov     rax, [st_old + ST_MTIME]
    cmp     rax, [m_mtime]
    jg      .out
    jl      .same
    mov     rax, [st_old + ST_MTIME + 8]
    cmp     rax, [m_mtime + 8]
    jge     .out
.same:
    cmp     qword [child], 0
    je      .examined
    mov     eax, SYS_NEWFSTATAT
    mov     rdi, [source_dir]
    mov     rsi, [m_source]
    mov     rdx, st_other
    mov     r10d, AT_NOFOLLOW
    syscall
    test    rax, rax
    js      .examined
    call    same_file
    mov     rdi, dest
    mov     rsi, r_same
    jne     .examined
    cmp     byte [opt_l], 0             ;then it is a link already
    jne     .out
    jmp     .refuse
.examined:
    cmp     byte [opt_v], 0
    je      .quiet
    mov     rsi, [m_name]
    call    err_str
    mov     rsi, util_nl
    call    err_str
.quiet:
    mov     rsi, dest                   ;a link that waits is not wanted now
    mov     rdx, r12
    call    table_find
    test    rax, rax
    jz      .kind
    mov     rcx, [rax + N_VALUE]
    or      dword [rcx + M_FLAGS], MF_CANCELLED
.kind:
    movzx   eax, byte [m_type]
    cmp     al, '5'
    je      .directory
    cmp     al, '2'
    je      .symlink
    cmp     al, '1'
    je      .hardlink
    cmp     al, '3'
    je      .device
    cmp     al, '4'
    je      .device
    cmp     al, '6'
    je      .device

    call    .make_link
    jc      .out
.plain:
    call    .remove
    jc      .fail
    mov     rdi, .open_file
    call    create
    js      .fail
    mov     rbx, rax
.fill:
    call    store_data
    jnc     .written
    push    rax
    mov     eax, SYS_CLOSE
    mov     rdi, rbx
    syscall
    pop     rax
    jmp     .fail
.written:
    mov     eax, SYS_CLOSE
    mov     rdi, rbx
    syscall
    test    rax, rax
    js      .fail
    jmp     .finish

.open_file:
    mov     eax, SYS_OPEN
    mov     rdi, dest
    mov     esi, O_WRONLY | O_CREAT | O_EXCL | OPEN_NOFOLLOW
    mov     edx, 0o600
    syscall
    ret

.device:
    call    .remove
    jc      .fail
    mov     rsi, header + H_MAJOR
    mov     ecx, 8
    call    get_octal
    mov     ebx, eax
    mov     rsi, header + H_MINOR
    mov     ecx, 8
    call    get_octal
    mov     ecx, ebx                    ;put them together as the kernel does
    and     ecx, 0xFFF
    shl     ecx, 8
    movzx   edx, al
    or      ecx, edx
    and     eax, 0xFFFFFF00
    shl     rax, 12
    or      rcx, rax
    and     ebx, 0xFFFFF000
    shl     rbx, 32
    or      rbx, rcx
    mov     rdi, .make_node
    call    create
    js      .fail
.finish:
    mov     rdi, dest
    mov     rsi, meta
    call    set_meta
    jmp     .out
.make_node:
    mov     eax, SYS_MKNOD
    mov     rdi, dest
    movzx   ecx, byte [m_type]
    mov     esi, 0x2000 | 0o600
    cmp     cl, '3'
    je      .node
    mov     esi, 0x6000 | 0o600
    cmp     cl, '4'
    je      .node
    mov     esi, 0x1000 | 0o600
.node:
    mov     rdx, rbx
    syscall
    ret

.directory:
    test    r13d, r13d
    jz      .new
    mov     eax, SYS_STAT               ;a link to one is as good
    mov     rdi, dest
    mov     rsi, st_other
    syscall
    test    rax, rax
    js      .replace
    mov     eax, [st_other + ST_MODE]
    and     eax, S_IFMT
    cmp     eax, S_IFDIR
    jne     .replace
    or      dword [meta + M_FLAGS], MF_OLD
    jmp     .queued
.replace:
    call    .remove
    jc      .fail
.new:
    mov     rdi, .make_dir
    call    create
    js      .fail
.queued:
    xor     edi, edi
    call    enqueue
    jmp     .out
.make_dir:
    mov     eax, SYS_MKDIR
    mov     rdi, dest
    mov     esi, 0o700
    syscall
    ret

.symlink:
    mov     rsi, [m_link]
    mov     rdx, [m_link + 8]
    call    keep_string
    mov     rdi, rax
.later:
    or      dword [meta + M_FLAGS], MF_LINK
    call    enqueue
    jmp     .out

.hardlink:
    call    .make_link
    jc      .out
    mov     rsi, [m_link]
    mov     rdi, dest_link
    call    clean_name
    jc      .out
    mov     rsi, dest_link              ;to a symbolic link: make another one
    call    table_find
    test    rax, rax
    jz      .real
    mov     rax, [rax + N_VALUE]
    mov     rdi, [rax + Q_TARGET]
    test    rdi, rdi
    jz      .real
    test    dword [rax + M_FLAGS], MF_CANCELLED
    jz      .later
.real:
    test    r13d, r13d
    jz      .link
    mov     eax, SYS_LSTAT
    mov     rdi, dest_link
    mov     rsi, st_other
    syscall
    test    rax, rax
    js      .fail_link                  ;before anything is removed
    call    same_file
    je      .out
    call    .remove
    jc      .fail
.link:
    mov     rdi, .link_file
    call    create
    js      .fail_link
    cmp     qword [m_stored], 0         ;the data can come with any of the links
    je      .out
    mov     eax, SYS_OPEN
    mov     rdi, dest
    mov     esi, O_WRONLY | O_TRUNC | OPEN_NOFOLLOW
    syscall
    test    rax, rax
    js      .fail
    mov     rbx, rax
    jmp     .fill
.fail_link:
    mov     rdi, dest_link
    cmp     rax, -ENOENT
    jne     .fail
    cmp     qword [m_stored], 0         ;then this is the first of them
    jne     .plain
    jmp     .report
.fail:
    mov     rdi, dest
.report:
    call    warn_errno
    mov     byte [status], 1
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret
.refuse:
    call    complain_of
    jmp     .out
.link_file:
    mov     eax, SYS_LINK
    mov     rdi, dest_link
    mov     rsi, dest
    syscall
    ret

; .make_link: -l; CF set when there is a link to the source now
.make_link:
    cmp     byte [opt_l], 0
    je      .none
    cmp     qword [child], 0
    je      .none
    call    .remove
    jc      .none
    mov     rdi, .link_source
    call    create
    js      .gone
    stc
    ret
.gone:
    xor     r13d, r13d
.none:
    clc
    ret
.link_source:
    mov     eax, SYS_LINKAT
    mov     rdi, [source_dir]
    mov     rsi, [m_source]
    mov     edx, AT_CWD
    mov     r10, dest
    xor     r8d, r8d
    test    dword [walk_how], WALK_ALL
    jz      .linkat
    mov     r8d, AT_FOLLOW
.linkat:
    movsxd  rdx, edx
    syscall
    ret

; .remove: what is there now, if r13d says there is; CF set and rax on failure
.remove:
    test    r13d, r13d
    jz      .none
    mov     rax, -EISDIR
    cmp     r13d, S_IFDIR
    je      .failed
    mov     eax, SYS_UNLINK
    mov     rdi, dest
    syscall
    xor     r13d, r13d
    test    rax, rax
    jns     .none
.failed:
    stc
    ret

; store_data: the data of the member to the descriptor rbx; CF set and rax = -errno
; when that fails. r13 = what is left of a part
store_data:
    push    r12
    push    r13
    push    r14
    push    r15
    test    dword [x_have], X_SPARSE
    jnz     .sparse
    mov     r13, [m_size]
.data:
    test    r13, r13
    jz      .good
    call    read_data
    mov     rdx, rax
    cmp     rdx, r13
    jbe     .write
    mov     rdx, r13                    ;the rest fills the block
.write:
    sub     r13, rdx
    mov     rdi, rbx
    mov     rsi, in_mem
    call    write_all
    jnc     .data
    jmp     .out

.sparse:
    cmp     qword [x_mapped], 1
    jne     .mapped
    call    read_map
.mapped:
    xor     r12d, r12d                  ;index of the part
    xor     r15d, r15d                  ;bytes left of what was read, from r14 on
.part:
    lea     rax, [r12 + 1]
    cmp     rax, [sp_n]
    jae     .end
    mov     rcx, [sp_vals]
    mov     rsi, [rcx + r12*8]
    mov     r13, [rcx + r12*8 + 8]
    add     r12, 2
    mov     rax, rsi                    ;all of it is inside of the file
    add     rax, r13
    jo      read_archive.bad
    cmp     rax, [m_size]
    ja      read_archive.bad
    mov     eax, SYS_LSEEK
    mov     rdi, rbx
    xor     edx, edx
    syscall
    test    rax, rax
    js      .fail
.bytes:
    test    r13, r13
    jz      .part
    test    r15, r15
    jnz     .some
    cmp     qword [data_left], 0
    je      read_archive.bad
    call    read_data
    mov     r14, in_mem
    mov     r15, rax
.some:
    mov     rdx, r15
    cmp     rdx, r13
    cmova   rdx, r13
    sub     r13, rdx
    sub     r15, rdx
    mov     rsi, r14
    add     r14, rdx
    mov     rdi, rbx
    call    write_all
    jnc     .bytes
    jmp     .out
.end:
    mov     eax, SYS_FTRUNCATE
    mov     rdi, rbx
    mov     rsi, [m_size]
    syscall
    test    rax, rax
    js      .fail
.good:
    clc
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    ret
.fail:
    stc
    jmp     .out

; read_map: the map at the start of the data, decimal numbers in lines: how many
; parts there are, and then offset and length of each
read_map:
    push    r12
    mov     qword [sp_n], 0
    call    .number
    mov     r12, rax
    shr     rax, 26
    jnz     read_archive.bad
    add     r12, r12
.next:
    test    r12, r12
    jz      .out
    call    .number
    call    sp_add
    dec     r12
    jmp     .next
.out:
    pop     r12
    ret
.number:
    push    rbx
    xor     ebx, ebx
.digit:
    cmp     qword [sp_left], 0
    jne     .byte
    cmp     qword [data_left], BLOCK
    jb      read_archive.bad
    mov     rsi, sp_block
    mov     edx, BLOCK
    call    read_full
    jc      read_archive.short
    sub     qword [data_left], BLOCK
    mov     qword [sp_left], BLOCK
.byte:
    mov     rcx, sp_block + BLOCK
    sub     rcx, [sp_left]
    movzx   eax, byte [rcx]
    dec     qword [sp_left]
    cmp     al, 10
    je      .ended
    sub     eax, '0'
    cmp     eax, 9
    ja      read_archive.bad
    imul    rbx, rbx, 10
    jo      read_archive.bad
    add     rbx, rax
    jo      read_archive.bad
    jmp     .digit
.ended:
    mov     rax, rbx
    pop     rbx
    ret

; same_file: ZF set when st_old and st_other are the same
same_file:
    mov     rax, [st_old + ST_INO]
    cmp     rax, [st_other + ST_INO]
    jne     .out
    mov     rax, [st_old + ST_DEV]
    cmp     rax, [st_other + ST_DEV]
.out:
    ret

; create: call rdi, and if there is no directory for the file make that and
; call it again; SF set and rax = -errno on failure
create:
    push    rdi
    call    rdi
    pop     rdi
    cmp     rax, -ENOENT
    jne     .out
    push    rdi
    mov     rdi, dest
    call    make_above
    pop     rdi
    call    rdi
.out:
    test    rax, rax
    ret

; set_meta: owner, mode and times from rsi for the file rdi
set_meta:
    push    rbx
    push    r12
    push    r13
    mov     rbx, rdi
    mov     r12, rsi
    mov     r13d, 0o777                 ;the bits of the mode that count
    cmp     byte [keep_owner], 0
    je      .mode
    mov     eax, SYS_LCHOWN
    mov     esi, [r12 + M_UID]
    mov     edx, [r12 + M_GID]
    syscall
    test    rax, rax
    js      .not_owned
    cmp     byte [keep_mode], 0
    je      .mode
    mov     r13d, 0o6777
    jmp     .mode
.not_owned:
    call    .fail
.mode:
    test    dword [r12 + M_FLAGS], MF_LINK
    jnz     .times
    cmp     byte [keep_mode], 0
    jne     .exact
    test    dword [r12 + M_FLAGS], MF_OLD
    jnz     .times
    mov     eax, [umask_now]
    not     eax
    and     r13d, eax
    jmp     .change
.exact:
    or      r13d, 0o1000
.change:
    mov     esi, [r12 + M_MODE]
    and     esi, r13d
    mov     rdi, rbx
    mov     eax, SYS_CHMOD
    syscall
    test    rax, rax
    jns     .times
    call    .fail
.times:
    mov     rax, [r12 + M_TIMES + 8]
    and     rax, [r12 + M_TIMES + 24]
    cmp     rax, TIME_OMIT
    je      .out
    mov     eax, SYS_UTIMENSAT
    mov     rdi, AT_CWD
    mov     rsi, rbx
    lea     rdx, [r12 + M_TIMES]
    mov     r10d, AT_NOFOLLOW
    test    dword [r12 + M_FLAGS], MF_OLD
    jz      .utimes
    xor     r10d, r10d
.utimes:
    syscall
    test    rax, rax
    jns     .out
    call    .fail
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret
.fail:
    mov     rdi, rbx
    mov     byte [status], 1
    jmp     warn_errno

; enqueue: finish dest, with r12 bytes, in the end. It is a link to rdi, or
; when that is 0 a directory.
enqueue:
    push    rbx
    push    rdi
    mov     edi, Q_SIZE
    call    keep
    mov     rbx, rax
    pop     qword [rbx + Q_TARGET]
    mov     rdi, rbx
    mov     rsi, meta
    mov     ecx, M_SIZE
    rep     movsb
    mov     rsi, dest
    mov     rdx, r12
    call    keep_string
    mov     [rbx + Q_PATH], rax
    mov     [rbx + Q_LEN], r12
    mov     rax, [queue]
    mov     [rbx + Q_NEXT], rax
    mov     [queue], rbx
    cmp     qword [rbx + Q_TARGET], 0
    je      .out
    mov     rsi, dest
    mov     rdx, r12
    call    table_find
    test    rax, rax
    jz      .new
    mov     [rax + N_VALUE], rbx
    jmp     .out
.new:
    mov     rdi, rbx
    call    table_add
.out:
    pop     rbx
    ret

; finish_queue: make the symbolic links, and then set the times of directories,
; which change as long as files are made in them. A path is always longer than
; those of the directories it is in.
finish_queue:
    push    rbx
    push    r12
    push    r13
    xor     r12d, r12d
    mov     rax, [queue]
    test    rax, rax
    jz      .out
.count:
    inc     r12
    mov     rax, [rax + Q_NEXT]
    test    rax, rax
    jnz     .count
    lea     rdi, [r12*8]
    call    xalloc
    mov     rdi, rax
    lea     rcx, [rax + r12*8]          ;in the order that they came in
    mov     rax, [queue]
    mov     qword [queue], 0
.store:
    sub     rcx, 8
    mov     [rcx], rax
    mov     rax, [rax + Q_NEXT]
    test    rax, rax
    jnz     .store
    mov     rsi, r12
    mov     rdx, .compare
    call    msort
    mov     r13, rax
    xor     ebx, ebx
.link:
    mov     rdi, [r13 + rbx*8]
    cmp     qword [rdi + Q_TARGET], 0
    je      .next_link
    test    dword [rdi + M_FLAGS], MF_CANCELLED
    jnz     .next_link
    call    make_symlink
.next_link:
    inc     rbx
    cmp     rbx, r12
    jb      .link
    xor     ebx, ebx
.dir:
    mov     rsi, [r13 + rbx*8]
    cmp     qword [rsi + Q_TARGET], 0
    jne     .next_dir
    mov     rdi, [rsi + Q_PATH]
    call    set_meta
.next_dir:
    inc     rbx
    cmp     rbx, r12
    jb      .dir
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret
.compare:
    mov     rax, [rsi + Q_LEN]
    cmp     rax, [rdi + Q_LEN]
    ret

; make_symlink: the one that rdi describes
make_symlink:
    push    rbx
    push    r12
    mov     rbx, rdi
    mov     rsi, [rbx + Q_PATH]
    mov     rdi, dest
    mov     rcx, [rbx + Q_LEN]
    inc     rcx
    rep     movsb
    mov     r12, [rbx + Q_TARGET]
    mov     eax, SYS_UNLINK
    mov     rdi, dest
    syscall
    cmp     rax, -EISDIR
    je      .fail
    mov     rdi, .make
    call    create
    js      .fail
    mov     rdi, dest
    mov     rsi, rbx
    call    set_meta
.out:
    pop     r12
    pop     rbx
    ret
.fail:
    mov     rdi, dest
    call    warn_errno
    mov     byte [status], 1
    jmp     .out
.make:
    mov     eax, SYS_SYMLINK
    mov     rdi, r12
    mov     rsi, dest
    syscall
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
    mov     rdi, [in_fd]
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
    pushf
    add     [in_total], rbx
    popf
    pop     r13
    pop     r12
    pop     rbx
    ret
.fail:
    mov     rdi, [archive]              ;0 for a pipe
    call    warn_errno
    finish  1
