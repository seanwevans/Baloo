; src/locale.asm -- locale(1): show the settings of the locale, the locales that
; are installed, or the values in them.
; Usage: locale
;        locale -a | -m [-v]
;        locale [-ck] NAME...
;   -a  the names of all locales, -v with their descriptions
;   -m  the names of all character maps
;   -c  show the category before the value
;   -k  show the name of the value before it
; NAME is that of a category, such as LC_TIME, or of a value, such as mon or
; charmap. They are listed in include/localeitems.inc.
;
; Without operands, values in quotes are not set by themselves, but follow from
; LC_ALL or LANG. Baloo's utilities work the same in all locales.
;
; Locales are read from the directories in LOCPATH and from /usr/lib/locale, in
; the binary format of glibc:
;   LC_XXX          u32 magic, u32 count, count times u32 offset of a value
;   locale-archive  14 u32: magic, serial, then offset, used, size of the table
;                   of names, of the strings, of the locales and of the sums
;     name          u32 hash, u32 offset of the string, u32 offset of the locale
;     locale        u32 references, then 13 times u32 offset, u32 length

    %include "include/sysdefs.inc"

    %define PROG "locale"

    %include "include/util.inc"
    %include "include/slurp.inc"
    %include "include/longopts.inc"

    %define CATEGORIES 12
    %define SYS_GETDENTS64 217
    %define SYS_FSTAT 5
    %define O_DIRECTORY 0x10000
    %define ENOENT 2
    %define ST_SIZE 48
    %define ARCHIVE_MAGIC 0xDE020109
    %define MAX_NAMES 65536
    %define ARENA (1 << 24)
; kinds of values
    %define STRING 1                    ;a string
    %define STRINGS 2                   ;count strings, one after the other
    %define LIST 3                      ;strings up to an empty one
    %define BYTE 4
    %define BYTES 5                     ;numbers up to a 0
    %define WORD 6
    %define WORDS 7

; an entry: u8 kind, u8 first, u8 count, name, 0, value in the C locale, 0
    %macro  item 5
    db %2, %3, %4, %1, 0, %5, 0
    %endmacro
    %macro  category 1
    db 255, 0, 0, %1, 0, 0
    %endmacro

section .rodata
    optstring   db "ackmv", 0
    longnames   db "all-locales", 0, "a", "charmaps", 0, "m", "category-name", 0, "c"
    db "keyword-name", 0, "k", "verbose", 0, "v", 0
    s_all       db "LC_ALL", 0
    s_lang      db "LANG", 0
    s_language  db "LANGUAGE", 0
    s_posix     db "POSIX", 0
    s_c         db "C", 0
    s_locpath   db "LOCPATH", 0
    categories  db "LC_CTYPE", 0, "LC_NUMERIC", 0, "LC_TIME", 0, "LC_COLLATE", 0
    db "LC_MONETARY", 0, "LC_MESSAGES", 0, "LC_PAPER", 0, "LC_NAME", 0
    db "LC_ADDRESS", 0, "LC_TELEPHONE", 0, "LC_MEASUREMENT", 0
    db "LC_IDENTIFICATION", 0, 0
; the number of each in an archive, where 6 is LC_ALL
    numbers     db 0, 1, 2, 3, 4, 5, 7, 8, 9, 10, 11, 12
    messages    db "/SYS_LC_MESSAGES", 0
    default_dir db "/usr/lib/locale", 0
    archive     db "/usr/lib/locale/locale-archive", 0
    aliases     db "/usr/share/locale/locale.alias", 0
    charmaps    db "/usr/share/i18n/charmaps", 0
    one_file    db "/LC_IDENTIFICATION", 0
    m_cannot    db "locale: Cannot set ", 0
    m_default   db " to default locale: No such file or directory", 10, 0
    m_locpath   db 'warning: The LOCPATH variable is set to "', 0
    m_unknown   db 'locale: unknown name "', 0
    m_quote_nl  db '"', 10, 0
    m_locale    db "locale: ", 0
    m_dir       db " directory: /usr/lib/locale/", 0
    m_archive   db " archive: /usr/lib/locale/locale-archive", 0
    m_line      times 79 db "-"
    db 10, 0
; the first values of LC_IDENTIFICATION
    titles      db "    title", 0, "   source", 0, "  address", 0, "  contact", 0
    db "    email", 0, "telephone", 0, "      fax", 0, " language", 0
    db "territory", 0, " audience", 0, "application", 0, "abbreviation", 0
    db " revision", 0, "     date", 0, 0
    t_codeset   db "  codeset", 0
    m_bar       db " | ", 0
    zeros       dq 0, 0
items:
    %include "include/localeitems.inc"
    db 0

section .bss
    show_all    resb 1                  ;1 for -a, 2 for -m
    show_name   resb 1
    show_cat    resb 1
    verbose     resb 1
    failed      resb 1
    status      resb 1
    alignb 8
    archive_at  resq 1                  ;0 not opened, 1 not there
    data        resq CATEGORIES         ;the mapped values, 0 for the C locale
    data_len    resq CATEGORIES
    base        resq 1                  ;the one that is shown
    base_len    resq 1
    path        resb 8192
    wanted      resb 256                ;a name as it is in an archive
    names       resq 2 * MAX_NAMES      ;name, 0 or where it is in the archive
    name_count  resq 1
    arena       resq 1
    dents       resb 65536
    stat_buf    resb 144

section .text
global _start

_start:
    args_init
    mov     rdi, optstring
    mov     rsi, longnames
    mov     edx, 1
    mov     ecx, 1
    call    long_args
.options:
    mov     rdi, optstring
    call    getopt
    test    al, al
    jz      .parsed
    cmp     al, 'a'
    je      .all
    cmp     al, 'm'
    je      .maps
    cmp     al, 'c'
    je      .category_name
    cmp     al, 'k'
    je      .keyword
    cmp     al, 'v'
    jne     .usage
    mov     byte [verbose], 1
    jmp     .options
.all:
    mov     byte [show_all], 1
    jmp     .options
.maps:
    mov     byte [show_all], 2
    jmp     .options
.category_name:
    mov     byte [show_cat], 1
    jmp     .options
.keyword:
    mov     byte [show_name], 1
    jmp     .options

.parsed:
    cmp     byte [show_all], 1
    je      list_locales
    ja      list_maps
    call    load_all
    call    next_arg
    test    rax, rax
    jnz     .operand
    mov     al, [show_cat]
    or      al, [show_name]
    jz      settings
    finish  0
.operand:
    mov     rdi, rax
    call    show
    cmp     byte [status], 0
    jne     .shown
    call    next_arg
    test    rax, rax
    jnz     .operand
.shown:
    movzx   edi, byte [status]
    jmp     finish_rdi
.usage:
    usage   1, "locale [-a | -m] [-v] | locale [-ck] [NAME...]"

; settings: what the variables say. rbx = name, r12 = value of LC_ALL, r13 =
; value of LANG, 0 when not set
settings:
    mov     rdi, s_all
    call    value_of
    mov     r12, rax
    mov     rdi, s_lang
    call    value_of
    mov     r13, rax
    mov     rbx, s_lang
    call    plain
    mov     rbx, s_language
    mov     rdi, rbx
    call    value_of
    call    plain
    mov     rbx, categories
.category:
    mov     rsi, r12
    test    r12, r12
    jnz     .implied
    mov     rdi, rbx
    call    value_of
    test    rax, rax
    jnz     .own
    mov     rsi, r13
    test    r13, r13
    jnz     .implied
    mov     rsi, s_posix
.implied:
    push    rsi
    call    name
    mov     al, '"'
    call    out_byte
    pop     rsi
    call    out_str
    mov     al, '"'
    call    out_byte
    mov     al, 10
    call    out_byte
    jmp     .next
.own:
    call    plain
.next:
    inc     rbx
    cmp     byte [rbx - 1], 0
    jne     .next
    cmp     byte [rbx], 0
    jne     .category
    mov     rbx, s_all
    mov     rax, r12
    call    plain
    finish  0

; name: print the name rbx and "="
name:
    mov     rsi, rbx
    call    out_str
    mov     al, '='
    jmp     out_byte

; plain: print a line with the name rbx and the value rax
plain:
    push    rax
    call    name
    pop     rsi
    test    rsi, rsi
    jz      .end
    call    out_str
.end:
    mov     al, 10
    jmp     out_byte

