; src/test.asm -- test(1): evaluate an expression.
; Usage: test [EXPRESSION]
;   Files    -b -c -d -e -f -g -G -h -k -L -N -O -p -r -s -S -u -w -x FILE
;            FILE1 -ef FILE2, FILE1 -nt FILE2, FILE1 -ot FILE2
;   Strings  STRING, -n STRING, -z STRING, S1 = S2, S1 == S2, S1 != S2,
;            S1 < S2, S1 > S2
;   Numbers  N1 -eq N2, and -ne -lt -le -gt -ge
;   Other    -t FD (a terminal), ! EXPR, EXPR -a EXPR, EXPR -o EXPR, ( EXPR )
;
; The exit status is 0 for true, 1 for false, and 2 for an error.
;
; Up to four arguments are taken as POSIX lays down by their number, so that
; an operand which looks like an operator does no harm. With more, or where
; that does not settle it, ! binds tighter than -a, and -a than -o.

    %include "include/sysdefs.inc"

    %define PROG "test"

    %include "include/util.inc"

    %define SYS_LSTAT 6
    %define SYS_IOCTL_ID 16
    %define SYS_FACCESSAT2 439
    %define SYS_ACCESS_ID 21
    %define AT_EACCESS 0x200
    %define TCGETS 0x5401
    %define ST_DEV 0
    %define ST_INO 8
    %define ST_MODE 24
    %define ST_UID 28
    %define ST_GID 32
    %define ST_SIZE 48
    %define ST_ATIME 72
    %define ST_MTIME 88

section .bss
    stat1       resb 144
    stat2       resb 144
    terminal    resb 64

; operators, padded to eight bytes
    %macro operator 2
    dq %1, %2
    %endmacro

section .rodata
binary_ops:
    operator "=", equal
    operator "==", equal
    operator "!=", unequal
    operator "<", before
    operator ">", behind
    operator "-eq", int_eq
    operator "-ne", int_ne
    operator "-lt", int_lt
    operator "-le", int_le
    operator "-gt", int_gt
    operator "-ge", int_ge
    operator "-ef", same_file
    operator "-nt", newer
    operator "-ot", older
    operator 0, 0

section .text
global _start

; r12 = position in the arguments, r13 = number of them, r14 = the arguments.
; Everything that evaluates something returns al = 1 or 0.
_start:
    args_init
    mov     r12d, 1
    mov     r13, [opt_argc]
    mov     r14, [opt_argv]
    mov     rdi, r13
    dec     rdi
    jz      .false
    call    by_count
    cmp     r12, r13
    jne     .extra
    xor     al, 1
    movzx   edi, al
    jmp     finish_rdi
.false:
    finish  1
.extra:
    die     2, "extra argument"

; is: ZF set when argument r12 + rcx is the character dl
is:
    lea     rax, [r12 + rcx]
    cmp     rax, r13
    jae     .no
    mov     rax, [r14 + rax*8]
    xor     dh, dh
    cmp     [rax], dx
    ret
.no:
    or      eax, 1
    ret

; by_count: evaluate the next rdi arguments
by_count:
    cmp     rdi, 1
    je      one
    cmp     rdi, 2
    je      two
    cmp     rdi, 3
    je      three
    cmp     rdi, 4
    jne     disjunction
    xor     ecx, ecx
    mov     dl, '!'
    call    is
    jne     .parens
    inc     r12
    call    three
    xor     al, 1
    ret
.parens:
    mov     dl, '('
    call    is
    jne     disjunction
    mov     ecx, 3
    mov     dl, ')'
    call    is
    jne     disjunction
    inc     r12
    call    two
    inc     r12
    ret

one:
    mov     rax, [r14 + r12*8]
    inc     r12
    cmp     byte [rax], 0
    setne   al
    ret

two:
    xor     ecx, ecx
    mov     dl, '!'
    call    is
    jne     .unary
    inc     r12
    call    one
    xor     al, 1
    ret
.unary:
    call    unary
    jnc     .out
    die     2, "unary operator expected"
.out:
    ret

three:
    mov     rdi, [r14 + r12*8 + 8]
    call    find_binary
    jnc     binary
    xor     ecx, ecx
    mov     dl, '!'
    call    is
    jne     .parens
    inc     r12
    call    two
    xor     al, 1
    ret
