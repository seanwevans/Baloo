; src/du.asm -- du(1): show how much space files take.
; Usage: du [-achkx] [-s | -d DEPTH] [-H | -L | -P] [FILE...]
;   -a  a line for every file, not just for directories
;   -s  one line for each FILE (default "."), like -d 0
;   -d  no lines for what is more than DEPTH levels below FILE
;   -c  a total at the end
;   -h  sizes like 1.5M instead of in units of 1024 bytes, which -k asks for
;   -x  stay on the file system FILE is on
;   -H  follow links given as FILE, -L all links, -P none (default)
;
; A file with several names is counted once.

    %include "include/sysdefs.inc"

    %define PROG "du"

    %include "include/util.inc"
    %include "include/walk.inc"

    %define ST_NLINK 16
    %define ST_BLOCKS 64
    %define SEEN_START 8192

section .bss
    blocks      resq WALK_DEPTH_CAP + 1 ;so far, for the directory at each depth
    total       resq 1
    max_depth   resq 1
    device      resq 1
    seen        resq 1                  ;hash table of device and inode
    seen_cap    resq 1
    seen_count  resq 1
    follow      resd 1
    opt_a       resb 1
    opt_c       resb 1
    opt_h       resb 1
    opt_s       resb 1
    opt_x       resb 1

section .rodata
    optstring   db "HLPacd:hksx", 0
    dot         db ".", 0
    m_total     db "total", 10, 0
    units       db "KMGTPE"

section .text
global _start

_start:
    args_init
    mov     qword [max_depth], -1
.options:
    mov     rdi, optstring
    call    getopt
    test    al, al
    jz      .parsed
    mov     rcx, opt_a
    cmp     al, 'a'
    je      .flag
    mov     rcx, opt_c
    cmp     al, 'c'
    je      .flag
    mov     rcx, opt_h
    cmp     al, 'h'
    je      .flag
    mov     rcx, opt_s
    cmp     al, 's'
    je      .flag
    mov     rcx, opt_x
    cmp     al, 'x'
    je      .flag
    cmp     al, 'k'
    je      .kilo
    cmp     al, 'd'
    je      .depth
    mov     ecx, WALK_OPERAND
    cmp     al, 'H'
    je      .follow
    mov     ecx, WALK_ALL
    cmp     al, 'L'
    je      .follow
    xor     ecx, ecx
    cmp     al, 'P'
    jne     .usage
.follow:
    mov     [follow], ecx
    jmp     .options
.flag:
    mov     byte [rcx], 1
    jmp     .options
.kilo:
    mov     byte [opt_h], 0
    jmp     .options
.depth:
    mov     rdi, [opt_arg]
    call    parse_uint
    jc      .baddepth
    mov     [max_depth], rax
    jmp     .options

.parsed:
    cmp     byte [opt_s], 0
    je      .start
    cmp     byte [opt_a], 0
    jne     .conflict
    cmp     qword [max_depth], 0
    jg      .conflict
    mov     qword [max_depth], 0
.start:
    mov     edi, SEEN_START * 16
    call    xalloc
    mov     [seen], rax
    mov     qword [seen_cap], SEEN_START
    mov     qword [walk_pre], visit
    mov     qword [walk_post], leave_dir
    or      dword [follow], WALK_RECURSE
    call    next_arg
    test    rax, rax
    jnz     .file
    mov     rax, dot
.file:
    mov     qword [blocks], 0
    mov     rdi, rax
    mov     esi, [follow]
    call    walk
    mov     rax, [blocks]
    add     [total], rax
    call    next_arg
    test    rax, rax
    jnz     .file
    cmp     byte [opt_c], 0
    je      .done
    mov     rax, [total]
    call    put_size
    mov     rsi, m_total
    call    out_str
.done:
    movzx   edi, byte [walk_failed]
    jmp     finish_rdi
.baddepth:
    die     1, "invalid depth"
.conflict:
    die     1, "-s cannot be combined with -a or -d"
.usage:
    usage   1, "du [-achkx] [-s | -d DEPTH] [-H | -L | -P] [FILE...]"

; [blocks + d*8] collects what is in the directory at depth d-1, and once that
; is complete, is added to its own [blocks] entry. So a file at depth d counts
; toward entry d, and entry 0 is the sum for the operand.
visit:
    push    rbx
    push    r12
    mov     rbx, rsi
    mov     r12d, edx
    test    edx, edx
    jnz     .below
    mov     rax, [rbx + ST_DEV]
    mov     [device], rax
.below:
    cmp     byte [opt_x], 0
    je      .device
    mov     rax, [rbx + ST_DEV]
    cmp     rax, [device]
    jne     .skip