; value_of: the environment variable rdi -> rax, 0 when unset or empty
value_of:
    mov     rdx, [opt_envp]
.next:
    mov     rsi, [rdx]
    add     rdx, 8
    test    rsi, rsi
    jz      .none
    xor     ecx, ecx
.char:
    mov     al, [rdi + rcx]
    test    al, al
    jz      .end
    cmp     al, [rsi + rcx]
    jne     .next
    inc     ecx
    jmp     .char
.end:
    cmp     byte [rsi + rcx], '='
    jne     .next
    lea     rax, [rsi + rcx + 1]
    cmp     byte [rax], 0
    jne     .out
.none:
    xor     eax, eax
.out:
    ret

; ------------------------------------------------------------- finding locales

; load_all: map the values of all categories
load_all:
    push    rbx
    push    r12
    push    r13
    xor     ebx, ebx
    mov     r12, categories
.next:
    mov     rdi, s_all
    call    value_of
    test    rax, rax
    jnz     .load
    mov     rdi, r12
    call    value_of
    test    rax, rax
    jnz     .load
    mov     rdi, s_lang
    call    value_of
    test    rax, rax
    jz      .loaded
.load:
    mov     rdi, rax
    mov     esi, ebx
    mov     rdx, r12
    call    load
    jnc     .loaded
    mov     byte [failed], 1
    test    ebx, ebx
    jz      .warn
    cmp     ebx, 5
    jne     .loaded
.warn:
    mov     rdi, r12
    call    cannot
.loaded:
    inc     r12
    cmp     byte [r12 - 1], 0
    jne     .loaded
    inc     ebx
    cmp     ebx, CATEGORIES
    jne     .next
    cmp     byte [failed], 0
    je      .out
    mov     rdi, s_all                  ;then only these two are used
    call    cannot
    mov     rdi, s_locpath
    call    value_of
    test    rax, rax
    jz      .no_path
    push    rax
    mov     rsi, m_locpath
    call    err_str
    pop     rsi
    call    err_str
    mov     rsi, m_quote_nl
    call    err_str
.no_path:
    xor     ebx, ebx
.clear:
    test    ebx, ebx
    jz      .kept
    cmp     ebx, 5
    je      .kept
    mov     qword [data + rbx*8], 0
.kept:
    inc     ebx
    cmp     ebx, CATEGORIES
    jne     .clear
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret

cannot:
    push    rdi
    mov     rsi, m_cannot
    call    err_str
    pop     rsi
    call    err_str
    mov     rsi, m_default
    jmp     err_str

; load: map category esi with the name rdx of locale rdi. CF set if there is none
load:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    mov     r12, rdi
    mov     ebx, esi
    mov     r13, rdx
    mov     rsi, s_c
    call    streq
    je      .good
    mov     rdi, r12
    mov     rsi, s_posix
    call    streq
    je      .good
    mov     rdi, r12
.slash:                                 ;a name, not a path
    cmp     byte [rdi], '/'
    je      .none
    inc     rdi
    cmp     byte [rdi - 1], 0
    jne     .slash
    mov     rdi, r12
    call    from_alias
    mov     r12, rax
    mov     rdi, rax
    call    normalize
    mov     rdi, s_locpath
    call    value_of
    mov     r14, rax
    test    rax, rax
    jz      .archive
.dir:                                   ;each directory in LOCPATH
    mov     rdi, path
    mov     rsi, r14
.copy:
    mov     al, [rsi]
    test    al, al
    jz      .copied
    cmp     al, ':'
    je      .copied
    cmp     rdi, path + 4096
    jae     .none
    movsb
    jmp     .copy
.copied:
    mov     r14, rsi
    call    try_dir
    jnc     .mapped
    cmp     byte [r14], 0
    je      .default
    inc     r14
    jmp     .dir
.archive:
    call    open_archive
    jc      .default
    mov     rdi, wanted
    call    in_archive
    jnc     .record
    mov     rdi, r12
    call    in_archive
    jc      .default
.record:
    movzx   ecx, byte [numbers + rbx]
    mov     edx, [rax + rcx*8 + 4]
    mov     eax, [rax + rcx*8 + 8]
    add     rdx, [archive_at]
    mov     [data + rbx*8], rdx
    mov     [data_len + rbx*8], rax
    jmp     .good
