; ---------------------------------------------------------------------------
; Walking a directory. A name that is not a directory is searched; a
; directory is descended into unless --exclude-dir turns it away.
; ---------------------------------------------------------------------------

; path_set: pathbuf becomes the NUL terminated name at rdi.
path_set:
    xor     rcx, rcx
.byte:
    movzx   eax, byte [rdi + rcx]
    mov     [pathbuf + rcx], al
    test    al, al
    jz      .done
    inc     rcx
    jmp     .byte
.done:
    mov     [pathlen], rcx
    ret

; walk_path: what pathbuf names, with rdi saying whether it was named on the
; command line rather than found inside a directory.
walk_path:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    mov     r15, rdi
    mov     rax, SYS_LSTAT_ID
    cmp     byte [opt_R], 0
    je      .stat
    mov     rax, SYS_STAT
.stat:
    mov     rdi, pathbuf
    mov     rsi, stbuf
    syscall
    test    rax, rax
    js      .missing
    mov     eax, [stbuf + ST_MODE_OFF]
    and     eax, S_IFMT
    cmp     eax, S_IFDIR
    je      .directory
; a plain file, unless a filter turns it away
    call    name_filtered
    test    al, al
    jnz     .out
    test    r15, r15
    jnz     .noforce
    cmp     byte [opt_h], 0
    jne     .noforce
    mov     byte [opt_H], 1
.noforce:
    mov     rax, SYS_OPEN
    mov     rdi, pathbuf
    mov     rsi, O_RDONLY | O_NONBLOCK_FLAG | O_NOCTTY_FLAG
    xor     rdx, rdx
    syscall
    test    rax, rax
    js      .openfailed
    mov     r13, rax
    mov     rdi, rax
    mov     rsi, pathbuf
    call    do_grep
    mov     rax, SYS_CLOSE
    mov     rdi, r13
    syscall
    jmp     .out
.openfailed:
    mov     rdi, pathbuf
    call    report_missing
    jmp     .out
.missing:
    mov     rdi, pathbuf
    call    report_missing
    jmp     .out

.directory:
    test    r15, r15
    jnz     .enter
    mov     rdi, pathbuf
    call    basename_of
    mov     rdi, rax
    call    dir_excluded
    test    al, al
    jnz     .out
.enter:
    mov     rax, SYS_OPEN
    mov     rdi, pathbuf
    mov     rsi, O_RDONLY | O_DIRECTORY_FLAG
    xor     rdx, rdx
    syscall
    test    rax, rax
    js      .out
    mov     r13, rax
    mov     r14, [pathlen]
; entries are read into this level's own buffer: descending into a
; subdirectory would otherwise overwrite the names still to be looked at here
    mov     rax, [walkdepth]
    imul    r15, rax, DIRCAP
    add     r15, dirbufs
    inc     qword [walkdepth]
.chunk:
    mov     rax, SYS_GETDENTS_ID
    mov     rdi, r13
    mov     rsi, r15
    mov     rdx, DIRCAP
    syscall
    test    rax, rax
    jle     .closedir
    mov     r12, rax
    xor     rbx, rbx
.entry:
    cmp     rbx, r12
    jae     .chunk
    lea     rdi, [r15 + rbx + 19]
    call    is_dot_name
    test    al, al
    jnz     .nextentry
    mov     [pathlen], r14
    cmp     r14, PATHCAP - 258          ;room for the longest name there is
    ja      .toolong
    mov     byte [pathbuf + r14], '/'
    lea     rdi, [pathbuf + r14 + 1]
    lea     rsi, [r15 + rbx + 19]
    call    copy_name
    lea     rcx, [r14 + 1]
    add     rcx, rax
    mov     [pathlen], rcx
    mov     byte [pathbuf + rcx], 0
    push    rbx
    xor     rdi, rdi
    call    walk_path
    pop     rbx
    jmp     .nextentry
.toolong:
    mov     byte [pathbuf + r14], 0
    mov     rdi, pathbuf
    call    report_missing
.nextentry:
    movzx   eax, word [r15 + rbx + 16]
    add     rbx, rax
    jmp     .entry
.closedir:
    dec     qword [walkdepth]
    mov     [pathlen], r14
    mov     byte [pathbuf + r14], 0
    mov     rax, SYS_CLOSE
    mov     rdi, r13
    syscall
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

is_dot_name:
    cmp     byte [rdi], '.'
    jne     .no
    cmp     byte [rdi + 1], 0
    je      .yes
    cmp     byte [rdi + 1], '.'
    jne     .no
    cmp     byte [rdi + 2], 0
    je      .yes
.no:
    xor     al, al
    ret
.yes:
    mov     al, 1
    ret

copy_name:
    xor     rax, rax
.byte:
    movzx   ecx, byte [rsi + rax]
    test    cl, cl
    jz      .out
    mov     [rdi + rax], cl
    inc     rax
    jmp     .byte
.out:
    ret

basename_of:
    mov     rax, rdi
    mov     rcx, rdi
.byte:
    movzx   edx, byte [rcx]
    test    dl, dl
    jz      .out
    cmp     dl, '/'
    jne     .step
    lea     rax, [rcx + 1]
.step:
    inc     rcx
    jmp     .byte
.out:
    ret

dir_excluded:
    push    rbx
    push    r12
    mov     rbx, rdi
    xor     r12, r12
