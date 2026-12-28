; src/hash.asm -- hash(1): remember where programs are, or show that.
; Usage: hash [NAME...]
;        hash -r
;
; Looks for each program NAME in the directories of PATH and keeps the place it
; is found at. Without operands the places are shown; -r forgets them all. One
; that is not found is reported, and makes the exit status 1. A NAME with a
; slash is no matter for PATH, and is left alone.
;
; The table belongs to a shell, which a program cannot change, so this one is
; kept in $HOME/.baloo_hash; no shell uses it. See include/aliases.inc.

    %include "include/sysdefs.inc"

    %define PROG "hash"
    %define AL_FILE "/.baloo_hash"

    %include "include/util.inc"
    %include "include/aliases.inc"

    %define SYS_FACCESSAT 269
    %define AT_CWD -100
    %define X_OK 1
    %define ST_MODE 24
    %define S_IFMT 0xF000
    %define S_IFREG 0x8000
    %define PLACE_CAP 8192

section .bss
    st          resb 144
    place       resb PLACE_CAP
    status      resb 1

section .rodata
    optstring   db "r", 0
    path_is     db "PATH=", 0
    prefix      db "hash: ", 0
    unknown     db ": not found", 10, 0

section .text
global _start

_start:
    args_init
    xor     r12d, r12d                  ;1 for -r
.option:
    mov     rdi, optstring
    call    getopt
    test    al, al
    jz      .parsed
    cmp     al, 'r'
    jne     .usage
    mov     r12d, 1
    jmp     .option
.parsed:
    call    load_aliases
    call    next_arg
    mov     rbx, rax
    test    r12d, r12d
    jnz     .forget
    test    rax, rax
    jz      .list
    mov     rsi, [al_text]              ;make room for one more line of each
    mov     r13, [al_end]
    sub     r13, rsi
    mov     rdi, [opt_argc]
    imul    rdi, rdi, PLACE_CAP + 1
    add     rdi, r13
    call    xalloc
    mov     rsi, [al_text]
    mov     rdi, rax
    mov     [al_text], rax
    mov     rcx, r13
    rep     movsb
    mov     [al_end], rdi

.name:
    mov     rdi, rbx
    call    find_program
    jc      .missing
    test    rdx, rdx
    jz      .next                       ;there is a slash in it
    mov     r13, rdx                    ;length of the line in place
    mov     rdi, rbx
    mov     rdx, r14
    call    find_alias
    jc      .add
    call    drop_alias
.add:
    mov     rdi, [al_end]
    mov     rsi, rbx
    mov     rcx, r14
    rep     movsb
    mov     al, '='
    stosb
    mov     rsi, place
    mov     rcx, r13
    rep     movsb
    mov     al, 10
    stosb
    mov     [al_end], rdi
    jmp     .next
.missing:
    mov     rsi, prefix
    call    err_str
    mov     rsi, rbx
    call    err_str
    mov     rsi, unknown
    call    err_str
    mov     byte [status], 1
.next:
    call    next_arg
    mov     rbx, rax
    test    rax, rax
    jnz     .name
    call    save_aliases
.done:
    movzx   edi, byte [status]
    jmp     finish_rdi

.forget:
    test    rax, rax
    jnz     .usage
    mov     rax, [al_text]
    mov     [al_end], rax
    call    save_aliases
    jmp     .done

.list:                                  ;what is after the "=" of each line
    mov     rbx, [al_text]
.line:
    cmp     rbx, [al_end]
    jae     .done
    mov     al, [rbx]
    inc     rbx
    cmp     al, '='
    jne     .line
.place:
    mov     al, [rbx]
    inc     rbx
    mov     r12b, al
    call    out_byte
    cmp     r12b, 10
    jne     .place
    jmp     .line
.usage:
    usage   1, "hash [NAME... | -r]"

; find_program: look for the name rdi in PATH -> [place], rdx = its length, and
; r14 = that of the name. rdx = 0 when there is a slash in the name; CF set when
; it is not found.
find_program:
    push    rbx
    push    r12
    push    r13
    mov     rbx, rdi
    xor     r14d, r14d
.length:
    mov     al, [rbx + r14]
    test    al, al
    jz      .measured
    cmp     al, '/'
    je      .slash
    inc     r14
    jmp     .length
.slash:
    xor     edx, edx
    jmp     .out
.measured:
    test    r14, r14
    jz      .none
    mov     rdi, path_is
    mov     rsi, [opt_envp]
    call    __find_env
    test    rax, rax
    jz      .none
    mov     r12, rax
.directory:
    mov     rdi, place
    mov     rcx, PLACE_CAP - 3
    sub     rcx, r14
    jbe     .none
.byte:
    mov     al, [r12]
    test    al, al
    jz      .copied
    inc     r12
    cmp     al, ':'
    je      .copied
    stosb
    dec     rcx
    jnz     .byte
    jmp     .none
.copied:
    mov     r13b, al                    ;0 after the last one
    cmp     rdi, place
    jne     .slashed
    mov     al, '.'                     ;an empty one is the current directory
    stosb
.slashed:
    cmp     byte [rdi - 1], '/'
    je      .join
    mov     al, '/'
    stosb
.join:
    mov     rsi, rbx
    lea     rcx, [r14 + 1]
    rep     movsb
    push    rdi
    mov     eax, SYS_STAT
    mov     rdi, place
    mov     rsi, st
    syscall
    test    rax, rax
    js      .not_here
    mov     eax, [st + ST_MODE]
    and     eax, S_IFMT
    cmp     eax, S_IFREG
    jne     .not_here
    mov     eax, SYS_FACCESSAT
    mov     rdi, AT_CWD
    mov     rsi, place
    mov     edx, X_OK
    syscall
    test    rax, rax
    js      .not_here
    pop     rdx
    sub     rdx, place + 1
    jmp     .out                        ;CF is clear
.not_here:
    pop     rdi
    test    r13b, r13b
    jnz     .directory
.none:
    stc
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret
