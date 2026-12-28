; include/sysdefs.inc

    %include "include/defines.inc"
    %include "include/macros.inc"

section .bss
    __path_buf resb 4096
    __path_buf_size equ $ - __path_buf

section .text
global open_file
global open_dest_file
global strlen

section .data
    error_msg_open db "Error opening file", 10
    error_msg_open_len equ $ - error_msg_open
    error_msg_read db "Error reading file", 10
    error_msg_read_len equ $ - error_msg_read
    error_msg_write db "Error writing file", 10
    error_msg_write_len equ $ - error_msg_write
    __path_prefix db "PATH=", 0
    __default_path db "/usr/bin:/bin", 0
    __shell_prefix db "SHELL=", 0
    __default_shell db "/bin/sh", 0

section .text

open_file:
    cmp rsi, 0
    je .use_default
    mov rax, SYS_OPEN
    mov rdi, rsi
    mov rsi, O_RDONLY
    mov rdx, 0
    syscall
    cmp rax, 0
    jl .fail
    ret
.use_default:
    mov rax, rdi
    ret
.fail:
    write STDERR_FILENO, error_msg_open, error_msg_open_len
    exit 1

open_dest_file:
    cmp rsi, 0
    je .use_default
    mov rax, SYS_OPEN
    mov rdi, rsi
    mov rsi, O_WRONLY | O_CREAT | O_TRUNC
    mov rdx, DEFAULT_MODE
    syscall
    cmp rax, 0
    jl .fail
    ret
.use_default:
    mov rax, rdi
    ret
.fail:
    write STDERR_FILENO, error_msg_open, error_msg_open_len
    exit 1

strlen:
    xor rbx, rbx
.loop:
    cmp byte [rsi + rbx], 0
    je .done
    inc rbx
    jmp .loop
.done:
    ret

; __find_env: return a pointer to an environment variable's value.
;   rdi = "NAME=" prefix (NUL-terminated, includes the '=')
;   rsi = envp (NULL-terminated array of char*)
;   returns rax = pointer just past the '=', or 0 when the var is absent.
;   clobbers rax, rcx, r8, r9
__find_env:
    mov r8, rsi
.fe_loop:
    mov r9, [r8]
    test r9, r9
    jz .fe_none
    mov rcx, rdi
.fe_cmp:
    mov al, [rcx]
    test al, al
    jz .fe_found
    cmp al, [r9]
    jne .fe_next
    inc rcx
    inc r9
    jmp .fe_cmp
.fe_next:
    add r8, 8
    jmp .fe_loop
.fe_found:
    mov rax, r9
    ret
.fe_none:
    xor rax, rax
    ret

; __path_execve: execve a program, searching PATH like execvp(3) when the
;                program name contains no slash.
;   rdi = program name (NUL-terminated)
;   rsi = argv (NULL-terminated) for the new image
;   rdx = envp (NULL-terminated)
;   returns ONLY on failure, with rax = -errno: -EACCES when some candidate
;   was found but could not be run, else what the last one failed with.
;   clobbers r8-r15, etc.
__path_execve:
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    xor rcx, rcx
.scan_slash:
    mov al, [r12 + rcx]
    inc rcx
    cmp al, '/'
    je .direct
    test al, al
    jnz .scan_slash
    push rbx
    mov rbx, rcx                        ;name length, NUL included
    push qword -ENOENT                  ;[rsp] = result so far
    cmp rcx, 1
    je .exhausted                       ;an empty name is never found
    mov rdi, __path_prefix
    mov rsi, r14
    call __find_env
    test rax, rax
    jnz .have_path
    mov rax, __default_path
.have_path:
    mov r15, rax
.entry_loop:
    xor rcx, rcx                        ;length of this entry
.measure:
    mov al, [r15 + rcx]
    test al, al
    jz .measured
    cmp al, ':'
    je .measured
    inc rcx
    jmp .measure
.measured:
    lea rax, [rcx + rbx + 1]
    cmp rax, __path_buf_size
    ja .next_entry                      ;longer than any path may be
    mov rdi, __path_buf
    mov rsi, r15
    mov rdx, rcx
    rep movsb
    test rdx, rdx                       ;an empty entry is the current directory
    jz .append_name
    mov byte [rdi], '/'
    inc rdi
.append_name:
    mov rsi, r12
    mov rcx, rbx
    rep movsb
    mov rdi, __path_buf
    mov rsi, r13
    mov rdx, r14
    mov rax, SYS_EXECVE
    syscall
    cmp qword [rsp], -EACCES
    je .next_entry
    mov [rsp], rax
.next_entry:
    mov al, [r15]
    test al, al
    jz .exhausted
    inc r15
    cmp al, ':'
    jne .next_entry
    jmp .entry_loop
.exhausted:
    pop rax
    pop rbx
    ret
.direct:
    mov rdi, r12
    mov rsi, r13
    mov rdx, r14
    mov rax, SYS_EXECVE
    syscall
    ret
