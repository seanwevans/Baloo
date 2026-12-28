; include/shellcmd.inc -- what at and batch share: read commands from standard
; input and hand them to the shell. Needs include/util.inc.
;
;   read_commands   -> [shell_argv + 16] = the text
;   run_commands    exec $SHELL (or /bin/sh) -c TEXT; does not return

section .rodata
    shell_dash_c    db "-c", 0

section .bss
    shell_argv  resq 4

section .text

read_commands:
    xor     edi, edi
    call    slurp
    mov     byte [rax + rdx], 0         ;slurp leaves room for this
    mov     [shell_argv + 16], rax
    mov     rax, [slurp_err]
    test    rax, rax
    jns     .out
    xor     edi, edi
    call    warn_errno
    finish  1
.out:
    ret

run_commands:
    call    find_shell
    mov     [shell_argv], rax
    mov     qword [shell_argv + 8], shell_dash_c
    mov     qword [shell_argv + 24], 0
    mov     rdi, shell_argv
    jmp     exec_or_die

; find_shell: -> rax = $SHELL, or /bin/sh when that is unset or empty
find_shell:
    mov     rdi, __shell_prefix
    mov     rsi, [opt_envp]
    call    __find_env
    test    rax, rax
    jz      .default
    cmp     byte [rax], 0
    jne     .out
.default:
    mov     rax, __default_shell
.out:
    ret
