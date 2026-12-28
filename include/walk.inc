; include/walk.inc -- go through a file tree.
;
;   walk        rdi = path, esi = WALK_ flags. Calls [walk_pre] for every file
;               found, directories before what is in them, and [walk_post] for
;               each directory after that. Files that cannot be examined and
;               directories that cannot be read are reported, and set
;               [walk_failed].
;
; Both are called with the path in walk_path, rsi = its struct stat, and
; edx = depth, 0 for the operand. They may clobber anything but rbx, rbp and
; r12-r15. When [walk_pre] returns with CF set, the directory is not entered,
; and [walk_post] is not called.
;
; A directory is read whole and closed before going down, so neither depth nor
; open files are a limit; a path is, at PATH_MAX. With WALK_ALL, a link to a
; directory that contains it is not entered. Needs include/util.inc.

    %define WALK_RECURSE 1
    %define WALK_OPERAND 2              ;follow a link given as the operand
    %define WALK_ALL 4                  ;follow all of them

    %define WALK_PATH_CAP 4096
    %define WALK_DEPTH_CAP (WALK_PATH_CAP / 2 + 1)
    %define WALK_CHUNK 65536
    %define WALK_LSTAT 6
    %define WALK_GETDENTS 217
    %define WALK_MUNMAP 11
    %define WALK_MREMAP 25
    %define WALK_DIRECTORY (O_RDONLY | 0x10000 | 0x80000) ;and close on exec
    %define ENAMETOOLONG 36
    %define ST_DEV 0
    %define ST_INO 8
    %define ST_MODE 24
    %define S_IFMT 0xF000
    %define S_IFDIR 0x4000

; a frame, one for each level
    %define W_STAT 0
    %define W_UP 144                    ;the frame above it, 0 at the top
    %define W_LIST 152                  ;directory entries
    %define W_CAP 160
    %define W_END 168
    %define W_LEN 176                   ;of the path
    %define W_SIZE 184

section .bss
    walk_path   resb WALK_PATH_CAP
    walk_len    resq 1
    walk_pre    resq 1
    walk_post   resq 1
    walk_flags  resd 1
    walk_failed resb 1

section .text

walk:
    mov     [walk_flags], esi
    xor     ecx, ecx
.copy:
    mov     al, [rdi + rcx]
    mov     [walk_path + rcx], al
    test    al, al
    jz      .copied
    inc     rcx
    cmp     rcx, WALK_PATH_CAP
    jb      .copy
    mov     byte [walk_failed], 1
    mov     rax, -ENAMETOOLONG
    jmp     warn_errno
.copied:
    mov     [walk_len], rcx
    xor     edx, edx
    xor     ecx, ecx
; fall through

; walk_node: examine walk_path, at depth edx, below the frame rcx
walk_node:
    push    rbx
    push    r12
    push    r13
    push    r14
    sub     rsp, W_SIZE
    mov     rbx, rsp
    mov     r12d, edx
    mov     [rbx + W_UP], rcx
    mov     ecx, WALK_ALL
    test    edx, edx
    jnz     .below
    mov     ecx, WALK_ALL | WALK_OPERAND
.below:
    mov     eax, SYS_STAT
    test    [walk_flags], ecx
    jnz     .stat
    mov     eax, WALK_LSTAT
.stat:
    mov     rdi, walk_path
    mov     rsi, rbx
    syscall
    test    rax, rax
    js      .error
    mov     rsi, rbx
    mov     edx, r12d
    call    [walk_pre]
    jc      .out
    mov     eax, [rbx + ST_MODE]
    and     eax, S_IFMT
    cmp     eax, S_IFDIR
    jne     .out
    test    dword [walk_flags], WALK_RECURSE
    jz      .out
    mov     rcx, [rbx + W_UP]           ;is it one of those it is in?
    mov     rax, [rbx + ST_INO]
    mov     rdx, [rbx + ST_DEV]
.ancestor:
    test    rcx, rcx
    jz      .enter
    cmp     rax, [rcx + ST_INO]
    jne     .older
    cmp     rdx, [rcx + ST_DEV]
    je      .out