.default:
    mov     rdi, path
    mov     rsi, default_dir
    call    append
    call    try_dir
    jc      .out
.mapped:
    mov     [data + rbx*8], rax
    mov     [data_len + rbx*8], rdx
.good:
    clc
    jmp     .out
.none:
    stc
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; append: the string rsi to rdi, which is moved to the new end
append:
    mov     al, [rsi]
    mov     [rdi], al
    test    al, al
    jz      .out
    inc     rsi
    inc     rdi
    cmp     rdi, path + 8190
    jb      append
.out:
    ret

; try_dir: map the file of category ebx, with the name r13, of locale r12 or
; [wanted] in the directory that ends at rdi in [path]. CF set if there is none.
try_dir:
    push    r15
    mov     r15, rdi
    mov     rdx, r12
    call    .try
    jnc     .out
    mov     rdx, wanted
    call    .try
.out:
    pop     r15
    ret
.try:
    mov     rdi, r15
    mov     al, '/'
    stosb
    mov     rsi, rdx
    call    append
    mov     al, '/'
    stosb
    mov     rsi, r13
    call    append
    cmp     ebx, 5
    jne     map_path
    mov     rsi, messages
    call    append
map_path:
    mov     rdi, path
; map_file: the file rdi -> rax, rdx = length. CF set if that fails
map_file:
    push    rbx
    mov     esi, O_RDONLY
    xor     edx, edx
    mov     eax, SYS_OPEN
    syscall
    test    rax, rax
    js      .failed
    mov     ebx, eax
    mov     edi, eax
    mov     rsi, stat_buf
    mov     eax, SYS_FSTAT
    syscall
    test    rax, rax
    js      .close
    xor     edi, edi
    mov     rsi, [stat_buf + ST_SIZE]
    mov     edx, 1                      ;PROT_READ
    mov     r10d, 2                     ;MAP_PRIVATE
    mov     r8d, ebx
    xor     r9d, r9d
    mov     eax, SYS_MMAP
    syscall
.close:
    push    rax
    mov     edi, ebx
    mov     eax, SYS_CLOSE
    syscall
    pop     rax
    mov     rdx, [stat_buf + ST_SIZE]
    cmp     rax, -4096
    ja      .failed
    pop     rbx
    clc
    ret
.failed:
    pop     rbx
    stc
    ret

; open_archive: CF set if there is none
open_archive:
    mov     rax, [archive_at]
    cmp     rax, 1
    ja      .good
    je      .none
    mov     qword [archive_at], 1
    mov     rdi, archive
    call    map_file
    jc      .none
    cmp     rdx, 56
    jb      .none
    cmp     dword [rax], ARCHIVE_MAGIC
    jne     .none
    mov     [archive_at], rax
.good:
    clc
    ret
.none:
    stc
    ret

; in_archive: rax = the record of the locale rdi, CF set if there is none
in_archive:
    mov     r8, [archive_at]
    mov     r9d, [r8 + 8]
    add     r9, r8
    mov     r10d, [r8 + 16]
.next:
    dec     r10d
    js      .none
    mov     eax, [r9 + 8]
    mov     esi, [r9 + 4]
    add     r9, 12
    test    eax, eax
    jz      .next
    add     rsi, r8
    push    rdi
    push    rax
    call    streq
    pop     rax
    pop     rdi
    jne     .next
    add     rax, r8
    clc
    ret
.none:
    stc
    ret

; normalize: the name rdi to [wanted], with only small letters and digits after
; the "." and "iso" before a codeset that is just a number
normalize:
    mov     rsi, wanted
    lea     r8, [rsi + 250]
.next:
    mov     al, [rdi]
    cmp     rsi, r8
    jae     .end
    mov     [rsi], al
    test    al, al
    jz      .out
    inc     rsi
    inc     rdi
    cmp     al, '.'
    jne     .next
    mov     rdx, rdi
.digits:
    mov     al, [rdx]
    inc     rdx
    test    al, al
    jz      .number
    cmp     al, '@'
    je      .number
    or      al, 0x20
    sub     al, 'a'
    cmp     al, 26
    jae     .digits
    jmp     .codeset
.number:
    mov     dword [rsi], "iso"
    add     rsi, 3
