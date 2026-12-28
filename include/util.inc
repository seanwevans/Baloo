; include/util.inc -- helpers shared by the smaller utilities.
;
; Define PROG (the utility's name, as a string) before including this file; it
; prefixes every diagnostic. Every routine preserves rbx, rbp and r12-r15 and
; may clobber any other register, which is what the kernel does to rcx and r11
; anyway: never keep live values in caller-saved registers across a call.
;
;   args_init       (macro, first thing in _start) record argc/argv/envp
;   getopt          rdi = optstring ("ab:" style) -> rax = option character,
;                   0 when the options are done, '?' after reporting a bad one.
;                   An option's argument is left in [opt_arg].
;   next_arg        -> rax = next operand, 0 when there are none left
;   parse_uint      rdi = string -> rax; CF set unless it is all digits and fits
;   parse_int       the same with an optional sign; fits in a signed qword
;   streq           rdi, rsi = strings -> ZF set when equal
;   out_byte        al     \
;   out_str         rsi     | append to a buffer in front of standard output
;   out_buf         rsi,rdx |
;   out_uint        rax    /
;   out_uint_pad    rax = value, r8 = minimum width, r9b = padding character
;   out_flush       write the buffer out; exits 1 when that fails
;   write_all       rdi = fd, rsi, rdx -> CF set and rax = -errno on failure
;   warn_errno      rdi = operand (0 for none), rax = -errno -> "PROG: x: why"
;   err_str         rsi = string, written straight to standard error
;   warnx "text"    (macro) "PROG: text" on standard error
;   die CODE,"text" (macro) warnx, flush, exit
;   usage CODE,"t"  (macro) "Usage: t" on standard error, exit
;   finish CODE     (macro) flush, exit

    %ifndef BALOO_UTIL_INC
    %define BALOO_UTIL_INC

    %include "include/slurp.inc"

    %define OUT_CAP 65536
    %define EINTR   4
    %define EPIPE   32

    %macro args_init 0
    mov     rax, [rsp]
    mov     [opt_argc], rax
    lea     rcx, [rsp + 8]
    mov     [opt_argv], rcx
    lea     rcx, [rsp + rax*8 + 16]
    mov     [opt_envp], rcx
    mov     qword [opt_idx], 1
    %endmacro

    %macro warnx 1
    [section .rodata]
%%msg:
    db PROG, ": ", %1, 10
    %%len equ $ - %%msg
    __SECT__
    write   STDERR_FILENO, %%msg, %%len
    %endmacro

    %macro finish 1
    mov     rdi, %1
    jmp     finish_rdi
    %endmacro

    %macro die 2
    warnx   %2
    finish  %1
    %endmacro

    %macro usage 2
    [section .rodata]
%%msg:
    db "Usage: ", %2, 10
    %%len equ $ - %%msg
    __SECT__
    write   STDERR_FILENO, %%msg, %%len
    finish  %1
    %endmacro

section .bss
    opt_argc    resq 1
    opt_argv    resq 1
    opt_envp    resq 1
    opt_idx     resq 1                  ;next argv index to look at
    opt_pos     resq 1                  ;rest of the current option cluster, or 0
    opt_arg     resq 1
    out_len     resq 1
    num_buf     resb 32
    out_mem     resb OUT_CAP

section .rodata
    util_colon      db ": ", 0
    util_nl         db 10, 0
    util_prog       db PROG, 0
    util_badopt     db ": invalid option -- '", 0
    util_noarg      db ": option requires an argument -- '", 0
    util_quote_nl   db "'", 10, 0
    util_wrerr      db "write error", 0

    e_perm      db "Operation not permitted", 0
    e_noent     db "No such file or directory", 0
    e_srch      db "No such process", 0
    e_io        db "Input/output error", 0
    e_nxio      db "No such device or address", 0
    e_2big      db "Argument list too long", 0
    e_noexec    db "Exec format error", 0
    e_badf      db "Bad file descriptor", 0
    e_child     db "No child processes", 0
    e_nomem     db "Cannot allocate memory", 0
    e_acces     db "Permission denied", 0
    e_busy      db "Device or resource busy", 0
    e_exist     db "File exists", 0
    e_xdev      db "Invalid cross-device link", 0
    e_nodev     db "No such device", 0
    e_notdir    db "Not a directory", 0
    e_isdir     db "Is a directory", 0
    e_inval     db "Invalid argument", 0
    e_mfile     db "Too many open files", 0
    e_notty     db "Inappropriate ioctl for device", 0
    e_txtbsy    db "Text file busy", 0
    e_fbig      db "File too large", 0
    e_nospc     db "No space left on device", 0
    e_spipe     db "Illegal seek", 0
    e_rofs      db "Read-only file system", 0
    e_mlink     db "Too many links", 0
    e_pipe      db "Broken pipe", 0
    e_range     db "Numerical result out of range", 0
    e_long      db "File name too long", 0
    e_nosys     db "Function not implemented", 0
    e_notempty  db "Directory not empty", 0
    e_loop      db "Too many levels of symbolic links", 0
    e_notsup    db "Operation not supported", 0
    e_refused   db "Connection refused", 0
    e_other     db "Unknown error", 0

    align 8
errno_table:
    dq 1, e_perm, 2, e_noent, 3, e_srch, 5, e_io, 6, e_nxio, 7, e_2big
    dq 8, e_noexec, 9, e_badf, 10, e_child, 12, e_nomem, 13, e_acces
    dq 16, e_busy, 17, e_exist, 18, e_xdev, 19, e_nodev, 20, e_notdir
    dq 21, e_isdir, 22, e_inval, 24, e_mfile, 25, e_notty, 26, e_txtbsy
    dq 27, e_fbig, 28, e_nospc, 29, e_spipe, 30, e_rofs, 31, e_mlink
    dq 32, e_pipe, 34, e_range, 36, e_long, 38, e_nosys, 39, e_notempty
    dq 40, e_loop, 95, e_notsup, 111, e_refused, 0, e_other

section .text

finish_rdi:
    push    rdi
    call    out_flush
    pop     rdi
    mov     rax, SYS_EXIT
    syscall

getopt:
    push    rbx
    mov     rbx, rdi
    cmp     qword [opt_pos], 0
    jne     .cluster
    mov     rcx, [opt_idx]
    cmp     rcx, [opt_argc]
    jge     .end
    mov     rax, [opt_argv]
    mov     rsi, [rax + rcx*8]
    cmp     byte [rsi], '-'
    jne     .end
    cmp     byte [rsi + 1], 0           ;a bare "-" is an operand
    je      .end
    inc     qword [opt_idx]
    inc     rsi
    cmp     word [rsi], '-'             ;"--" ends the options
    je      .end
    mov     [opt_pos], rsi
.cluster:
    mov     rsi, [opt_pos]
    movzx   eax, byte [rsi]
    inc     rsi
    cmp     byte [rsi], 0
    jne     .more
    xor     esi, esi
.more:
    mov     [opt_pos], rsi
    cmp     al, ':'
    je      .bad
.find:
    mov     cl, [rbx]
    test    cl, cl
    jz      .bad
    inc     rbx
    cmp     cl, al
    jne     .find
    cmp     byte [rbx], ':'
    jne     .out
    test    rsi, rsi                    ;the argument is the rest of the word...
    jnz     .attached
    mov     rcx, [opt_idx]              ;...or the next one
    cmp     rcx, [opt_argc]
    jge     .missing
    mov     rdx, [opt_argv]
    mov     rsi, [rdx + rcx*8]
    inc     qword [opt_idx]
.attached:
    mov     [opt_arg], rsi
    mov     qword [opt_pos], 0
.out:
    pop     rbx
    ret
.end:
    xor     eax, eax
    pop     rbx
    ret
.missing:
    mov     rbx, util_noarg
    jmp     .report
.bad:
    mov     rbx, util_badopt
.report:
    mov     [num_buf], al
    mov     byte [num_buf + 1], 0
    mov     rsi, util_prog
    call    err_str
    mov     rsi, rbx
    call    err_str
    mov     rsi, num_buf
    call    err_str
    mov     rsi, util_quote_nl
    call    err_str
    mov     eax, '?'
    pop     rbx
    ret

next_arg:
    xor     eax, eax
    mov     rcx, [opt_idx]
    cmp     rcx, [opt_argc]
    jge     .none
    mov     rax, [opt_argv]
    mov     rax, [rax + rcx*8]
    inc     qword [opt_idx]
.none:
    ret

parse_uint:
    xor     eax, eax
    cmp     byte [rdi], 0
    je      .bad
    mov     r8d, 10
.digit:
    movzx   ecx, byte [rdi]
    test    ecx, ecx
    jz      .ok
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .bad
    mul     r8
    jc      .bad
    add     rax, rcx
    jc      .bad
    inc     rdi
    jmp     .digit
.ok:
    clc
    ret
.bad:
    stc
    ret

parse_int:
    cmp     byte [rdi], '-'
    je      .neg
    cmp     byte [rdi], '+'
    jne     .pos
    inc     rdi
.pos:
    call    parse_uint
    jc      .out
    test    rax, rax
    js      .bad
    clc
.out:
    ret
.neg:
    inc     rdi
    call    parse_uint
    jc      .out
    neg     rax
    jz      .zero
    jns     .bad
.zero:
    clc
    ret
.bad:
    stc
    ret

streq:
    xor     ecx, ecx
.loop:
    mov     al, [rdi + rcx]
    cmp     al, [rsi + rcx]
    jne     .out
    inc     rcx
    test    al, al
    jnz     .loop
.out:
    ret

out_byte:
    mov     rcx, [out_len]
    cmp     rcx, OUT_CAP
    jb      .store
    push    rax
    call    out_flush
    pop     rax
    xor     ecx, ecx
.store:
    mov     [out_mem + rcx], al
    inc     rcx
    mov     [out_len], rcx
    ret

out_str:
    xor     edx, edx
.len:
    cmp     byte [rsi + rdx], 0
    je      out_buf
    inc     rdx
    jmp     .len
out_buf:
    mov     rcx, OUT_CAP
    sub     rcx, [out_len]
    cmp     rdx, rcx
    ja      .big
.copy:
    mov     rdi, [out_len]
    add     [out_len], rdx
    add     rdi, out_mem
    mov     rcx, rdx
    rep     movsb
    ret
.big:
    push    rsi
    push    rdx
    call    out_flush
    pop     rdx
    pop     rsi
    cmp     rdx, OUT_CAP
    jbe     .copy
    mov     edi, STDOUT_FILENO
    call    write_all
    jc      out_failed
    ret

out_uint_pad:
    push    rbx
    push    r12
    mov     r12, r8
    mov     bl, r9b
    call    fmt_uint
    sub     r12, rdx
    push    rsi
    push    rdx
.pad:
    dec     r12
    js      .digits
    mov     al, bl
    call    out_byte
    jmp     .pad
.digits:
    pop     rdx
    pop     rsi
    pop     r12
    pop     rbx
    jmp     out_buf

out_uint:
    call    fmt_uint
    jmp     out_buf

; fmt_uint: rax = value -> rsi = digits, rdx = their count
fmt_uint:
    mov     rsi, num_buf + 32
    mov     ecx, 10
.digit:
    xor     edx, edx
    div     rcx
    add     dl, '0'
    dec     rsi
    mov     [rsi], dl
    test    rax, rax
    jnz     .digit
    mov     rdx, num_buf + 32
    sub     rdx, rsi
    ret

out_flush:
    mov     rdx, [out_len]
    test    rdx, rdx
    jz      .none
    mov     qword [out_len], 0
    mov     edi, STDOUT_FILENO
    mov     rsi, out_mem
    call    write_all
    jc      out_failed
.none:
    ret

out_failed:
    cmp     rax, -EPIPE                 ;the reader left; nothing to say
    je      .quiet
    mov     rdi, util_wrerr
    call    warn_errno
.quiet:
    exit    1

write_all:
    push    rbx
    push    r12
    push    r13
    mov     rbx, rdi
    mov     r12, rsi
    mov     r13, rdx
.more:
    test    r13, r13
    jz      .ok
    mov     eax, SYS_WRITE
    mov     rdi, rbx
    mov     rsi, r12
    mov     rdx, r13
    syscall
    cmp     rax, -EINTR
    je      .more
    test    rax, rax
    js      .bad
    add     r12, rax
    sub     r13, rax
    jmp     .more
.ok:
    clc
    jmp     .out
.bad:
    stc
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret

err_str:
    xor     edx, edx
.len:
    cmp     byte [rsi + rdx], 0
    je      .write
    inc     rdx
    jmp     .len
.write:
    mov     edi, STDERR_FILENO
    mov     eax, SYS_WRITE
    syscall
    ret

warn_errno:
    push    rbx
    push    r12
    mov     rbx, rdi
    mov     r12, rax
    neg     r12
    mov     rsi, util_prog
    call    err_str
    mov     rsi, util_colon
    call    err_str
    test    rbx, rbx
    jz      .reason
    mov     rsi, rbx
    call    err_str
    mov     rsi, util_colon
    call    err_str
.reason:
    mov     rcx, errno_table - 16
.next:
    add     rcx, 16
    mov     rax, [rcx]
    test    rax, rax
    jz      .found
    cmp     rax, r12
    jne     .next
.found:
    mov     rsi, [rcx + 8]
    call    err_str
    mov     rsi, util_nl
    call    err_str
    pop     r12
    pop     rbx
    ret

; open_in: rdi = path ("-" is standard input) -> rax = fd. On failure the
; reason is reported and CF is set.
open_in:
    cmp     word [rdi], '-'
    jne     .open
    xor     eax, eax
    ret
.open:
    push    rdi
    mov     eax, SYS_OPEN
    xor     esi, esi
    xor     edx, edx
    syscall
    pop     rdi
    test    rax, rax
    js      .fail
    clc
    ret
.fail:
    call    warn_errno
    stc
    ret

; close_in: rdi = fd; standard input is left alone.
close_in:
    test    rdi, rdi
    jz      .out
    mov     eax, SYS_CLOSE
    syscall
.out:
    ret

; exec_or_die: rdi = argv for the command. Runs it with PATH lookup; when that
; fails, reports why and exits 127 (not found) or 126 (found, will not run).
exec_or_die:
    push    rdi
    call    out_flush
    pop     rsi
    push    rsi
    mov     rdi, [rsi]
    mov     rdx, [opt_envp]
    call    __path_execve
    pop     rdi
    mov     rdi, [rdi]
    push    rax
    call    warn_errno
    pop     rax
    mov     edi, 127
    cmp     rax, -ENOENT
    je      .exit
    dec     edi
.exit:
    mov     eax, SYS_EXIT
    syscall

    %endif
