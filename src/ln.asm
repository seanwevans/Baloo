; src/ln.asm -- ln(1): create hard or symbolic links.
; Usage: ln [-fLnPrsTv] SOURCE... DEST       or -t DIR SOURCE...
;        ln [-fLnPrsTv] SOURCE               (in the current directory)
;
;   -f      replace what is at the destination
;   -L, -P  make a hard link to what a symbolic link SOURCE points to, or to
;           the link itself (default)
;   -n      take a DEST that is a symbolic link for the name of the new link,
;           even if it points to a directory
;   -r      make a symbolic link relative to the directory it is in
;   -s      make symbolic links
;   -T      take DEST for the name of the new link, whatever it is
;   -v      say what is linked
;
; -f makes the link under another name first and renames that, so that the old
; destination is only gone once the new one is there.

    %include "include/sysdefs.inc"

    %define PROG "ln"

    %include "include/util.inc"
    %include "include/permute.inc"
    %include "include/paths.inc"

    %define SYS_LSTAT 6
    %define SYS_FCHDIR 81
    %define SYS_LINKAT 265
    %define AT_FDCWD -100
    %define AT_SYMLINK_FOLLOW 0x400
    %define O_PATH 0x200000
    %define S_IFMT 0xF000
    %define S_IFDIR 0x4000
    %define S_IFLNK 0xA000
    %define ENOTDIR 20
    %define ENAMETOOLONG 36
    %define PATH_CAP 4096

section .bss
    st_dest     resb 144
    st_source   resb 144
    dir         resq 1                  ;directory for the links, or 0
    cwd_fd      resq 1
    opt_f       resb 1
    opt_L       resb 1
    opt_n       resb 1
    opt_r       resb 1
    opt_s       resb 1
    opt_T       resb 1
    opt_v       resb 1
    status      resb 1
    link_dir    resb PATH_CAP
    source_dir  resb PATH_CAP
    relative    resb 4 * PATH_CAP
    temp        resq 1                  ;name for a new link before it moves
    temp_cap    resq 1
    temp_tail   resq 1                  ;where its random part goes
    random      resq 1

section .rodata
    optstring   db "fLnPrst:Tv", 0
    flags       db "fLnrsTv"
    flag_count  equ $ - flags
    flag_at     dq opt_f, opt_L, opt_n, opt_r, opt_s, opt_T, opt_v
    same_pre    db "ln: ", 0
    same_post   db ": this is the source itself", 10, 0
    v_sym       db "' -> '", 0
    v_hard      db "' => '", 0
    v_end       db "'", 10, 0
    temp_name   db ".ln-"
    temp_len    equ $ - temp_name

section .text
global _start

_start:
    args_init
.options:
    mov     rdi, optstring
    call    getopt_any
    test    al, al
    jz      .parsed
    cmp     al, '?'
    je      .usage
    cmp     al, 't'
    je      .directory
    cmp     al, 'P'
    je      .physical
    xor     ecx, ecx
.flag:
    cmp     al, [flags + rcx]
    je      .set
    inc     ecx
    cmp     ecx, flag_count
    jne     .flag
.set:
    mov     rcx, [flag_at + rcx*8]
    mov     byte [rcx], 1
    jmp     .options
.physical:
    mov     byte [opt_L], 0
    jmp     .options
.directory:
    mov     rax, [opt_arg]
    mov     [dir], rax
    jmp     .options

.parsed:
    mov     rbx, [opt_argv]
    mov     rcx, [opt_idx]
    lea     r12, [rbx + rcx*8]          ;the next source
    mov     rdx, [opt_argc]
    lea     r13, [rbx + rdx*8]          ;the end of the sources
    cmp     r12, r13
    jae     .usage
    cmp     qword [dir], 0
    jne     .each
    lea     rax, [r12 + 8]
    cmp     rax, r13
    jne     .last
    cmp     byte [opt_T], 0
    jne     .usage
    mov     qword [dir], path_dot
    jmp     .each
.last:
    sub     r13, 8
    mov     r14, [r13]                  ;the destination
    cmp     byte [opt_T], 0
    jne     .single
    mov     eax, SYS_LSTAT
    cmp     byte [opt_n], 0
    jne     .look
    mov     eax, SYS_STAT
.look:
    mov     rdi, r14
    mov     rsi, st_dest
    syscall
    test    rax, rax
    js      .single
    mov     eax, [st_dest + 24]
    and     eax, S_IFMT
    cmp     eax, S_IFDIR
    jne     .single
    mov     [dir], r14
    jmp     .each
.single:                                ;then there can be one source only
    lea     rax, [r12 + 8]
    cmp     rax, r13
    je      .each
    mov     rdi, r14
    mov     rax, -ENOTDIR
    call    warn_errno
    finish  1

.each:
    mov     rbx, [r12]
    mov     rdi, [dir]
    test    rdi, rdi
    jz      .link
    mov     rsi, rbx
    call    path_join
    mov     r14, rax
.link:
    call    make_link
    add     r12, 8
    cmp     r12, r13
    jb      .each
    movzx   edi, byte [status]
    jmp     finish_rdi
