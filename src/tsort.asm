; src/tsort.asm -- tsort(1): put pairs into an order.
; Usage: tsort [FILE]
;
; The input is words in pairs: the first has to come before the second. A word
; paired with itself is only mentioned. When there is a loop, its members are
; reported, and it is broken up at one of its pairs; the exit status is 1.

    %include "include/sysdefs.inc"

    %define PROG "tsort"

    %include "include/util.inc"
    %include "include/slurp.inc"

    struc node
    .name       resq 1
    .length     resq 1
    .count      resq 1                  ;pairs in which it is second
    .pairs      resq 1                  ;those in which it is first
    .next       resq 1                  ;in the queue
    .before     resq 1                  ;while looking for a loop
.size:
    endstruc

    struc pair
    .second     resq 1                  ;0 when it is used up
    .next       resq 1
    endstruc

section .bss
    nodes       resq 1
    nodes_end   resq 1
    pairs_end   resq 1
    table       resq 1                  ;for looking up names
    table_mask  resq 1
    heap        resq 1
    status      resb 1

section .rodata
    optstring   db 0
    dash        db "-", 0
    m_loop      db PROG, ": the input contains a loop:", 10, 0
    m_member    db PROG, ": ", 0
    m_newline   db 10, 0

section .text
global _start

; rbx = position in the input, rbp = its end; later rbx = first of the queue,
; rbp = its last; r12 = nodes not printed yet
_start:
    args_init
    mov     rdi, optstring
    call    getopt
    test    al, al
    jnz     .usage
    call    next_arg
    test    rax, rax
    jz      .stdin
    mov     rbx, rax
    call    next_arg
    test    rax, rax
    jnz     .usage
    jmp     .open
.stdin:
    mov     rbx, dash
.open:
    mov     rdi, rbx
    call    open_in
    jc      .failed
    mov     rdi, rax
    call    slurp
    mov     rax, [slurp_err]
    test    rax, rax
    js      .unreadable
    mov     rbx, [slurp_ptr]
    mov     r12, [slurp_len]
    lea     rbp, [rbx + r12]
    shr     r12, 1                      ;the most words there can be
    inc     r12
    imul    rdi, r12, node.size
    call    xalloc
    mov     [nodes], rax
    mov     [nodes_end], rax
    imul    rdi, r12, 8                 ;a pair for every two words
    add     rdi, 16
    call    xalloc
    mov     [pairs_end], rax
    lea     rdi, [r12*8 + 8]
    call    xalloc
    mov     [heap], rax
    mov     eax, 16
.table:
    cmp     rax, r12
    jae     .sized
    add     rax, rax
    jmp     .table
.sized:
    add     rax, rax
    lea     rcx, [rax - 1]
    mov     [table_mask], rcx
    lea     rdi, [rax*8]
    call    xalloc
    mov     [table], rax

.read:
    call    word_at
    jc      .sort
    mov     r13, rax
    call    word_at
    jc      .odd
    cmp     rax, r13
    je      .read
    inc     qword [rax + node.count]
    mov     rcx, [pairs_end]
    mov     [rcx + pair.second], rax
    mov     rdx, [r13 + node.pairs]
    mov     [rcx + pair.next], rdx
    mov     [r13 + node.pairs], rcx
    add     qword [pairs_end], 16
    jmp     .read

.sort:                                  ;start with those that nothing is
    mov     rsi, [nodes]                ;before, in order of their names
    mov     rdi, [heap]
    xor     r12d, r12d
.first:
    cmp     rsi, [nodes_end]
    je      .starts
    inc     r12
    cmp     qword [rsi + node.count], 0
    jne     .notfirst
    mov     [rdi], rsi
    add     rdi, 8
.notfirst:
    add     rsi, node.size
    jmp     .first
.starts:
    xor     ebx, ebx
    mov     r13, rdi
    sub     r13, [heap]
    shr     r13, 3
    call    make_heap
.enqueue:
    test    r13, r13
    jz      .queue
    call    pop_heap
    call    append
    jmp     .enqueue

.queue:
    test    rbx, rbx
    jz      .empty
    mov     rsi, [rbx + node.name]
    mov     rdx, [rbx + node.length]
    call    out_buf
    mov     al, 10
    call    out_byte
    dec     r12
    mov     r14, [rbx + node.pairs]
.pair:
    test    r14, r14
    jz      .next
    mov     rax, [r14 + pair.second]
    test    rax, rax
    jz      .used
    dec     qword [rax + node.count]
    jnz     .used
    call    append
.used:
    mov     r14, [r14 + pair.next]
    jmp     .pair
.next:
    mov     qword [rbx + node.pairs], 0
    mov     qword [rbx + node.count], -1 ;done
    mov     rbx, [rbx + node.next]
    jmp     .queue
.empty:
    test    r12, r12
    jz      .done
    call    break_loop
    jmp     .queue
.done:
    movzx   edi, byte [status]
    jmp     finish_rdi
.odd:
    die     1, "the input has an odd number of words"
.unreadable:
    mov     rdi, rbx
    call    warn_errno
.failed:
    finish  1
.usage:
    usage   1, "tsort [FILE]"

; append: put the node rax at the end of the queue rbx, rbp
append:
    mov     qword [rax + node.next], 0
    test    rbx, rbx
    jz      .only
    mov     [rbp + node.next], rax
    mov     rbp, rax
    ret
.only:
    mov     rbx, rax
    mov     rbp, rax
    ret

; word_at: the node for the next word -> rax. CF set at the end.
word_at:
    cmp     rbx, rbp
    jae     .none
    mov     al, [rbx]
    call    .blank
    jne     .word
    inc     rbx
    jmp     word_at
.none:
    stc
    ret
.blank:
    cmp     al, ' '
    je      .is
    cmp     al, 10
    je      .is
    cmp     al, 9
.is:
    ret
.word:
    mov     rsi, rbx
    mov     r8, 0xcbf29ce484222325      ;FNV-1a
    mov     r9, 0x100000001b3
.byte:
    movzx   eax, byte [rbx]
    call    .blank
    je      .hashed
    xor     r8, rax
    imul    r8, r9
    inc     rbx
    cmp     rbx, rbp
    jb      .byte
.hashed:
    mov     rdx, rbx
    sub     rdx, rsi
    mov     r9, [table]
    mov     rax, r8
    shr     rax, 32
    xor     r8, rax
.probe:
    and     r8, [table_mask]
    mov     rax, [r9 + r8*8]
    test    rax, rax
    jz      .new
    cmp     rdx, [rax + node.length]
    jne     .other
    mov     rdi, [rax + node.name]
    mov     r10, rsi
    mov     rcx, rdx
    repe    cmpsb
    mov     rsi, r10
    je      .found
.other:
    inc     r8
    jmp     .probe
.new:
    mov     rax, [nodes_end]
    add     qword [nodes_end], node.size
    mov     [r9 + r8*8], rax
    mov     [rax + node.name], rsi
    mov     [rax + node.length], rdx
.found:
    clc
    ret

; less: CF set when the name of the node rax comes before that of rdx
less:
    push    rsi
    push    rdi
    mov     rsi, [rax + node.name]
    mov     rdi, [rdx + node.name]
    mov     rcx, [rax + node.length]
    cmp     rcx, [rdx + node.length]
    cmova   rcx, [rdx + node.length]
    test    rcx, rcx                    ;never 0
    repe    cmpsb
    jne     .out
    mov     rcx, [rax + node.length]
    cmp     rcx, [rdx + node.length]
    jmp     .popped
.out:
    mov     cl, [rsi - 1]
    cmp     cl, [rdi - 1]
.popped:
    pop     rdi
    pop     rsi
    ret

; make_heap: order the r13 nodes at [heap], with the first one on top
make_heap:
    mov     r14, r13
    shr     r14, 1
.next:
    dec     r14
    js      .out
    mov     rsi, r14
    call    sift
    jmp     .next
.out:
    ret

; pop_heap: take the first one -> rax
pop_heap:
    mov     r8, [heap]
    dec     r13
    mov     rax, [r8]
    push    rax
    mov     rax, [r8 + r13*8]
    mov     [r8], rax
    xor     esi, esi
    call    sift
    pop     rax
    ret

; sift: move number rsi down to where it belongs
sift:
    mov     r8, [heap]
.level:
    lea     rdi, [rsi*2 + 1]
    cmp     rdi, r13
    jae     .out
    lea     r9, [rdi + 1]
    cmp     r9, r13
    jae     .smaller
    mov     rax, [r8 + r9*8]
    mov     rdx, [r8 + rdi*8]
    call    less
    cmovc   rdi, r9
.smaller:
    mov     rax, [r8 + rdi*8]
    mov     rdx, [r8 + rsi*8]
    call    less
    jnc     .out
    mov     [r8 + rdi*8], rdx
    mov     [r8 + rsi*8], rax
    mov     rsi, rdi
    jmp     .level
.out:
    ret

; break_loop: all nodes left have something before them, so going back from any
; of them ends up in a loop. Report it, and drop one of its pairs.
break_loop:
    mov     byte [status], 1
    mov     rsi, [nodes]
    xor     r13d, r13d                  ;some node that is left
.node:
    cmp     rsi, [nodes_end]
    je      .linked
    cmp     qword [rsi + node.count], 0
    jle     .skip
    mov     r13, rsi
    mov     rdi, [rsi + node.pairs]
.pair:
    test    rdi, rdi
    jz      .skip
    mov     rax, [rdi + pair.second]
    test    rax, rax
    jz      .used
    mov     [rax + node.before], rsi
.used:
    mov     rdi, [rdi + pair.next]
    jmp     .pair
.skip:
    add     rsi, node.size
    jmp     .node
.linked:
    mov     rcx, r12                    ;after so many steps, it is in a loop
.back:
    mov     r13, [r13 + node.before]
    dec     rcx
    jnz     .back
    call    out_flush
    mov     rsi, m_loop
    call    err_str
    mov     r14, r13
.member:
    mov     rsi, m_member
    call    err_str
    mov     rsi, [r14 + node.name]
    mov     rdx, [r14 + node.length]
    mov     edi, STDERR_FILENO
    call    write_all
    mov     rsi, m_newline
    call    err_str
    mov     r14, [r14 + node.before]
    cmp     r14, r13
    jne     .member
    mov     rdi, [r13 + node.before]
    mov     rdi, [rdi + node.pairs]
.find:
    cmp     r13, [rdi + pair.second]
    je      .drop
    mov     rdi, [rdi + pair.next]
    jmp     .find
.drop:
    mov     qword [rdi + pair.second], 0
    dec     qword [r13 + node.count]
    jnz     .out
    mov     rax, r13
    call    append
.out:
    ret