.older:
    mov     rcx, [rcx + W_UP]
    jmp     .ancestor
.enter:
    mov     rax, [walk_len]
    mov     [rbx + W_LEN], rax
    call    walk_read
    mov     r13, [rbx + W_LIST]
.entry:
    cmp     r13, [rbx + W_END]
    jae     .leave
    lea     rsi, [r13 + 19]             ;d_name
    movzx   eax, word [r13 + 16]        ;d_reclen
    add     r13, rax
    cmp     byte [rsi], '.'
    jne     .join
    cmp     byte [rsi + 1], 0
    je      .entry
    cmp     word [rsi + 1], '.'
    je      .entry
.join:
    mov     rcx, [rbx + W_LEN]
    test    rcx, rcx
    jz      .slash
    cmp     byte [walk_path + rcx - 1], '/'
    je      .name
.slash:
    mov     byte [walk_path + rcx], '/'
    inc     rcx
.name:
    cmp     rcx, WALK_PATH_CAP
    jae     .long
    lodsb
    mov     [walk_path + rcx], al
    inc     rcx
    test    al, al
    jnz     .name
    dec     rcx
    mov     [walk_len], rcx
    lea     edx, [r12 + 1]
    mov     rcx, rbx
    call    walk_node
    jmp     .entry
.long:
    mov     rcx, [rbx + W_LEN]          ;name the directory it is in
    mov     byte [walk_path + rcx], 0
    mov     rax, -ENAMETOOLONG
    call    .report
    jmp     .entry
.leave:
    mov     rcx, [rbx + W_LEN]
    mov     [walk_len], rcx
    mov     byte [walk_path + rcx], 0
    mov     rdi, [rbx + W_LIST]
    mov     rsi, [rbx + W_CAP]
    mov     eax, WALK_MUNMAP
    syscall
    mov     rsi, rbx
    mov     edx, r12d
    call    [walk_post]
.out:
    add     rsp, W_SIZE
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret
.error:
    call    .report
    jmp     .out
.report:
    mov     byte [walk_failed], 1
    mov     rdi, walk_path
    jmp     warn_errno

; walk_read: read the directory walk_path into the frame rbx
walk_read:
    push    r12
    push    r13
    push    r14
    mov     eax, SYS_MMAP
    xor     edi, edi
    mov     esi, WALK_CHUNK
    mov     edx, 3                      ;read and write
    mov     r10d, 0x22                  ;private, anonymous
    or      r8, -1
    xor     r9d, r9d
    syscall
    cmp     rax, -4096
    ja      .memory
    mov     r12, rax
    mov     r13d, WALK_CHUNK
    xor     r14d, r14d                  ;bytes used
    mov     eax, SYS_OPEN
    mov     rdi, walk_path
    mov     esi, WALK_DIRECTORY
    syscall
    test    rax, rax
    js      .unreadable
    push    rax
.read:
    mov     rdx, r13
    sub     rdx, r14
    cmp     rdx, WALK_CHUNK / 2
    jae     .space
    mov     eax, WALK_MREMAP
    mov     rdi, r12
    mov     rsi, r13
    lea     rdx, [r13*2]
    mov     r10d, 1                     ;it may move
    syscall
    cmp     rax, -4096
    ja      .memory
    mov     r12, rax
    add     r13, r13
    jmp     .read
.space:
    mov     eax, WALK_GETDENTS
    mov     rdi, [rsp]
    lea     rsi, [r12 + r14]
    syscall
    test    rax, rax
    jz      .end
    js      .failed
    add     r14, rax
    jmp     .read
.failed:
    call    walk_node.report
.end:
    mov     eax, SYS_CLOSE
    pop     rdi
    syscall
    jmp     .out
.unreadable:
    call    walk_node.report
.out:
    mov     [rbx + W_LIST], r12
    mov     [rbx + W_CAP], r13
    add     r14, r12
    mov     [rbx + W_END], r14
    pop     r14
    pop     r13
    pop     r12
    ret
.memory:
    die     1, "out of memory"