.parens:
    mov     dl, '('
    call    is
    jne     .junction
    mov     ecx, 2
    mov     dl, ')'
    call    is
    jne     .junction
    inc     r12
    call    one
    inc     r12
    ret
.junction:
    mov     rax, [r14 + r12*8 + 8]
    call    is_junction
    je      disjunction
    die     2, "binary operator expected"

; is_junction: ZF set when the string rax is -a or -o
is_junction:
    cmp     word [rax], "-a"
    je      .end
    cmp     word [rax], "-o"
    jne     .out
.end:
    cmp     byte [rax + 2], 0
.out:
    ret

; disjunction, conjunction, term: the grammar for longer expressions
disjunction:
    push    rbx
    call    conjunction
    mov     ebx, eax
.next:
    cmp     r12, r13
    jae     .out
    mov     rax, [r14 + r12*8]
    cmp     word [rax], "-o"
    jne     .out
    cmp     byte [rax + 2], 0
    jne     .out
    inc     r12
    call    conjunction
    or      ebx, eax
    jmp     .next
.out:
    mov     eax, ebx
    pop     rbx
    ret

conjunction:
    push    rbx
    call    term
    mov     ebx, eax
.next:
    cmp     r12, r13
    jae     .out
    mov     rax, [r14 + r12*8]
    cmp     word [rax], "-a"
    jne     .out
    cmp     byte [rax + 2], 0
    jne     .out
    inc     r12
    call    term
    and     ebx, eax
    jmp     .next
.out:
    mov     eax, ebx
    pop     rbx
    ret

term:
    push    rbx
    xor     ebx, ebx                    ;an odd number of "!"
.bang:
    xor     ecx, ecx
    mov     dl, '!'
    call    is
    jne     .operand
    inc     r12
    xor     ebx, 1
    jmp     .bang
.operand:
    cmp     r12, r13
    jae     .missing
    mov     dl, '('
    call    is
    jne     .simple
    inc     r12
    mov     edi, 1                      ;count what is inside
.inside:
    mov     ecx, edi
    mov     dl, ')'
    call    is
    je      .counted
    lea     rax, [r12 + rdi]
    cmp     rax, r13
    jae     .counted
    inc     edi
    cmp     edi, 4
    jb      .inside
    mov     rdi, r13                    ;too much to go by the number
    sub     rdi, r12
    cmp     rdi, 5
    mov     eax, 5
    cmovb   rdi, rax
.counted:
    cmp     r12, r13
    jae     .missing
    call    by_count
    xor     ecx, ecx
    mov     dl, ')'
    push    rax
    call    is
    pop     rax
    jne     .unclosed
    inc     r12
    jmp     .out
.simple:
    mov     rax, r13
    sub     rax, r12
    cmp     rax, 3
    jb      .unary
    mov     rdi, [r14 + r12*8 + 8]
    call    find_binary
    jc      .unary
    call    binary
    jmp     .out
.unary:
    mov     rax, r13
    sub     rax, r12
    cmp     rax, 2
    jb      .string
    call    unary
    jnc     .out
.string:
    call    one
.out:
    xor     al, bl
    movzx   eax, al
    pop     rbx
    ret
.missing:
    die     2, "argument expected"
.unclosed:
    die     2, "')' expected"

; find_binary: rdi = string -> rsi = the function for that operator. CF set
; when it is none.
find_binary:
    xor     eax, eax                    ;the string as eight bytes
    xor     ecx, ecx
.char:
    movzx   edx, byte [rdi]
    inc     rdi
    test    edx, edx
    jz      .search
    shl     rdx, cl
    or      rax, rdx
    add     ecx, 8
    cmp     ecx, 32
    jb      .char
    stc
    ret
.search:
    test    rax, rax
    jz      .none
    mov     rcx, binary_ops
.next:
    mov     rsi, [rcx + 8]
    cmp     rax, [rcx]
    je      .out                        ;CF is clear
    add     rcx, 16
    cmp     qword [rcx], 0
    jne     .next
.none:
    stc
.out:
    ret

; binary: evaluate the next three arguments, the operator of which is rsi
binary:
    push    rbx
    push    r15
    mov     rbx, [r14 + r12*8]
    mov     r15, [r14 + r12*8 + 16]
    add     r12, 3
    call    rsi
    movzx   eax, al
    pop     r15
    pop     rbx
    ret