.codeset:
    mov     al, [rdi]
    test    al, al
    jz      .end
    cmp     al, '@'
    je      .next
    inc     rdi
    mov     cl, al
    sub     cl, '0'
    cmp     cl, 10
    jb      .store
    or      al, 0x20
    mov     cl, al
    sub     cl, 'a'
    cmp     cl, 26
    jae     .codeset
.store:
    mov     [rsi], al
    inc     rsi
    cmp     rsi, r8
    jb      .codeset
.end:
    mov     byte [rsi], 0
.out:
    ret

; from_alias: rax = what the locale rdi is an alias for, or rdi
from_alias:
    push    rbx
    push    r12
    mov     r12, rdi
    call    read_aliases
    jc      .none
.line:
    call    next_alias
    jc      .none
    push    rsi
    mov     rsi, r12
    call    streq
    pop     rsi
    jne     .line
    mov     rax, rsi
    jmp     .out
.none:
    mov     rax, r12
.out:
    pop     r12
    pop     rbx
    ret

; read_aliases: rbx = the text of the file, CF set if there is none
read_aliases:
    mov     rdi, aliases
    mov     esi, O_RDONLY
    xor     edx, edx
    mov     eax, SYS_OPEN
    syscall
    test    rax, rax
    js      .none
    push    rax
    mov     qword [slurp_ptr], 0
    mov     rdi, rax
    call    slurp
    mov     byte [rax + rdx], 0
    mov     rbx, rax
    pop     rdi
    mov     eax, SYS_CLOSE
    syscall
    clc
    ret
.none:
    stc
    ret

; next_alias: the next line at rbx: rdi = name, rsi = value. CF set at the end
next_alias:
    call    .blanks
    mov     al, [rbx]
    test    al, al
    jz      .end
    cmp     al, 10
    je      .skip
    cmp     al, '#'
    je      .skip
    mov     rdi, rbx
    call    .field
    jc      .skip
    call    .blanks
    cmp     byte [rbx], 10
    je      .skip
    mov     rsi, rbx
    call    .field
    clc
    ret
.skip:
    mov     al, [rbx]
    test    al, al
    jz      .end
    inc     rbx
    cmp     al, 10
    jne     .skip
    jmp     next_alias
.end:
    stc
    ret
.blanks:
    cmp     byte [rbx], ' '
    je      .blank
    cmp     byte [rbx], 9
    jne     .blanks_done
.blank:
    inc     rbx
    jmp     .blanks
.blanks_done:
    ret
.field:                                 ;end the field at rbx. CF set at a line end
    mov     al, [rbx]
    cmp     al, ' '
    ja      .more
    cmp     al, 10
    je      .last
    test    al, al
    jz      .at_end
    mov     byte [rbx], 0
    inc     rbx
    clc
    ret
.last:
    mov     byte [rbx], 0
    inc     rbx
.at_end:
    stc
    ret
.more:
    inc     rbx
    jmp     .field

; -------------------------------------------------------------------- values

; show: the category or value rdi. rbx = the entry, r12 = the name that is
; wanted, r13 = the number of the category, r14 = its entry
show:
    push    rbx
    push    r12
    push    r13
    push    r14
    mov     r12, rdi
    mov     rbx, items
    mov     r13, -1
.next:
    cmp     byte [rbx], 0
    je      .unknown
    cmp     byte [rbx], 255
    jne     .compare
    mov     r14, rbx
    inc     r13
.compare:
    lea     rdi, [rbx + 3]
    mov     rsi, r12
    call    streq
    je      .found
    call    next_item
    jmp     .next
.found:
    mov     rax, [data + r13*8]
    mov     [base], rax
    mov     rax, [data_len + r13*8]
    mov     [base_len], rax
    cmp     byte [show_cat], 0
    je      .values
    lea     rsi, [r14 + 3]
    call    out_str
    mov     al, 10
    call    out_byte
.values:
    cmp     rbx, r14
    je      .category
    call    value
    jmp     .out
.category:
    call    next_item
    cmp     byte [rbx], 0
    je      .out
    cmp     byte [rbx], 255
    je      .out
    call    value
    jmp     .category
.unknown:
    mov     byte [status], 1
    mov     rsi, m_unknown
    call    err_str
    mov     rsi, r12
    call    err_str
    mov     rsi, m_quote_nl
    call    err_str
.out:
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; next_item: rbx to the next entry
next_item:
    add     rbx, 3
    mov     ecx, 2
.next:
    inc     rbx
    cmp     byte [rbx - 1], 0
    jne     .next
    dec     ecx
    jnz     .next
    ret

; quote: a " if there is -k
quote:
    cmp     byte [show_name], 0
    je      .out
    mov     al, '"'
    jmp     out_byte
.out:
    ret

; value: print that of the entry rbx
value:
    push    r12
    push    r13
    lea     rsi, [rbx + 3]
    mov     r12, rsi
.name:
    inc     r12
    cmp     byte [r12 - 1], 0
    jne     .name
    cmp     byte [show_name], 0
    je      .unnamed
    call    out_str
    mov     al, '='
    call    out_byte
.unnamed:
    cmp     qword [base], 0
    jne     .compiled
.char:                                  ;of the C locale: as it is with -k
    mov     al, [r12]
    inc     r12
    test    al, al
    jz      .end
    cmp     al, '"'
    jne     .write
    call    quote
    jmp     .char
.write:
    call    out_byte
    jmp     .char

.compiled:
    movzx   edi, byte [rbx + 1]
    movzx   r13d, byte [rbx + 2]
    call    string
    mov     r12, rax
    movzx   eax, byte [rbx]
    cmp     al, STRING
    je      .string
    cmp     al, STRINGS
    je      .strings
    cmp     al, LIST
    je      .list
    cmp     al, BYTE
    je      .byte
    cmp     al, BYTES
    je      .bytes
.word:
    mov     eax, [r12]
    add     r12, 4
    call    out_uint
    dec     r13d
    jz      .end
    mov     al, ';'
    call    out_byte
    jmp     .word
.string:
    call    quote
    mov     rsi, r12
    call    text
    call    quote
    jmp     .end
.strings:
    call    quote
    movzx   r12d, byte [rbx + 1]
    jmp     .one
.more:
    mov     al, ';'
    call    out_byte
.one:
    mov     edi, r12d
    call    string
    mov     rsi, rax
    call    text
    inc     r12d
    dec     r13d
    jnz     .more
    call    quote
    jmp     .end
.list:
    movzx   edi, byte [rbx + 1]         ;it ends where the next string begins
    inc     edi
    call    string
    mov     r13, rax
    cmp     byte [r12], 0
    je      .end
    call    list_text
    jmp     .end
.byte:
    call    number
    jmp     .end
.bytes:
    cmp     byte [r12], 0
    je      .no_bytes
.next_byte:
    call    number
    inc     r12
    cmp     byte [r12], 0
    je      .end
    mov     al, ';'
    call    out_byte
    jmp     .next_byte
.no_bytes:
    call    number.none
.end:
    mov     al, 10
    call    out_byte
    pop     r13
    pop     r12
    ret

; list_text: the strings at r12, up to an empty one or r13
list_text:
    call    quote
    mov     rsi, r12
    call    text
    call    quote
.skip:
    inc     r12
    cmp     byte [r12 - 1], 0
    jne     .skip
    cmp     r12, r13
    je      .out
    cmp     byte [r12], 0
    je      .out
    mov     al, ';'
    call    out_byte
    jmp     list_text
.out:
    ret

; number: the byte at r12, where 127 and 255 mean that there is none
number:
    movzx   eax, byte [r12]
    cmp     al, 127
    je      .none
    cmp     al, 255
    jne     out_uint
.none:
    mov     al, '-'
    call    out_byte
    mov     al, '1'
    jmp     out_byte

; string: rax = string edi of the category at [base]
string:
    mov     rdx, [base]
    cmp     edi, [rdx + 4]
    jae     .none
    mov     eax, [rdx + rdi*4 + 8]
    cmp     rax, [base_len]
    jae     .none
    add     rax, rdx
    ret
.none:
    mov     rax, zeros
    ret

; text: print the string rsi, with a "\" before some characters if there is -k
text:
    push    rbx
    mov     rbx, rsi
.next:
    mov     al, [rbx]
    inc     rbx
    test    al, al
    jz      .out
    cmp     byte [show_name], 0
    je      .write
    cmp     al, '"'
    je      .escape
    cmp     al, '\'
    jne     .write
.escape:
    push    rax
    mov     al, '\'
    call    out_byte
    pop     rax
.write:
    call    out_byte
    jmp     .next
.out:
    pop     rbx
    ret

; --------------------------------------------------------------------- lists

; add_name: keep the string rsi, with rdx beside it, unless it is there already
add_name:
    mov     rdi, [arena]
    test    rdi, rdi
    jnz     .copy
    push    rsi
    push    rdx
    mov     edi, ARENA
    call    xalloc
    mov     [arena], rax
    mov     rdi, rax
    pop     rdx
    pop     rsi
.copy:
    mov     r8, rdi
.char:
    lodsb
    stosb
    test    al, al
    jnz     .char
    mov     rcx, [name_count]           ;insert it where it belongs
.compare:
    test    rcx, rcx
    jz      .insert
    mov     r9, rcx
    shl     r9, 4
    mov     rsi, [names + r9 - 16]
    mov     r10, r8
.letter:
    mov     al, [r10]
    cmp     al, [rsi]
    jne     .differ
    test    al, al
    jz      .out
    inc     r10
    inc     rsi
    jmp     .letter
.differ:
    ja      .insert
    dec     rcx
    jmp     .compare
.insert:
    mov     rax, [name_count]
    cmp     rax, MAX_NAMES
    jae     .out
    mov     [arena], rdi
    inc     qword [name_count]
.move:
    mov     r9, rax
    shl     r9, 4
    cmp     rax, rcx
    je      .place
    movups  xmm0, [names + r9 - 16]
    movups  [names + r9], xmm0
    dec     rax
    jmp     .move
.place:
    mov     [names + r9], r8
    mov     [names + r9 + 8], rdx
.out:
    ret

; each_entry: call r12 with rsi = name, for all of the directory rdi
each_entry:
    push    rbx
    push    r13
    push    r14
    mov     esi, O_RDONLY | O_DIRECTORY
    xor     edx, edx
    mov     eax, SYS_OPEN
    syscall
    test    rax, rax
    js      .out
    mov     ebx, eax
.read:
    mov     edi, ebx
    mov     rsi, dents
    mov     edx, 65536
    mov     eax, SYS_GETDENTS64
    syscall
    test    rax, rax
    jle     .close
    mov     r13, dents
    lea     r14, [r13 + rax]
.entry:
    lea     rsi, [r13 + 19]
    cmp     byte [rsi], '.'
    je      .next
    call    r12
.next:
    movzx   eax, word [r13 + 16]
    add     r13, rax
    cmp     r13, r14
    jb      .entry
    jmp     .read
.close:
    mov     edi, ebx
    mov     eax, SYS_CLOSE
    syscall
.out:
    pop     r14
    pop     r13
    pop     rbx
    ret

list_maps:
    mov     r12, .map
    mov     rdi, charmaps
    call    each_entry
    jmp     print_names
.map:                                   ;without a ".gz"
    mov     rdi, rsi
.end:
    inc     rdi
    cmp     byte [rdi - 1], 0
    jne     .end
    sub     rdi, 4
    cmp     rdi, rsi
    jbe     .add
    cmp     dword [rdi], ".gz"
    jne     .add
    mov     byte [rdi], 0
.add:
    xor     edx, edx
    jmp     add_name

list_locales:
    call    open_archive
    jc      .dirs
    mov     rbx, [archive_at]
    mov     r12d, [rbx + 8]
    add     r12, rbx
    mov     r13d, [rbx + 16]
.archived:
    dec     r13d
    js      .dirs
    mov     edx, [r12 + 8]
    mov     esi, [r12 + 4]
    add     r12, 12
    test    edx, edx
    jz      .archived
    add     rdx, rbx
    add     rsi, rbx
    call    add_name
    jmp     .archived
.dirs:
    mov     r12, .dir
    mov     rdi, default_dir
    call    each_entry
    call    read_aliases
    jc      .aliased
.alias:                                 ;those for a locale that is there
    call    next_alias
    jc      .aliased
    mov     r12, rdi
    xor     r13d, r13d
