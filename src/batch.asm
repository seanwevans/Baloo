; src/batch.asm -- batch(1): run commands read from standard input.
; Usage: batch
;
; There is no queue or load average check behind this: the commands run right
; away, in the foreground.

    %include "include/sysdefs.inc"

    %define PROG "batch"

    %include "include/util.inc"
    %include "include/shellcmd.inc"

section .text
global _start

_start:
    args_init
    cmp     qword [opt_argc], 1
    jg      .usage
    call    read_commands
    jmp     run_commands
.usage:
    usage   1, "batch"
