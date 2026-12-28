; src/gettext.asm -- gettext(1): translate a text with a message catalog.
; Usage: gettext [-eEn] [-c CONTEXT] [-d DOMAIN] [DOMAIN] MSGID
;        gettext [-eEn] [-c CONTEXT] [-d DOMAIN] -s [MSGID...]
;   -c  the context of the text, when it needs one
;   -d  the message catalog, instead of $TEXTDOMAIN, or "messages"
;   -e  replace \n and the like in MSGID
;   -E  does nothing
;   -s  do as echo does: translate all of them, and print a newline at the end
;   -n  without that newline
;
; Prints MSGID itself when there is no translation. include/catalog.inc says
; which catalogs are used.

    %include "include/sysdefs.inc"

    %define PROG "gettext"

    %include "include/util.inc"
    %include "include/slurp.inc"
    %include "include/longopts.inc"
    %include "include/catalog.inc"

section .bss
    domain      resq 1
    context     resq 1
    expand      resb 1
    like_echo   resb 1
    no_newline  resb 1

section .rodata
    optstring   db "c:d:eEns", 0
    longnames   db "context", 0, "c", "domain", 0, "d", 0
    s_TEXTDOMAIN db "TEXTDOMAIN=", 0
    s_messages  db "messages", 0

section .text
global _start

_start:
    args_init
    mov     rdi, optstring
    mov     rsi, longnames
    mov     edx, 1
    mov     ecx, 1
    call    long_args
.option:
    mov     rdi, optstring
    call    getopt
    test    al, al
    jz      .parsed
    cmp     al, 'c'
    je      .context
    cmp     al, 'd'
    je      .domain
    cmp     al, 'e'
    je      .expand
    cmp     al, 'E'
    je      .option
    cmp     al, 'n'
    je      .no_newline
    cmp     al, 's'
    je      .like_echo
.usage:
    usage   1, "gettext [-eEn] [-c CONTEXT] [-d DOMAIN] [DOMAIN] MSGID | -s [MSGID...]"
.context:
    mov     rax, [opt_arg]
    mov     [context], rax
    jmp     .option
.domain:
    mov     rax, [opt_arg]
    mov     [domain], rax
    jmp     .option
.expand:
    mov     byte [expand], 1
    jmp     .option
.no_newline:
    mov     byte [no_newline], 1
    jmp     .option
.like_echo:
    mov     byte [like_echo], 1
    jmp     .option

.parsed:
    call    next_arg
    mov     rbx, rax
    cmp     byte [like_echo], 0
    jne     .find
    test    rbx, rbx
    jz      .usage
    call    next_arg
    test    rax, rax
    jz      .find
    mov     [domain], rbx
    mov     rbx, rax
    call    next_arg
    test    rax, rax
    jnz     .usage
.find:
    mov     rdi, [domain]
    test    rdi, rdi
    jnz     .open
    mov     rdi, s_TEXTDOMAIN
    call    cat_variable
    mov     rdi, s_messages
    cmovnz  rdi, rax
.open:
    call    catalog_open
.next:
    test    rbx, rbx
    jz      .end
    call    translate
    cmp     byte [like_echo], 0
    je      .done
    call    next_arg
    mov     rbx, rax
    test    rax, rax
    jz      .end
    mov     al, ' '
    call    out_byte
    jmp     .next
.end:
    cmp     byte [no_newline], 0
    jne     .done
    mov     al, 10
    call    out_byte
.done:
    finish  0

; translate: print the text rbx in the language of the user
translate:
    cmp     byte [expand], 0
    je      .find
    mov     rdi, rbx
    mov     esi, 1
    call    expand_escapes
    jnc     .find
    mov     byte [no_newline], 1
.find:
    cmp     byte [rbx], 0               ;that would be the header
    je      .out
    mov     rdi, rbx
    mov     rsi, [context]
    xor     ecx, ecx
    call    catalog_find
    test    rax, rax
    jz      .untranslated
    mov     rsi, rax
    jmp     out_buf
.untranslated:
    mov     rsi, rbx
    jmp     out_str
.out:
    ret