; The operators have their operands in rbx and r15.
equal:
    call    compare
    sete    al
    ret
unequal:
    call    compare
    setne   al
    ret
before:
    call    compare
    setb    al
    ret
behind:
    call    compare
    seta    al
    ret
compare:
    mov     rsi, rbx
    mov     rdi, r15
.char:
    mov     al, [rsi]
    cmp     al, [rdi]
    jne     .out
    inc     rsi
    inc     rdi
    test    al, al
    jnz     .char
.out:
    ret

int_eq:
    call    integers
    sete    al
    ret
int_ne:
    call    integers
    setne   al
    ret
int_lt:
    call    integers
    setl    al
    ret
int_le:
    call    integers
    setle   al
    ret
int_gt:
    call    integers
    setg    al
    ret
int_ge:
    call    integers
    setge   al
    ret
integers:
    mov     rdi, rbx
    call    integer
    push    rax
    mov     rdi, r15
    call    integer
    pop     rcx
    cmp     rcx, rax
    ret

; integer: the number rdi, which can have blanks around it, -> rax. Exits when
; it is not one.
integer:
    call    .blanks
    xor     r8d, r8d
    mov     al, [rdi]
    cmp     al, '-'
    sete    r8b
    je      .sign
    cmp     al, '+'
    jne     .start
.sign:
    inc     rdi
.start:
    mov     rsi, rdi
    xor     eax, eax                    ;negative, as that reaches further
.digit:
    movzx   ecx, byte [rdi]
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .end
    imul    rax, 10
    jo      .bad
    sub     rax, rcx
    jo      .bad
    inc     rdi
    jmp     .digit
.end:
    cmp     rdi, rsi
    je      .bad
    test    r8d, r8d
    jnz     .signed
    neg     rax
    jo      .bad
.signed:
    push    rax
    call    .blanks
    pop     rax
    cmp     byte [rdi], 0
    jne     .bad
    ret
.bad:
    die     2, "integer expected"
.blank:
    inc     rdi
.blanks:
    mov     al, [rdi]
    cmp     al, ' '
    je      .blank
    sub     al, 9
    cmp     al, 4
    jbe     .blank
    ret

; both: stat rbx and r15; al, ah = 1 for each that exists
both:
    mov     rdi, rbx
    mov     rsi, stat1
    call    .stat
    push    rax
    mov     rdi, r15
    mov     rsi, stat2
    call    .stat
    pop     rcx
    mov     ah, al
    mov     al, cl
    ret
.stat:
    mov     eax, SYS_STAT
    syscall
    test    rax, rax
    sete    al
    ret

same_file:
    call    both
    and     al, ah
    jz      .out
    mov     rcx, [stat1 + ST_INO]
    cmp     rcx, [stat2 + ST_INO]
    sete    al
    mov     rcx, [stat1 + ST_DEV]
    cmp     rcx, [stat2 + ST_DEV]
    sete    cl
    and     al, cl
.out:
    ret

; newer, older: a file that exists is newer than one that does not
newer:
    call    both
    cmp     ax, 0x0101
    je      .times
    cmp     al, ah
    seta    al
    ret
.times:
    call    file_times
    setg    al
    ret
older:
    call    both
    cmp     ax, 0x0101
    je      .times
    cmp     al, ah
    setb    al
    ret
.times:
    call    file_times
    setl    al
    ret
file_times:
    mov     rcx, [stat1 + ST_MTIME]
    cmp     rcx, [stat2 + ST_MTIME]
    jne     .out
    mov     rcx, [stat1 + ST_MTIME + 8]
    cmp     rcx, [stat2 + ST_MTIME + 8]
.out:
    ret