.device:
    mov     eax, [rbx + ST_MODE]
    and     eax, S_IFMT
    cmp     eax, S_IFDIR
    je      .shared
    cmp     qword [rbx + ST_NLINK], 1
    jbe     .count
.shared:
    call    already_seen
    je      .skip
.count:
    mov     rax, [rbx + ST_BLOCKS]
    mov     ecx, [rbx + ST_MODE]
    and     ecx, S_IFMT
    cmp     ecx, S_IFDIR
    je      .directory
    add     [blocks + r12*8], rax
    test    r12d, r12d
    jz      .show
    cmp     byte [opt_a], 0
    je      .out
.show:
    mov     edx, r12d
    call    show
.out:
    clc
    pop     r12
    pop     rbx
    ret
.directory:
    mov     [blocks + r12*8 + 8], rax
    jmp     .out
.skip:
    stc
    pop     r12
    pop     rbx
    ret

leave_dir:
    mov     rax, [blocks + rdx*8 + 8]
    add     [blocks + rdx*8], rax
; show: print the size rax for walk_path, unless depth edx is too deep
show:
    mov     edx, edx
    cmp     rdx, [max_depth]
    ja      .out
    call    put_size
    mov     rsi, walk_path
    call    out_str
    mov     al, 10
    jmp     out_byte
.out:
    ret

; put_size: print rax, in blocks of 512 bytes, and a tab
put_size:
    cmp     byte [opt_h], 0
    jne     .human
    inc     rax
    shr     rax, 1
    call    out_uint
    jmp     .tab
.human:
    push    rbx
    xor     ebx, ebx                    ;index of the unit
    shl     rax, 9
    cmp     rax, 1024
    jb      .bytes
    xor     ecx, ecx                    ;shift for the unit
.unit:
    add     ecx, 10
    inc     ebx
    mov     rdx, rax
    shr     rdx, cl
    cmp     rdx, 1024
    jae     .unit
    lea     rdx, [rax + rax*4]          ;rounded up, as sizes are
    add     rdx, rdx
    mov     r8d, 1
    shl     r8, cl
    dec     r8
    add     rdx, r8
    shr     rdx, cl
    cmp     rdx, 100
    jb      .tenths
    add     rax, r8
    shr     rax, cl
    cmp     rax, 1024
    jb      .bytes
    mov     edx, 10
    inc     ebx
.tenths:
    mov     eax, edx
    xor     edx, edx
    mov     ecx, 10
    div     ecx
    push    rdx
    call    out_uint
    mov     al, '.'
    call    out_byte
    pop     rax
.bytes:
    call    out_uint
    test    ebx, ebx
    jz      .suffixed
    mov     al, [units + rbx - 1]
    call    out_byte
.suffixed:
    pop     rbx
.tab:
    mov     al, 9
    jmp     out_byte

; already_seen: look the file with the stat rbx up, and remember it. ZF set
; when it was there.
already_seen:
    mov     rax, [seen_count]
    add     rax, rax
    cmp     rax, [seen_cap]
    jb      .room
    call    .grow
.room:
    mov     r8, [rbx + ST_INO]
    mov     r9, [rbx + ST_DEV]
    call    .find
    je      .out
    mov     [rdi], r8
    mov     [rdi + 8], r9
    inc     qword [seen_count]
    or      eax, 1
.out:
    ret
.find:                                  ;r8, r9 -> rdi = its slot; ZF if used
    mov     rdi, r8
    mov     rax, 0x9E3779B97F4A7C15
    imul    rdi, rax
    add     rdi, r9
    shr     rdi, 20
.probe:
    mov     rax, [seen_cap]
    dec     rax
    and     rdi, rax
    mov     rdx, rdi
    shl     rdi, 4
    add     rdi, [seen]
    cmp     qword [rdi], 0
    je      .free
    cmp     [rdi], r8
    jne     .taken
    cmp     [rdi + 8], r9
    je      .out
.taken:
    lea     rdi, [rdx + 1]
    jmp     .probe
.free:
    or      eax, 1
    ret
.grow:
    push    r12
    push    r13
    mov     r12, [seen]
    mov     r13, [seen_cap]
    mov     rdi, r13
    shl     rdi, 5
    call    xalloc
    mov     [seen], rax
    shl     qword [seen_cap], 1
.move:
    mov     r8, [r12]
    test    r8, r8
    jz      .next
    mov     r9, [r12 + 8]
    call    .find
    mov     [rdi], r8
    mov     [rdi + 8], r9
.next:
    add     r12, 16
    dec     r13
    jnz     .move
    pop     r13
    pop     r12
    ret