.pattern:
    cmp     r12, [excl_dircnt]
    jae     .no
    mov     rdi, [excl_dir + r12 * 8]
    mov     rsi, rbx
    call    glob_match
    test    al, al
    jnz     .yes
    inc     r12
    jmp     .pattern
.no:
    xor     al, al
    pop     r12
    pop     rbx
    ret
.yes:
    mov     al, 1
    pop     r12
    pop     rbx
    ret

; name_filtered: al = 1 when --exclude or --include says to leave this file
; alone.
name_filtered:
    push    rbx
    push    r12
    mov     rax, [excl_patcnt]
    or      rax, [incl_patcnt]
    test    rax, rax
    jz      .no
    mov     rdi, pathbuf
    call    basename_of
    mov     rbx, rax
    xor     r12, r12
.excluded:
    cmp     r12, [excl_patcnt]
    jae     .checkinclude
    mov     rdi, [excl_pat + r12 * 8]
    mov     rsi, rbx
    call    glob_match
    test    al, al
    jnz     .yes
    inc     r12
    jmp     .excluded
.checkinclude:
    cmp     qword [incl_patcnt], 0
    je      .no
    xor     r12, r12
.included:
    cmp     r12, [incl_patcnt]
    jae     .yes
    mov     rdi, [incl_pat + r12 * 8]
    mov     rsi, rbx
    call    glob_match
    test    al, al
    jnz     .no
    inc     r12
    jmp     .included
.no:
    xor     al, al
    pop     r12
    pop     rbx
    ret
.yes:
    mov     al, 1
    pop     r12
    pop     rbx
    ret

; glob_match: the shell's own kind of pattern, rdi against the name rsi.
glob_match:
    push    rbx
    push    r12
    mov     rbx, rdi
    mov     r12, rsi
    movzx   eax, byte [rbx]
    test    al, al
    jz      .atend
    cmp     al, '*'
    je      .star
    cmp     al, '?'
    je      .single
    cmp     al, '['
    je      .set
    cmp     al, [r12]
    jne     .no
    cmp     byte [r12], 0
    je      .no
    lea     rdi, [rbx + 1]
    lea     rsi, [r12 + 1]
    call    glob_match
    jmp     .out
.single:
    cmp     byte [r12], 0
    je      .no
    lea     rdi, [rbx + 1]
    lea     rsi, [r12 + 1]
    call    glob_match
    jmp     .out
.star:
    lea     rdi, [rbx + 1]
    mov     rsi, r12
    call    glob_match
    test    al, al
    jnz     .out
    cmp     byte [r12], 0
    je      .no
    mov     rdi, rbx
    lea     rsi, [r12 + 1]
    call    glob_match
    jmp     .out
.set:
    cmp     byte [r12], 0
    je      .no
    lea     rdi, [rbx + 1]
    movzx   esi, byte [r12]
    call    glob_set                    ;-> al match, rax past the bracket
    test    cl, cl
    jz      .no
    mov     rdi, rax
    lea     rsi, [r12 + 1]
    call    glob_match
    jmp     .out
.atend:
    cmp     byte [r12], 0
    jne     .no
    mov     al, 1
    jmp     .out
.no:
    xor     al, al
.out:
    pop     r12
    pop     rbx
    ret

; glob_set: does the byte rsi fall in the set starting at rdi? cl says so and
; rax points past the closing bracket.
glob_set:
    push    rbx
    push    r12
    push    r13
    mov     rbx, rdi
    xor     r13, r13                    ;whether the set is turned inside out
    cmp     byte [rbx], '!'
    je      .negate
    cmp     byte [rbx], '^'
    jne     .items
.negate:
    mov     r13, 1
    inc     rbx
.items:
    xor     r12, r12                    ;whether the byte was found
.item:
    movzx   eax, byte [rbx]
    test    al, al
    jz      .done
    cmp     al, ']'
    je      .done
    cmp     byte [rbx + 1], '-'
    jne     .single
    cmp     byte [rbx + 2], ']'
    je      .single
    cmp     sil, al
    jb      .skiprange
    movzx   ecx, byte [rbx + 2]
    cmp     sil, cl
    ja      .skiprange
    mov     r12, 1
.skiprange:
    add     rbx, 3
    jmp     .item
.single:
    cmp     sil, al
    jne     .skipone
    mov     r12, 1
.skipone:
    inc     rbx
    jmp     .item
.done:
    cmp     byte [rbx], ']'
    jne     .past
    inc     rbx
.past:
    test    r13, r13
    jz      .plain
    xor     r12, 1
.plain:
    mov     rcx, r12
    mov     rax, rbx
    pop     r13
    pop     r12
    pop     rbx
    ret

stdout_is_tty:
    mov     rax, 16                     ;ioctl
    mov     rdi, STDOUT_FILENO
    mov     rsi, 0x5401                 ;TCGETS
    mov     rdx, stbuf
    syscall
    test    rax, rax
    jnz     .no
    mov     al, 1
    ret
.no:
    xor     al, al
    ret

str_equal:
    xor     rcx, rcx
.byte:
    movzx   eax, byte [rdi + rcx]
    cmp     al, [rsi + rcx]
    jne     .no
    test    al, al
    jz      .yes
    inc     rcx
    jmp     .byte
.yes:
    mov     al, 1
    ret
.no:
    xor     al, al
    ret

strlen_of:
    xor     rax, rax
.byte:
    cmp     byte [rdi + rax], 0
    je      .out
    inc     rax
    jmp     .byte
.out:
    ret