.usage:
    usage   1, "ln [-fLnPrsTv] [-t DIR] SOURCE... [DEST]"

; make_link: link r14 to the source rbx
make_link:
    push    r12
    push    r13
    mov     r12, rbx                    ;what the link gets
    cmp     byte [opt_r], 0
    je      .create
    cmp     byte [opt_s], 0
    je      .create
    call    make_relative
    jc      .failed
    mov     r12, relative
.create:
    mov     rsi, r14
    call    create
    test    rax, rax
    jns     .made
    cmp     rax, -EEXIST
    jne     .failed
    cmp     byte [opt_f], 0
    je      .failed
    call    same_entry
    je      .same
    call    temp_path
.try:
    call    temp_random
    mov     rsi, [temp]
    call    create
    cmp     rax, -EEXIST
    je      .try
    test    rax, rax
    js      .failed
    mov     eax, SYS_RENAME
    mov     rdi, [temp]
    mov     rsi, r14
    syscall
    mov     r13, rax
    mov     eax, SYS_UNLINK             ;still there if that failed, or did
    mov     rdi, [temp]                 ;nothing as both are the same file
    syscall
    mov     rax, r13
    test    rax, rax
    js      .failed
.made:
    cmp     byte [opt_v], 0
    je      .out
    mov     al, "'"
    call    out_byte
    mov     rsi, r14
    call    out_str
    mov     rsi, v_hard
    cmp     byte [opt_s], 0
    je      .arrow
    mov     rsi, v_sym
.arrow:
    call    out_str
    mov     rsi, r12
    call    out_str
    mov     rsi, v_end
    call    out_str
.out:
    pop     r13
    pop     r12
    ret
.same:
    mov     rsi, same_pre
    call    err_str
    mov     rsi, r14
    call    err_str
    mov     rsi, same_post
    call    err_str
    mov     byte [status], 1
    jmp     .out
.failed:                                ;because of the source?
    mov     r13, rax
    mov     byte [status], 1
    mov     rdi, r14
    cmp     byte [opt_s], 0
    jne     .blame
    mov     eax, SYS_LSTAT
    cmp     byte [opt_L], 0
    je      .check
    mov     eax, SYS_STAT
.check:
    mov     rdi, rbx
    mov     rsi, st_source
    syscall
    mov     rdi, rbx
    test    rax, rax
    js      .blame
    mov     eax, [st_source + 24]
    and     eax, S_IFMT
    cmp     eax, S_IFDIR
    je      .blame
    mov     rdi, r14
.blame:
    mov     rax, r13
    call    warn_errno
    jmp     .out

; create: make the link rsi to r12 -> rax
create:
    cmp     byte [opt_s], 0
    je      .hard
    mov     eax, SYS_SYMLINK
    mov     rdi, r12
    syscall
    ret
.hard:
    mov     rdx, AT_FDCWD
    mov     r10, rsi
    mov     rdi, rdx
    mov     rsi, r12
    xor     r8d, r8d
    cmp     byte [opt_L], 0
    je      .call
    mov     r8d, AT_SYMLINK_FOLLOW
.call:
    mov     eax, SYS_LINKAT
    syscall
    ret

; same_entry: ZF set when rbx and r14 name the same entry of a directory
same_entry:
    push    r12
    push    r13
    mov     rdi, rbx
    call    base_name
    mov     r12, rsi
    mov     r13, rdx
    mov     rdi, r14
    call    base_name
    cmp     rdx, r13
    jne     .out
    mov     rdi, r12
    mov     rcx, rdx
    repe    cmpsb
    jne     .out
    mov     rdi, rbx
    mov     r12, st_source
    call    .above
    js      .differ
    mov     rdi, r14
    mov     r12, st_dest
    call    .above
    js      .differ
    mov     rax, [st_source]
    cmp     rax, [st_dest]
    jne     .out
    mov     rax, [st_source + 8]
    cmp     rax, [st_dest + 8]
.out:
    pop     r13
    pop     r12
    ret
.differ:
    or      eax, 1
    jmp     .out
.above:                                 ;the directory of rdi
    call    cut_base
    mov     rdi, rax
    mov     rsi, r12
    mov     eax, SYS_STAT
    syscall
    call    uncut_base
    test    rax, rax
    ret

; temp_path: [temp] = a name in the directory of r14, to be completed
temp_path:
    push    rbx
    mov     rdi, r14
    call    base_name
    mov     rbx, rsi
    sub     rbx, r14                    ;length of the directory
    cmp     byte [r14], '/'
    jne     .size
    test    rbx, rbx
    jnz     .size
    inc     rbx                         ;the root itself
.size:
    lea     rdi, [rbx + temp_len + 9]
    cmp     rdi, [temp_cap]
    jbe     .fill
    add     rdi, 4096
    mov     [temp_cap], rdi
    call    xalloc
    mov     [temp], rax
.fill:
    mov     rdi, [temp]
    mov     rsi, r14
    mov     rcx, rbx
    rep     movsb
    mov     rsi, temp_name
    mov     ecx, temp_len
    rep     movsb
    mov     [temp_tail], rdi
    mov     byte [rdi + 8], 0
    pop     rbx
    ret

temp_random:
    mov     eax, SYS_GETRANDOM
    mov     rdi, random
    mov     esi, 8
    xor     edx, edx
    syscall
    mov     rdi, [temp_tail]
    mov     rax, [random]
    mov     ecx, 8
.digit:
    mov     dl, al
    and     dl, 15
    add     dl, 'a'
    mov     [rdi], dl
    inc     rdi
    shr     rax, 4
    dec     ecx
    jnz     .digit
    ret

; make_relative: [relative] = the source rbx as seen from the directory of r14.
; CF is set and rax = -errno when one of them cannot be entered.
make_relative:
    push    r12
    push    r13
    mov     rdi, r14
    call    cut_base
    mov     rdi, rax
    mov     rsi, link_dir
    call    real_dir
    call    uncut_base
    test    rax, rax
    js      .bad
    mov     rdi, rbx                    ;a directory is known by itself...
    mov     rsi, source_dir
    xor     r12d, r12d
    call    base_name
    cmp     byte [rsi], '.'
    jne     .above
    cmp     rdx, 1
    je      .whole
    cmp     word [rsi], '..'
    jne     .above
    cmp     rdx, 2
    jne     .above
.whole:
    mov     rdi, rbx
    mov     rsi, source_dir
    call    real_dir
    test    rax, rax
    js      .bad
    jmp     .compare
.above:                                 ;...else by its name in one
    mov     r12, rsi
    mov     r13, rdx
    mov     rdi, rbx
    call    cut_base
    mov     rdi, rax
    mov     rsi, source_dir
    call    real_dir
    call    uncut_base
    test    rax, rax
    js      .bad
.compare:                               ;skip the components they share
    xor     ecx, ecx
    xor     edx, edx                    ;end of the last shared one
.char:
    mov     al, [link_dir + rcx]
    mov     ah, [source_dir + rcx]
    test    al, al
    jz      .link_end
    test    ah, ah
    jz      .source_end
    cmp     al, ah
    jne     .shared
    inc     rcx
    cmp     al, '/'
    jne     .char
    mov     rdx, rcx
    jmp     .char
.link_end:
    test    ah, ah
    jz      .all
    cmp     ah, '/'
    jne     .shared
    jmp     .all
.source_end:
    cmp     al, '/'
    jne     .shared
.all:
    mov     rdx, rcx
.shared:
    mov     rdi, relative
    lea     rsi, [link_dir + rdx]       ;up from what is left of the link's...
.up:
    cmp     byte [rsi], '/'
    jne     .left
    inc     rsi
    jmp     .up
.left:
    cmp     byte [rsi], 0
    je      .down
    mov     word [rdi], '..'
    mov     byte [rdi + 2], '/'
    add     rdi, 3
.skip:
    inc     rsi
    cmp     byte [rsi], 0
    je      .down
    cmp     byte [rsi], '/'
    jne     .skip
    jmp     .up
.down:                                  ;...and down into the source's
    lea     rsi, [source_dir + rdx]
    cmp     byte [rsi], '/'
    jne     .copy
    inc     rsi
.copy:
    mov     al, [rsi]
    test    al, al
    jz      .name
    mov     [rdi], al
    inc     rsi
    inc     rdi
    cmp     byte [rsi], 0
    jne     .copy
    mov     byte [rdi], '/'
    inc     rdi
.name:
    test    r12, r12
    jz      .trim
    cmp     byte [r12], '/'
    je      .trim
    cmp     r13, 255                    ;longer than any name can be
    ja      .long
    mov     rsi, r12
    mov     rcx, r13
    rep     movsb
    jmp     .end
.trim:
    cmp     rdi, relative
    je      .here
    dec     rdi
    jmp     .end
.here:
    mov     byte [rdi], '.'
    inc     rdi
.end:
    mov     byte [rdi], 0
    clc
    jmp     .out
.long:
    mov     rax, -ENAMETOOLONG
.bad:
    stc
.out:
    pop     r13
    pop     r12
    ret

; real_dir: rdi = directory -> its real path at rsi; rax < 0 when that fails
real_dir:
    push    rbx
    push    r12
    push    r13
    mov     r12, rdi
    mov     r13, rsi
    cmp     qword [cwd_fd], 0
    jne     .enter
    mov     eax, SYS_OPEN
    mov     rdi, path_dot
    mov     esi, O_PATH
    xor     edx, edx
    syscall
    test    rax, rax
    js      .out
    mov     [cwd_fd], rax
.enter:
    mov     eax, SYS_CHDIR
    mov     rdi, r12
    syscall
    test    rax, rax
    js      .out
    mov     eax, SYS_GETCWD
    mov     rdi, r13
    mov     esi, PATH_CAP
    syscall
    mov     rbx, rax
    mov     eax, SYS_FCHDIR
    mov     rdi, [cwd_fd]
    syscall
    test    rax, rax
    js      .out
    mov     rax, rbx
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret
