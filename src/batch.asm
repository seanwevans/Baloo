; src/batch.asm -- batch(1): run commands when the system has less to do.
; Usage: batch
;
; The commands come from the standard input. They become a job in the queue "b"
; of at, which runs as soon as the load is not higher than the number of
; processors, or 1.5 when there is only one. See include/atjobs.inc.

    %include "include/sysdefs.inc"

    %define PROG "batch"

    %include "include/util.inc"
    %include "include/slurp.inc"
    %include "include/accounts.inc"
    %include "include/timezone.inc"
    %include "include/datefmt.inc"
    %include "include/jobs.inc"
    %include "include/atjobs.inc"

section .text
global _start

_start:
    args_init
    cmp     qword [opt_argc], 1
    jg      .usage
    mov     rdi, [opt_envp]
    call    tz_init
    call    jobs_dir
    xor     edi, edi
    call    slurp
    mov     rax, [slurp_err]
    test    rax, rax
    js      .failed
    mov     eax, SYS_TIME
    xor     edi, edi
    syscall
    mov     rdi, rax
    mov     rsi, [slurp_ptr]
    mov     rdx, [slurp_len]
    mov     byte [rsi + rdx], 10        ;the last line may lack it
    inc     rdx
    mov     al, 'b'
    mov     ecx, MAIL_OUTPUT
    call    add_job
    finish  0
.failed:
    xor     edi, edi
    call    warn_errno
    finish  1
.usage:
    usage   1, "batch"