; unary: evaluate the next two arguments. CF set, and nothing used, when the
; first is not an operator.
unary:
    push    rbx
    mov     rbx, [r14 + r12*8 + 8]
    mov     rax, [r14 + r12*8]
    cmp     byte [rax], '-'
    jne     .none
    movzx   ecx, byte [rax + 1]
    test    ecx, ecx
    jz      .none
    cmp     byte [rax + 2], 0
    jne     .none
    add     r12, 2
    cmp     cl, 'n'
    je      .nonempty
    cmp     cl, 'z'
    je      .empty
    cmp     cl, 't'
    je      .terminal
    mov     edx, 4
    cmp     cl, 'r'
    je      .access
    mov     edx, 2
    cmp     cl, 'w'
    je      .access
    mov     edx, 1
    cmp     cl, 'x'
    je      .access
    cmp     cl, 'h'
    je      .link
    cmp     cl, 'L'
    je      .link
    mov     edx, 0x8000                 ;file types
    cmp     cl, 'f'
    je      .type
    mov     edx, 0x4000
    cmp     cl, 'd'
    je      .type
    mov     edx, 0x6000
    cmp     cl, 'b'
    je      .type
    mov     edx, 0x2000
    cmp     cl, 'c'
    je      .type
    mov     edx, 0x1000
    cmp     cl, 'p'
    je      .type
    mov     edx, 0xC000
    cmp     cl, 'S'
    je      .type
    mov     edx, 0o4000                 ;mode bits
    cmp     cl, 'u'
    je      .bit
    mov     edx, 0o2000
    cmp     cl, 'g'
    je      .bit
    mov     edx, 0o1000
    cmp     cl, 'k'
    je      .bit
    cmp     cl, 'e'
    je      .exists
    cmp     cl, 's'
    je      .size
    cmp     cl, 'O'
    je      .owner
    cmp     cl, 'G'
    je      .group
    cmp     cl, 'N'
    je      .unread
    sub     r12, 2
.none:
    stc
    jmp     .out
.nonempty:
    cmp     byte [rbx], 0
    setne   al
    jmp     .done
.empty:
    cmp     byte [rbx], 0
    sete    al
    jmp     .done
.terminal:
    mov     rdi, rbx
    call    integer
    mov     rdi, rax
    mov     ecx, eax
    xor     eax, eax
    cmp     rdi, rcx                    ;a descriptor has 32 bits
    jne     .done
    mov     eax, SYS_IOCTL_ID
    mov     esi, TCGETS
    mov     rdx, terminal
    syscall
    jmp     .zero
.access:                                ;for the effective ids, if the kernel
    push    rdx                         ;can do that
    mov     eax, SYS_FACCESSAT2
    mov     edi, AT_FDCWD
    mov     rsi, rbx
    mov     r10d, AT_EACCESS
    syscall
    pop     rsi
    cmp     rax, -38                    ;ENOSYS
    jne     .zero
    mov     eax, SYS_ACCESS_ID
    mov     rdi, rbx
    syscall
.zero:
    test    rax, rax
    sete    al
    jmp     .done
.link:
    mov     eax, SYS_LSTAT
    mov     edx, 0xA000
    jmp     .stat_type
.type:
    mov     eax, SYS_STAT
.stat_type:
    call    .stat
    jne     .false
    mov     eax, [stat1 + ST_MODE]
    and     eax, 0xF000
    cmp     eax, edx
    sete    al
    jmp     .done
.bit:
    mov     eax, SYS_STAT
    call    .stat
    jne     .false
    test    [stat1 + ST_MODE], edx
    setnz   al
    jmp     .done
.exists:
    mov     eax, SYS_STAT
    call    .stat
    sete    al
    jmp     .done
.size:
    mov     eax, SYS_STAT
    call    .stat
    jne     .false
    cmp     qword [stat1 + ST_SIZE], 0
    setne   al
    jmp     .done
.owner:
    mov     eax, SYS_STAT
    call    .stat
    jne     .false
    mov     eax, 107                    ;geteuid
    syscall
    cmp     eax, [stat1 + ST_UID]
    sete    al
    jmp     .done
.group:
    mov     eax, SYS_STAT
    call    .stat
    jne     .false
    mov     eax, 108                    ;getegid
    syscall
    cmp     eax, [stat1 + ST_GID]
    sete    al
    jmp     .done
.unread:
    mov     eax, SYS_STAT
    call    .stat
    jne     .false
    mov     rcx, [stat1 + ST_MTIME]
    cmp     rcx, [stat1 + ST_ATIME]
    jne     .compared
    mov     rcx, [stat1 + ST_MTIME + 8]
    cmp     rcx, [stat1 + ST_ATIME + 8]
.compared:
    setg    al
    jmp     .done
.false:
    xor     eax, eax
.done:
    movzx   eax, al
    clc
.out:
    pop     rbx
    ret
.stat:                                  ;ZF set on success; preserves rdx
    mov     rdi, rbx
    mov     rsi, stat1
    push    rdx
    syscall
    pop     rdx
    test    rax, rax
    ret