.known:
    cmp     r13, [name_count]
    je      .alias
    mov     rax, r13
    shl     rax, 4
    inc     r13
    cmp     qword [names + rax + 8], 1  ;not another alias
    je      .known
    mov     rdi, [names + rax]
    push    rsi
    call    streq
    pop     rsi
    jne     .known
    mov     rsi, r12
    mov     edx, 1
    call    add_name
    jmp     .alias
.aliased:
    cmp     byte [verbose], 0
    jne     describe
    mov     rsi, s_c
    mov     edx, 1
    call    add_name
    mov     rsi, s_posix
    mov     edx, 1
    call    add_name
    jmp     print_names
.dir:                                   ;is there a locale in it?
    push    rsi
    mov     rdi, path
    push    rsi
    mov     rsi, default_dir
    call    append
    mov     al, '/'
    stosb
    pop     rsi
    call    append
    mov     rsi, one_file
    call    append
    mov     rdi, path
    mov     rsi, stat_buf
    mov     eax, SYS_STAT
    syscall
    pop     rsi
    test    rax, rax
    js      .not_one
    xor     edx, edx
    jmp     add_name
.not_one:
    ret

print_names:
    xor     ebx, ebx
.next:
    cmp     rbx, [name_count]
    je      .done
    mov     rax, rbx
    shl     rax, 4
    inc     rbx
    mov     rsi, [names + rax]
    call    out_str
    mov     al, 10
    call    out_byte
    jmp     .next
.done:
    finish  0

; describe: all locales with what LC_IDENTIFICATION says. rbx = place in names,
; r12 = name, r13 = its record in the archive or 0
describe:
    xor     ebx, ebx
.next:
    cmp     rbx, [name_count]
    je      .done
    mov     rax, rbx
    shl     rax, 4
    inc     rbx
    mov     r12, [names + rax]
    mov     r13, [names + rax + 8]
    cmp     r13, 1
    je      .next
    cmp     byte [.printed], 0
    je      .first
    mov     al, 10
    call    out_byte
.first:
    mov     byte [.printed], 1
    mov     rsi, m_locale
    call    out_str
    mov     r14d, 15                    ;just as much of the name
    mov     r15, r12
.name:
    mov     al, [r15]
    inc     r15
    test    al, al
    jnz     .char
    dec     r15
    mov     al, ' '
.char:
    call    out_byte
    dec     r14d
    jnz     .name
    mov     rsi, m_archive
    test    r13, r13
    jnz     .where
    mov     rsi, m_dir
    call    out_str
    mov     rsi, r12
.where:
    call    out_str
    mov     al, 10
    call    out_byte
    mov     rsi, m_line
    call    out_str

    mov     edi, 11
    call    .open
    jc      .next
    xor     r14d, r14d
    mov     r15, titles
.title:
    mov     edi, r14d
    call    .line
    inc     r14d
.skip:
    inc     r15
    cmp     byte [r15 - 1], 0
    jne     .skip
    cmp     byte [r15], 0
    jne     .title
    xor     edi, edi
    call    .open
    jc      .next
    mov     edi, 14
    mov     r15, t_codeset
    call    .line
    jmp     .next
.done:
    finish  0
.line:                                  ;value edi with the title r15
    call    string
    cmp     byte [rax], 0
    je      .out
    push    rax
    mov     rsi, r15
    call    out_str
    mov     rsi, m_bar
    call    out_str
    pop     rsi
    call    out_str
    mov     al, 10
    call    out_byte
.out:
    ret
.open:                                  ;category edi as [base]
    movzx   ecx, byte [numbers + rdi]
    test    r13, r13
    jz      .file
    mov     eax, [r13 + rcx*8 + 4]
    mov     edx, [r13 + rcx*8 + 8]
    add     rax, [archive_at]
.opened:
    mov     [base], rax
    mov     [base_len], rdx
    clc
    ret
.file:
    push    rdi
    mov     rdi, path
    mov     rsi, default_dir
    call    append
    mov     al, '/'
    stosb
    mov     rsi, r12
    call    append
    pop     rax
    mov     rsi, one_file
    test    eax, eax
    jnz     .path
    mov     al, '/'
    stosb
    mov     rsi, categories
.path:
    call    append
    call    map_path
    jnc     .opened
    ret

section .bss
describe.printed: resb 1
