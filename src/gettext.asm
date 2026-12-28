; src/gettext.asm
;
; Minimal gettext runtime.  It prints MSGID translated through a GNU .mo
; catalog when one can be found, falling back to MSGID when the catalog or
; entry is absent.
;
; Supported usage:
;   gettext [-d DOMAIN] MSGID
;   gettext [DOMAIN] MSGID
;
; The catalog path is TEXTDOMAINDIR (default: /usr/share/locale), the active
; locale from LC_ALL/LC_MESSAGES/LANG (default: C), and the domain from -d,
; TEXTDOMAIN, or "messages":
;   $TEXTDOMAINDIR/$locale/LC_MESSAGES/$domain.mo
; Without a catalog for a locale like de_DE, the one for just de is used.

    %include "include/sysdefs.inc"

    %include "include/slurp.inc"

    %define PATH_CAP 4098               ;one more than any path that works

section .bss
    mobuf       resq 1                  ;the catalog
    pathbuf     resb PATH_CAP
    mo_size     resq 1
    msgid_ptr   resq 1
    msgid_len   resq 1
    domain_ptr  resq 1
    envp_ptr    resq 1
    general     resb 1                  ;1 to leave the country out

section .data
    newline         db WHITESPACE_NL
    usage_msg       db "Usage: gettext [-d DOMAIN] MSGID, gettext [DOMAIN] MSGID", WHITESPACE_NL
    usage_len       equ $ - usage_msg
    slash           db "/", 0
    lc_messages     db "/LC_MESSAGES/", 0
    dot_mo          db ".mo", 0
    default_domain  db "messages", 0
    default_dir     db "/usr/share/locale", 0
    c_locale        db "C", 0
    textdomain_eq   db "TEXTDOMAIN=", 0
    textdomaindir_eq db "TEXTDOMAINDIR=", 0
    lcall_eq        db "LC_ALL=", 0
    lcmessages_eq   db "LC_MESSAGES=", 0
    lang_eq         db "LANG=", 0

section .text
global _start

_start:
    pop     rbx                         ;argc
    mov     r12, rsp                    ;argv
    lea     r13, [rsp + rbx*8 + 8]      ;envp (after argv NULL)
    mov     [envp_ptr], r13

    mov     qword [domain_ptr], 0
    mov     qword [msgid_ptr], 0

    mov     rcx, 1
.parse_args:
    cmp     rcx, rbx
    jae     .args_done
    mov     rsi, [r12 + rcx*8]
    cmp     byte [rsi], '-'
    jne     .operand
    cmp     byte [rsi + 1], 'd'
    jne     .fallback_operand
    cmp     byte [rsi + 2], 0
    jne     .domain_attached
    inc     rcx
    cmp     rcx, rbx
    jae     .usage
    mov     rax, [r12 + rcx*8]
    mov     [domain_ptr], rax
    inc     rcx
    jmp     .parse_args
.domain_attached:
    lea     rax, [rsi + 2]
    mov     [domain_ptr], rax
    inc     rcx
    jmp     .parse_args
.fallback_operand:
.operand:
    mov     rax, [msgid_ptr]
    test    rax, rax
    jz      .first_operand
; POSIX form: gettext DOMAIN MSGID.  A second operand becomes MSGID and
; the first one becomes DOMAIN unless -d already provided a domain.
    cmp     qword [domain_ptr], 0
    jne     .replace_msgid
    mov     [domain_ptr], rax
.replace_msgid:
    mov     [msgid_ptr], rsi
    inc     rcx
    jmp     .parse_args
.first_operand:
    mov     [msgid_ptr], rsi
    inc     rcx
    jmp     .parse_args

.args_done:
    cmp     qword [msgid_ptr], 0
    je      .usage

    cmp     qword [domain_ptr], 0
    jne     .have_domain
    mov     rdi, textdomain_eq
    mov     rsi, [envp_ptr]
    call    __find_env
    test    rax, rax
    jnz     .set_domain
    mov     rax, default_domain
.set_domain:
    mov     [domain_ptr], rax
.have_domain:
    mov     rsi, [msgid_ptr]
    call    strlen
    mov     [msgid_len], rbx

.catalog:
    call    build_path
    call    load_catalog
    test    rax, rax
    jnz     .loaded
    cmp     byte [general], 0
    jne     .fallback
    mov     byte [general], 1
    jmp     .catalog
.loaded:
    call    find_translation
    test    rax, rax
    jz      .fallback
    mov     rsi, rax
    mov     rdx, rbx
    write   STDOUT_FILENO, rsi, rdx
    jmp     .print_nl

.fallback:
    mov     rsi, [msgid_ptr]
    mov     rdx, [msgid_len]
    write   STDOUT_FILENO, rsi, rdx
.print_nl:
    write   STDOUT_FILENO, newline, 1
    exit    0
.usage:
    write   STDERR_FILENO, usage_msg, usage_len
    exit    1

; pathbuf = dir / locale / LC_MESSAGES / domain .mo
build_path:
    mov     rdi, textdomaindir_eq
    mov     rsi, [envp_ptr]
    call    __find_env
    test    rax, rax
    jnz     .dir
    mov     rax, default_dir
.dir:
    mov     rdi, pathbuf
    mov     rsi, rax
    call    append_cstr
    mov     rsi, slash
    call    append_cstr

    push    rdi
    call    get_locale
    pop     rdi
    mov     rsi, rax
    call    append_locale
    mov     rsi, lc_messages
    call    append_cstr
    mov     rsi, [domain_ptr]
    call    append_cstr
    mov     rsi, dot_mo
    call    append_cstr
    mov     byte [rdi], 0
    ret

get_locale:
    mov     rdi, lcall_eq
    mov     rsi, [envp_ptr]
    call    __find_env
    call    usable_locale
    test    rax, rax
    jnz     .done
    mov     rdi, lcmessages_eq
    mov     rsi, [envp_ptr]
    call    __find_env
    call    usable_locale
    test    rax, rax
    jnz     .done
    mov     rdi, lang_eq
    mov     rsi, [envp_ptr]
    call    __find_env
    call    usable_locale
    test    rax, rax
    jnz     .done
    mov     rax, c_locale
.done:
    ret

usable_locale:
    test    rax, rax
    jz      .bad
    cmp     byte [rax], 0
    je      .bad
    ret
.bad:
    xor     rax, rax
    ret

; append_cstr: add the string rsi to pathbuf at rdi. What does not fit is
; dropped, and then the path is too long for the kernel.
append_cstr:
    mov     al, [rsi]
    test    al, al
    jz      .done
    cmp     rdi, pathbuf + PATH_CAP - 1
    jae     .done
    mov     [rdi], al
    inc     rdi
    inc     rsi
    jmp     append_cstr
.done:
    ret

; append locale until NUL, '.', or '@' (en_US.UTF-8 -> en_US), or '_' when
; [general] is set (en)
append_locale:
    mov     al, [rsi]
    test    al, al
    jz      .done
    cmp     al, '.'
    je      .done
    cmp     al, '@'
    je      .done
    cmp     al, '_'
    jne     .add
    cmp     byte [general], 0
    jne     .done
.add:
    cmp     rdi, pathbuf + PATH_CAP - 1
    jae     .done
    mov     [rdi], al
    inc     rdi
    inc     rsi
    jmp     append_locale
.done:
    ret

; load_catalog: read pathbuf; rax = 0 when that is not a catalog
load_catalog:
    mov     rax, SYS_OPEN
    mov     rdi, pathbuf
    mov     rsi, O_RDONLY
    xor     rdx, rdx
    syscall
    test    rax, rax
    js      .fail
    push    rax
    mov     rdi, rax
    call    slurp
    mov     [mobuf], rax
    mov     [mo_size], rdx
    pop     rdi
    mov     rax, SYS_CLOSE
    syscall
    cmp     qword [mo_size], 28
    jb      .fail
    mov     rax, [mobuf]
    cmp     dword [rax], 0x950412de
    jne     .fail
    mov     rax, 1
    ret
.fail:
    xor     rax, rax
    ret

; find_translation: rax = the translation and rbx = its length, or rax = 0.
; Entries that point outside the catalog are passed over.
find_translation:
    mov     r12, [mobuf]
    mov     r14d, [r12 + 8]             ;number of strings
    mov     r15d, [r12 + 12]            ;original table offset
    mov     r13d, [r12 + 16]            ;translation table offset
    lea     rax, [r15 + r14*8]
    cmp     rax, [mo_size]
    ja      .none
    lea     rax, [r13 + r14*8]
    cmp     rax, [mo_size]
    ja      .none
    add     r15, r12
    add     r13, r12
    xor     rcx, rcx
.loop:
    cmp     rcx, r14
    jae     .none
    mov     edx, [r15 + rcx*8]          ;orig len
    cmp     rdx, [msgid_len]
    jne     .next
    mov     eax, [r15 + rcx*8 + 4]      ;orig off
    lea     rsi, [r12 + rax]
    add     rax, rdx
    cmp     rax, [mo_size]
    ja      .next
    mov     rdi, [msgid_ptr]
    call    memeq
    test    rax, rax
    jz      .next
    mov     ebx, [r13 + rcx*8]          ;trans len
    mov     edx, [r13 + rcx*8 + 4]      ;trans off
    lea     rax, [rdx + rbx]
    cmp     rax, [mo_size]
    ja      .next
    lea     rax, [r12 + rdx]
    ret
.next:
    inc     rcx
    jmp     .loop
.none:
    xor     rax, rax
    ret

memeq:
    test    rdx, rdx
    jz      .yes
.l:
    mov     al, [rsi]
    cmp     al, [rdi]
    jne     .no
    inc     rsi
    inc     rdi
    dec     rdx
    jnz     .l
.yes:
    mov     rax, 1
    ret
.no:
    xor     rax, rax
    ret
