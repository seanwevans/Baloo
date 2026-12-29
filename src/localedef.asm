; src/localedef.asm -- localedef(1): compile a locale.
; Usage: localedef [-cv] [-i FILE] [-f CHARMAP] [OPTION...] NAME
;   -i FILE     the source, not standard input
;   -f CHARMAP  the character map; plain ASCII without this
;   -c          write the files even after errors
;   -v          say more, such as which fields are missing
;   --quiet     do not print warnings, --no-warnings=ascii,intcurrsym only not
;               these
;   --prefix=DIR  put DIR in front of the directory for locales
; -u, -A, --posix, --no-archive and --no-hard-links are accepted, but change
; nothing.
;
; A NAME with a slash is the directory for the files. Any other is a directory
; in /usr/lib/locale. Files with sources and character maps are also looked for
; in the directories of I18NPATH and in /usr/share/i18n.
;
; What it writes are the files that the GNU C library reads, version 2.39, one
; for each category. Everything is little endian, and there is no archive.
;
; Exit status is 0 when it worked, 1 when there were warnings, and 4 when there
; were errors, so that nothing was written unless there was -c.
;
; This file has the simple categories. LC_CTYPE is in localectype.inc, LC_COLLATE
; in localecoll.inc, and what reads the sources in localelex.inc.

    %include "include/sysdefs.inc"

    %define PROG "localedef"

    %include "include/util.inc"
    %include "include/slurp.inc"
    %include "include/permute.inc"
    %include "include/longopts.inc"
    %include "include/regex.inc"
    %include "include/isocodes.inc"
    %include "include/gunzip.inc"
    %include "include/msort.inc"
    %include "include/localelex.inc"

; a source file
    %define SF_TEXT 0
    %define SF_LEN 8
    %define SF_NAME 16
    %define SF_TRANSLIT 24              ;-1 while that is not known
    %define SF_ORDER 32                 ;1 when LC_COLLATE was read
    %define SF_SIZE 40

    %include "include/localectype.inc"
    %include "include/localecoll.inc"

    %define USAGE "localedef [-cv] [-i FILE] [-f CHARMAP] NAME"

; what a field is, in a source
    %define T_TEXT 0                    ;a string
    %define T_CHAR 1                    ;one with a single character
    %define T_INT 2                     ;a number or -1
    %define T_COUNT 3                   ;a number above 0
    %define T_GROUPS 4
    %define T_LIST 5                    ;strings
    %define T_ERA 6
    %define T_WEEK 7
    %define T_CATEGORY 8
    %define T_RATE 9
    %define T_ANY 10                    ;a string, or a number as one

; what to say when it is not there
    %define M_NONE 0
    %define M_MORE 1                    ;a warning with -v
    %define M_WARN 2
    %define M_ERROR 3

; and what to take then
    %define D_EMPTY 0
    %define D_TEXT 1                    ;this text, or list of them
    %define D_WIDE 2                    ;this, also as numbers
    %define D_NUM 3
    %define D_FIELD 4                   ;what another field has

; field NAME, TYPE, MISSING, DEFAULT, VALUE, MIN, MAX, COUNT
    %assign slot_next 0
    %macro field 3-8 D_EMPTY, 0, 0, 0, 1
    %deftok %%id %1
    %assign %[s_%[%%id]] slot_next
    dq      %%name, %5
    dd      %6, %7
    dw      slot_next, %8
    db      %2, %3, %4, 0
    %assign slot_next slot_next + %8
    [section .rodata.names]
%%name:
    db      %1, 0
    __SECT__
    %endmacro

    %define FI_NAME 0
    %define FI_VALUE 8
    %define FI_MIN 16
    %define FI_MAX 20
    %define FI_SLOT 24
    %define FI_COUNT 26
    %define FI_TYPE 28
    %define FI_MISS 29
    %define FI_DEFAULT 30
    %define FI_SIZE 32

; the value of a field
    %define V_SET 0
    %define V_NUM 8
    %define V_STR 16
    %define V_WIDE 24
    %define V_SIZE 32
    %define V_MAX 400

; steps for the output: step, first field and how many
    %define O_END 0
    %define O_STR 1
    %define O_WIDE 2
    %define O_BYTE 3
    %define O_NUM 4
    %define O_RAW 5
    %define O_OPEN 6                    ;pieces with one offset begin, and end
    %define O_CLOSE 7
    %define O_SET 8                     ;the name of the character set
    %define O_CALL 9                    ;a routine

    %macro outs 1-3 0, 1
    db      %1, 0
    dw      %3
    dd      %2
    %endmacro

; category NAME, NUMBER, MAGIC, ELEMENTS: name_fields and name_out have the rest,
; name_done is a routine for when all is read
    %macro category 4
    dq      %1_fields, %1_out, %1_done, %1_name
    dd      %2, %3, %4, kw_LC_CTYPE + %2
    %endmacro
    %define CA_FIELDS 0
    %define CA_OUT 8
    %define CA_DONE 16
    %define CA_NAME 24
    %define CA_NUMBER 32
    %define CA_MAGIC 36
    %define CA_COUNT 40
    %define CA_WORD 44
    %define CA_SIZE 48

section .rodata
    optstring   db "ci:f:u:A:v1236:7:5:89", 0
long_names:
    db "force", 0, "c", "inputfile", 0, "i", "charmap", 0, "f", "repertoire-map", 0, "u"
    db "alias-file", 0, "A", "verbose", 0, "v", "quiet", 0, "1", "posix", 0, "2"
    db "no-archive", 0, "3", "prefix", 0, "5", "no-warnings", 0, "6", "warnings", 0, "7"
    db "no-hard-links", 0, "8", "little-endian", 0, "9", 0

    word_ascii  db "ascii", 0
    word_money  db "intcurrsym", 0
    std_input   db "/dev/stdin", 0
    src_dir     db "/usr/share/i18n/locales/", 0
    src_sub     db "/locales/", 0
    out_dir     db "/usr/lib/locale/", 0
    empty_text  dd 0
    not_defined db ": this field is not defined", 10, 0
    out_of      db ": this value is not in its range", 10, 0
    no_section  db "there is no definition of ", 0
    no_file     db "nothing was written because of errors", 0
    base_name_m db "/SYS_LC_MESSAGES", 0

identification_name:
    db "LC_IDENTIFICATION", 0
ctype_name:
    db "LC_CTYPE", 0
collate_name:
    db "LC_COLLATE", 0
numeric_name:
    db "LC_NUMERIC", 0
time_name:
    db "LC_TIME", 0
monetary_name:
    db "LC_MONETARY", 0
messages_name:
    db "LC_MESSAGES", 0
paper_name:
    db "LC_PAPER", 0
name_name:
    db "LC_NAME", 0
address_name:
    db "LC_ADDRESS", 0
telephone_name:
    db "LC_TELEPHONE", 0
measurement_name:
    db "LC_MEASUREMENT", 0

    align 8
categories:
    category messages, 5, 0x20031110, 5
    category monetary, 4, 0x20031111, 46
    category numeric, 1, 0x20031114, 6
    category time, 2, 0x20031117, 159
    category paper, 7, 0x20031112, 3
    category name, 8, 0x2003111D, 7
    category address, 9, 0x2003111C, 13
    category telephone, 10, 0x2003111F, 5
    category measurement, 11, 0x2003111E, 2
    category identification, 12, 0x20031119, 16
categories_end:

messages_fields:
    field "yesexpr", T_TEXT, M_ERROR, D_TEXT, .yes
    field "noexpr", T_TEXT, M_ERROR, D_TEXT, .no
    field "yesstr", T_TEXT, M_NONE
    field "nostr", T_TEXT, M_NONE
    dq 0
.yes:
    db "^[yY]", 0
.no:
    db "^[nN]", 0
messages_out:
    outs O_STR, s_yesexpr, 4
    outs O_SET
    outs O_END

    %assign slot_next 0
numeric_fields:
    field "decimal_point", T_CHAR, M_ERROR, D_WIDE, .point
    field "thousands_sep", T_CHAR, M_NONE
    field "grouping", T_GROUPS, M_ERROR
    dq 0
.point:
    db ".", 0
numeric_out:
    outs O_STR, s_decimal_point, 2
    outs O_RAW, s_grouping
    outs O_NUM, s_decimal_point, 2
    outs O_SET
    outs O_END

    %assign slot_next 0
    align 8
monetary_fields:
    field "int_curr_symbol", T_TEXT, M_WARN
    field "currency_symbol", T_TEXT, M_WARN
    field "mon_decimal_point", T_CHAR, M_WARN, D_WIDE, numeric_fields.point
    field "mon_thousands_sep", T_CHAR, M_WARN
    field "mon_grouping", T_GROUPS, M_WARN
    field "positive_sign", T_TEXT, M_WARN
    field "negative_sign", T_TEXT, M_WARN
    field "int_frac_digits", T_INT, M_WARN, D_NUM, -1, 1, 0
    field "frac_digits", T_INT, M_WARN, D_NUM, -1, 1, 0
    field "p_cs_precedes", T_INT, M_WARN, D_NUM, -1, -1, 1
    field "p_sep_by_space", T_INT, M_WARN, D_NUM, -1, -1, 2
    field "n_cs_precedes", T_INT, M_WARN, D_NUM, -1, -1, 1
    field "n_sep_by_space", T_INT, M_WARN, D_NUM, -1, -1, 2
    field "p_sign_posn", T_INT, M_WARN, D_NUM, -1, -1, 4
    field "n_sign_posn", T_INT, M_WARN, D_NUM, -1, -1, 4
    field "crncystr", T_TEXT, M_NONE
    field "int_p_cs_precedes", T_INT, M_NONE, D_FIELD, s_p_cs_precedes, -1, 1
    field "int_p_sep_by_space", T_INT, M_NONE, D_FIELD, s_p_sep_by_space, -1, 2
    field "int_n_cs_precedes", T_INT, M_NONE, D_FIELD, s_n_cs_precedes, -1, 1
    field "int_n_sep_by_space", T_INT, M_NONE, D_FIELD, s_n_sep_by_space, -1, 2
    field "int_p_sign_posn", T_INT, M_NONE, D_FIELD, s_p_sign_posn, -1, 4
    field "int_n_sign_posn", T_INT, M_NONE, D_FIELD, s_n_sign_posn, -1, 4
    field "duo_int_curr_symbol", T_TEXT, M_NONE, D_FIELD, s_int_curr_symbol
    field "duo_currency_symbol", T_TEXT, M_NONE, D_FIELD, s_currency_symbol
    field "duo_int_frac_digits", T_INT, M_NONE, D_FIELD, s_int_frac_digits, 1, 0
    field "duo_frac_digits", T_INT, M_NONE, D_FIELD, s_frac_digits, 1, 0
    field "duo_p_cs_precedes", T_INT, M_NONE, D_FIELD, s_p_cs_precedes, -1, 1
    field "duo_p_sep_by_space", T_INT, M_NONE, D_FIELD, s_p_sep_by_space, -1, 2
    field "duo_n_cs_precedes", T_INT, M_NONE, D_FIELD, s_n_cs_precedes, -1, 1
    field "duo_n_sep_by_space", T_INT, M_NONE, D_FIELD, s_n_sep_by_space, -1, 2
    field "duo_int_p_cs_precedes", T_INT, M_NONE, D_FIELD, s_int_p_cs_precedes, -1, 1
    field "duo_int_p_sep_by_space", T_INT, M_NONE, D_FIELD, s_int_p_sep_by_space, -1, 2
    field "duo_int_n_cs_precedes", T_INT, M_NONE, D_FIELD, s_int_n_cs_precedes, -1, 1
    field "duo_int_n_sep_by_space", T_INT, M_NONE, D_FIELD, s_int_n_sep_by_space, -1, 2
    field "duo_p_sign_posn", T_INT, M_NONE, D_FIELD, s_p_sign_posn, -1, 4
    field "duo_n_sign_posn", T_INT, M_NONE, D_FIELD, s_n_sign_posn, -1, 4
    field "duo_int_p_sign_posn", T_INT, M_NONE, D_FIELD, s_int_p_sign_posn, -1, 4
    field "duo_int_n_sign_posn", T_INT, M_NONE, D_FIELD, s_int_n_sign_posn, -1, 4
    field "uno_valid_from", T_COUNT, M_NONE, D_NUM, 10101
    field "uno_valid_to", T_COUNT, M_NONE, D_NUM, 99991231
    field "duo_valid_from", T_COUNT, M_NONE, D_NUM, 10101
    field "duo_valid_to", T_COUNT, M_NONE, D_NUM, 99991231
    field "conversion_rate", T_RATE, M_NONE, D_NUM, 1, 0, 0, 2
    dq 0
monetary_out:
    outs O_STR, s_int_curr_symbol, 4
    outs O_RAW, s_mon_grouping
    outs O_STR, s_positive_sign, 2
    outs O_BYTE, s_int_frac_digits, 8
    outs O_STR, s_crncystr
    outs O_BYTE, s_int_p_cs_precedes, 6
    outs O_STR, s_duo_int_curr_symbol, 2
    outs O_BYTE, s_duo_int_frac_digits, 14
    outs O_NUM, s_uno_valid_from, 4
    outs O_OPEN
    outs O_NUM, s_conversion_rate, 2
    outs O_CLOSE
    outs O_NUM, s_mon_decimal_point, 2
    outs O_SET
    outs O_END

    %assign slot_next 0
    align 8
time_fields:
    field "abday", T_LIST, M_ERROR, D_TEXT, .abday, 7, 7, 7
    field "day", T_LIST, M_ERROR, D_TEXT, .day, 7, 7, 7
    field "abmon", T_LIST, M_ERROR, D_TEXT, .abmon, 12, 12, 12
    field "mon", T_LIST, M_ERROR, D_TEXT, .mon, 12, 12, 12
    field "am_pm", T_LIST, M_ERROR, D_TEXT, .am_pm, 2, 2, 2
    field "d_t_fmt", T_TEXT, M_ERROR, D_TEXT, .d_t_fmt
    field "d_fmt", T_TEXT, M_ERROR, D_TEXT, .d_fmt
    field "t_fmt", T_TEXT, M_ERROR, D_TEXT, .t_fmt
    field "t_fmt_ampm", T_TEXT, M_NONE
    field "era_year", T_TEXT, M_NONE
    field "era_d_fmt", T_TEXT, M_NONE
    field "alt_digits", T_LIST, M_NONE, D_EMPTY, 0, 0, 100, 100
    field "era_d_t_fmt", T_TEXT, M_NONE
    field "era_t_fmt", T_TEXT, M_NONE
    field "week", T_WEEK, M_NONE, D_EMPTY, 0, 0, 0, 3
    field "first_weekday", T_COUNT, M_NONE, D_NUM, 1
    field "first_workday", T_COUNT, M_NONE, D_NUM, 2
    field "cal_direction", T_COUNT, M_NONE, D_NUM, 1, 1, 3
    field "timezone", T_TEXT, M_NONE
    field "date_fmt", T_TEXT, M_NONE, D_WIDE, .date_fmt
    field "alt_mon", T_LIST, M_NONE, D_EMPTY, 0, 12, 12, 12
    field "ab_alt_mon", T_LIST, M_NONE, D_EMPTY, 0, 12, 12, 12
    field "era", T_ERA, M_NONE
    dq 0
.abday:
    db "Sun", 0, "Mon", 0, "Tue", 0, "Wed", 0, "Thu", 0, "Fri", 0, "Sat", 0
.day:
    db "Sunday", 0, "Monday", 0, "Tuesday", 0, "Wednesday", 0, "Thursday", 0, "Friday", 0
    db "Saturday", 0
.abmon:
    db "Jan", 0, "Feb", 0, "Mar", 0, "Apr", 0, "May", 0, "Jun", 0, "Jul", 0, "Aug", 0
    db "Sep", 0, "Oct", 0, "Nov", 0, "Dec", 0
.mon:
    db "January", 0, "February", 0, "March", 0, "April", 0, "May", 0, "June", 0, "July", 0
    db "August", 0, "September", 0, "October", 0, "November", 0, "December", 0
.am_pm:
    db "AM", 0, "PM", 0
.d_t_fmt:
    db "%a %b %e %H:%M:%S %Y", 0
.d_fmt:
    db "%m/%d/%y", 0
.t_fmt:
    db "%H:%M:%S", 0
.ampm_fmt:
    db "%I:%M:%S %p", 0
.date_fmt:
    db "%a %b %e %H:%M:%S %Z %Y", 0
time_out:
    outs O_STR, s_abday, 44             ;up to t_fmt_ampm
    outs O_CALL, era_texts
    outs O_STR, s_era_year, 2
    outs O_OPEN
    outs O_STR, s_alt_digits, 100
    outs O_CLOSE
    outs O_STR, s_era_d_t_fmt, 2
    outs O_CALL, era_count
    outs O_CALL, era_values
    outs O_WIDE, s_abday, 46            ;up to era_d_fmt
    outs O_OPEN
    outs O_WIDE, s_alt_digits, 100
    outs O_CLOSE
    outs O_WIDE, s_era_d_t_fmt, 2
    outs O_BYTE, s_week
    outs O_NUM, s_week + 1
    outs O_BYTE, s_week + 2, 4          ;up to cal_direction
    outs O_STR, s_timezone, 2
    outs O_WIDE, s_date_fmt
    outs O_SET
    outs O_STR, s_alt_mon, 12
    outs O_WIDE, s_alt_mon, 12
    outs O_STR, s_ab_alt_mon, 12
    outs O_WIDE, s_ab_alt_mon, 12
    outs O_END

    %assign slot_next 0
    align 8
paper_fields:
    field "height", T_COUNT, M_ERROR, D_NUM, 297
    field "width", T_COUNT, M_ERROR, D_NUM, 210
    dq 0
paper_out:
    outs O_NUM, s_height, 2
    outs O_SET
    outs O_END

    %assign slot_next 0
name_fields:
    field "name_fmt", T_TEXT, M_ERROR, D_TEXT, .format
    field "name_gen", T_TEXT, M_MORE
    field "name_mr", T_TEXT, M_MORE
    field "name_mrs", T_TEXT, M_MORE
    field "name_miss", T_TEXT, M_MORE
    field "name_ms", T_TEXT, M_MORE
    dq 0
.format:
    db "%p%t%g%t%m%t%f", 0
.letters:
    db "dfFgGlomMpsSt", 0
name_out:
    outs O_STR, s_name_fmt, 6
    outs O_SET
    outs O_END

    %assign slot_next 0
    align 8
address_fields:
    field "postal_fmt", T_TEXT, M_ERROR, D_TEXT, .format
    field "country_name", T_TEXT, M_MORE
    field "country_post", T_TEXT, M_MORE
    field "country_ab2", T_TEXT, M_MORE, D_TEXT, .two
    field "country_ab3", T_TEXT, M_MORE, D_TEXT, .three
    field "country_car", T_TEXT, M_MORE
    field "country_num", T_COUNT, M_MORE
    field "country_isbn", T_ANY, M_MORE
    field "lang_name", T_TEXT, M_MORE
    field "lang_ab", T_TEXT, M_NONE
    field "lang_term", T_TEXT, M_MORE
    field "lang_lib", T_TEXT, M_NONE, D_FIELD, s_lang_term
    dq 0
.format:
    db "%a%N%f%N%d%N%b%N%s %h %e %r%N%C-%z %T%N%c%N", 0
.three:
    db " "
.two:
    db "  ", 0
.letters:
    db "nafdbshNtreClzTSc%", 0
address_out:
    outs O_STR, s_postal_fmt, 6
    outs O_NUM, s_country_num
    outs O_STR, s_country_isbn, 5
    outs O_SET
    outs O_END

    %assign slot_next 0
    align 8
telephone_fields:
    field "tel_int_fmt", T_TEXT, M_ERROR, D_TEXT, .format
    field "tel_dom_fmt", T_TEXT, M_NONE
    field "int_select", T_TEXT, M_MORE
    field "int_prefix", T_TEXT, M_MORE
    dq 0
.format:
    db "+%c %a%t%l", 0
.letters:
    db "aAcCelt", 0
telephone_out:
    outs O_STR, s_tel_int_fmt, 4
    outs O_SET
    outs O_END

    %assign slot_next 0
    align 8
measurement_fields:
    field "measurement", T_COUNT, M_ERROR, D_NUM, 1, 1, 3
    dq 0
measurement_out:
    outs O_BYTE, s_measurement
    outs O_SET
    outs O_END

    %assign slot_next 0
identification_fields:
    field "title", T_TEXT, M_MORE
    field "source", T_TEXT, M_MORE
    field "address", T_TEXT, M_MORE
    field "contact", T_TEXT, M_MORE
    field "email", T_TEXT, M_MORE
    field "tel", T_TEXT, M_MORE
    field "fax", T_TEXT, M_MORE
    field "language", T_TEXT, M_MORE
    field "territory", T_TEXT, M_MORE
    field "audience", T_TEXT, M_MORE
    field "application", T_TEXT, M_MORE
    field "abbreviation", T_TEXT, M_MORE
    field "revision", T_TEXT, M_MORE
    field "date", T_TEXT, M_MORE
    field "category", T_CATEGORY, M_NONE, D_EMPTY, 0, 0, 0, 13
    dq 0
.standards:
    db "posix:1993", 0, "i18n:2004", 0, "i18n:2012", 0, 0
identification_out:
    outs O_STR, s_title, 14
    outs O_OPEN
    outs O_STR, s_category, 6
    outs O_STR, s_category + 7, 6       ;all but LC_ALL
    outs O_CLOSE
    outs O_SET
    outs O_END

section .bss
    in_name     resq 1
    map_name    resq 1
    prefix      resq 1
    out_name    resq 1
    force       resb 1
    verbose     resb 1
    no_money_warn resb 1
    alignb 8
    words       resq 1                  ;the map of words in a source
    files       resb MAP_SIZE           ;sources by name
    this_cat    resq 1
    absent      resq 1                  ;1 when a category has no section
    vals        resb V_MAX * V_SIZE
    eras        resq 3                  ;vector: text and wide text of each

    lf_offs     resq 3                  ;vectors: offsets, and what they are for
    lf_data     resq 3
    lf_count    resq 1
    lf_stage    resq 1                  ;1 before the first piece of several, 2
;after it, 3 for what has no offset
    outputs     resq 13 * 2             ;each file: address and size
    file_name   resb 4400

section .text
global _start

_start:
    args_init
    mov     rdi, optstring
    mov     rsi, long_names
    xor     edx, edx
    mov     ecx, 4
    call    long_args
.option:
    mov     rdi, optstring
    call    getopt_any
    test    al, al
    jz      .operands
    mov     rdx, [opt_arg]
    cmp     al, 'c'
    je      .force
    cmp     al, 'v'
    je      .verbose
    cmp     al, 'i'
    je      .input
    cmp     al, 'f'
    je      .charmap
    cmp     al, '1'
    je      .quiet
    cmp     al, '5'
    je      .prefix
    cmp     al, '6'
    je      .no_warnings
    cmp     al, '7'
    je      .warnings
    cmp     al, '?'
    jne     .option
.usage:
    usage   4, USAGE
.force:
    mov     byte [force], 1
    jmp     .option
.verbose:
    mov     byte [verbose], 1
    jmp     .option
.quiet:
    mov     byte [be_quiet], 1
    jmp     .option
.input:
    mov     [in_name], rdx
    jmp     .option
.charmap:
    mov     [map_name], rdx
    jmp     .option
.prefix:
    mov     [prefix], rdx
    jmp     .option
.no_warnings:
    mov     bl, 1
    jmp     .set_warnings
.warnings:
    xor     ebx, ebx
.set_warnings:
    mov     r12, rdx
.warning:
    cmp     byte [r12], 0
    je      .option
    mov     rsi, word_ascii
    call    list_item
    jne     .not_ascii
    mov     [no_ascii_warn], bl
.not_ascii:
    mov     rsi, word_money
    call    list_item
    jne     .not_money
    mov     [no_money_warn], bl
.not_money:
    inc     r12
    cmp     byte [r12 - 1], ','
    je      .warning
    cmp     byte [r12], 0
    jne     .not_money
    jmp     .option

.operands:
    call    next_arg
    test    rax, rax
    jz      .usage
    mov     [out_name], rax
    call    next_arg
    test    rax, rax
    jnz     .usage

    mov     rdi, [map_name]
    call    charmap_read
    mov     rsi, locale_words
    mov     r8d, tk_words
    call    words_map
    mov     [words], rax
    mov     rdi, files
    call    map_init
    mov     rdi, [in_name]
    test    rdi, rdi
    jnz     .named
    mov     rdi, std_input
    mov     [in_name], rdi
.named:
    call    get_source                  ;stops when it cannot be read

    call    ctype_category
    call    collate_category
    mov     rbx, categories
.category:
    mov     rdi, rbx
    call    simple_category
    add     rbx, CA_SIZE
    cmp     rbx, categories_end
    jb      .category

    cmp     qword [errors], 0
    je      .write
    cmp     byte [force], 0
    jne     .write
    die     4, "nothing was written because of errors"
.write:
    call    write_files
    xor     ecx, ecx
    cmp     qword [errors], 0
    jne     .problems
    cmp     qword [warnings], 0
    je      .done
.problems:
    mov     ecx, 1
.done:
    mov     rdi, rcx
    jmp     finish_rdi

; list_item: ZF when the text rsi stands at r12, up to a comma or the end
list_item:
    mov     rdi, r12
.byte:
    lodsb
    test    al, al
    jz      .end
    cmp     al, [rdi]
    jne     .out
    inc     rdi
    jmp     .byte
.end:
    cmp     byte [rdi], ','
    je      .out
    cmp     byte [rdi], 0
.out:
    ret

; ---- sources ----------------------------------------------------------------

; a file: contents and length, name, and for LC_CTYPE what replaces characters

; get_source: rdi = name of a source -> rax = the file. Exits when it is not there.
get_source:
    push    rbx
    push    r12
    mov     r12, rdi
    mov     rsi, rdi
    call    text_end
    mov     rdx, rdi
    sub     rdx, rsi
    mov     rbx, rdx
    mov     rdi, files
    call    map_find
    jz      .new
    mov     rax, [rax + ME_VALUE]
    jmp     .out
.new:
    mov     rdi, r12
    call    read_source
    jnc     .read
    cmp     byte [r12], '/'
    je      .missing
    mov     rdi, r12
    mov     rsi, src_sub
    mov     rdx, .try
    call    in_i18npath
    jnc     .read
    mov     rdi, path_buf
    mov     rsi, src_dir
    call    put_path
    mov     rsi, r12
    call    put_path
    call    .try
    jnc     .read
.missing:
    mov     rdi, r12
    call    warn_errno
    finish  4
.read:
    push    rdx
    push    rax
    mov     edi, SF_SIZE
    call    alloc
    pop     qword [rax + SF_TEXT]
    pop     qword [rax + SF_LEN]
    mov     [rax + SF_NAME], r12
    mov     qword [rax + SF_TRANSLIT], -1
    mov     rdi, files
    mov     rsi, r12
    mov     rdx, rbx
    mov     rcx, rax
    mov     rbx, rax
    call    map_add
    mov     rax, rbx
.out:
    pop     r12
    pop     rbx
    ret
.try:
    mov     rdi, path_buf
    jmp     read_source

; lx_file_open: rdi = file: read tokens from its beginning
lx_file_open:
    mov     [lx_file], rdi
    mov     rax, [rdi + SF_TEXT]
    mov     rdx, [rdi + SF_LEN]
    mov     rsi, [rdi + SF_NAME]
    mov     rdi, [words]
    jmp     lx_open

; find_section: esi = the word for a category: go to what follows it in the file rdi.
; CF when it is not there.
find_section:
    push    rbx
    push    r12
    mov     r12d, esi
    call    lx_file_open
.next:
    call    lx_token
    cmp     eax, tk_eol
    je      .next
    cmp     eax, tk_eof
    je      .none
    cmp     eax, r12d
    je      .found
    mov     ebx, eax
    cmp     eax, kw_escape_char
    je      .sign
    cmp     eax, kw_comment_char
    je      .sign
    cmp     eax, kw_repertoiremap
    je      .skip
    cmp     eax, kw_LC_CTYPE
    jb      .bad
    cmp     eax, kw_LC_IDENTIFICATION
    ja      .bad
.inside:                                ;leave a category out
    call    lx_end_line
    je      .inside
    mov     rsi, [lx_pos]
    mov     rdx, [lx_end]
.blank:
    cmp     rsi, rdx
    jae     .none
    cmp     byte [rsi], ' '
    jne     .start
    inc     rsi
    jmp     .blank
.start:
    lea     rax, [rsi + 4]
    cmp     rax, rdx
    ja      .inside
    cmp     word [rsi], "EN"
    jne     .inside
    cmp     byte [rsi + 2], 'D'
    jne     .inside
    cmp     byte [rsi + 3], ' '
    ja      .inside
    call    lx_getc                     ;so that this line counts
    jmp     .skip
.sign:
    call    lx_token
    call    one_sign
    jnc     .next
.bad:
    lexerr  "this is not part of a category"
.skip:
    call    lx_skip
    jmp     .next
.found:
    call    lx_skip_all
    clc
    jmp     .out
.none:
    stc
.out:
    pop     r12
    pop     rbx
    ret

; first_token: skip empty lines -> eax = the first token
first_token:
    call    lx_token
    cmp     eax, tk_eol
    je      first_token
    ret

; copy_name: the operand of "copy" -> rax = the file, CF when there is none
copy_file:
    push    qword [lx_raw]
    mov     qword [lx_raw], 1
    call    lx_token
    pop     qword [lx_raw]
    cmp     eax, tk_string
    jne     .bad
    mov     rdi, [tk_str]
    cmp     byte [rdi], 0
    je      .bad
    call    lx_skip_all
    mov     rdi, [tk_str]
    call    get_source
    clc
    ret
.bad:
    lexerr  "a name in quotes must follow copy"
    stc
    ret

; end_of: esi = the word for a category, after END was read
end_of:
    push    rsi
    call    lx_token
    pop     rsi
    cmp     eax, esi
    je      lx_skip_all
    lexerr  "END is not followed by the name of this category"
    jmp     lx_skip

; ---- the simple categories --------------------------------------------------

; simple_category: rdi = one of the table: read it, and make its file
simple_category:
    push    rbx
    push    rbp
    push    r12
    push    r13
    push    r14
    mov     rbx, rdi
    mov     [this_cat], rdi
    mov     rdi, vals
    xor     eax, eax
    mov     ecx, V_MAX * V_SIZE / 8
    rep     stosq
    mov     [absent], rax
    mov     rdi, [in_name]
    call    get_source
    mov     r12, rax
    mov     r13d, 100                   ;so many can be copied in a row
.file:
    mov     rdi, r12
    mov     esi, [rbx + CA_WORD]
    call    find_section
    jc      .none
    call    first_token
    cmp     eax, kw_copy
    jne     .field
    call    copy_file
    jc      .finish
    mov     r12, rax
    dec     r13d
    jnz     .file
.none:
    mov     qword [absent], 1
    cmp     byte [be_quiet], 0
    jne     .finish
    mov     rsi, util_prog
    call    err_str
    mov     rsi, util_colon
    call    err_str
    mov     rsi, no_section
    call    err_str
    mov     rsi, [rbx + CA_NAME]
    call    err_str
    mov     rsi, lx_newline
    call    err_str
    inc     qword [warnings]
    jmp     .finish
.next:
    call    lx_token
.field:
    cmp     eax, tk_eol
    je      .next
    cmp     eax, tk_eof
    je      .early
    cmp     eax, kw_END
    je      .end
    cmp     eax, tk_ident
    je      .name
    cmp     eax, tk_words
    jb      .unknown
.name:
    mov     r12, [rbx + CA_FIELDS]
.find:
    mov     rdi, [r12 + FI_NAME]
    test    rdi, rdi
    jz      .unknown
    mov     rsi, [tk_str]
    call    streq
    je      .found
    add     r12, FI_SIZE
    jmp     .find
.found:
    movzx   r13d, word [r12 + FI_SLOT]
    shl     r13d, 5
    add     r13, vals
    movzx   eax, byte [r12 + FI_TYPE]
    call    [.types + rax*8]
    jnc     .next
.unknown:
    lexerr  "syntax error"
    call    lx_skip
    jmp     .next
.early:
    lexerr  "the file ends before the category does"
    jmp     .finish
.end:
    mov     esi, [rbx + CA_WORD]
    call    end_of
.finish:
    call    take_defaults
    call    [rbx + CA_DONE]
    mov     edi, [rbx + CA_COUNT]
    call    lf_begin
    mov     r12, [rbx + CA_OUT]
.step:
    movzx   eax, byte [r12]
    test    eax, eax
    jz      .written
    movzx   r14d, word [r12 + 2]
    mov     r13d, [r12 + 4]
    cmp     eax, O_CALL
    je      .call
    shl     r13d, 5
    add     r13, vals
    mov     ebp, eax
.piece:
    call    [.outputs + rbp*8]
    add     r13, V_SIZE
    dec     r14d
    jnz     .piece
.stepped:
    add     r12, 8
    jmp     .step
.call:
    call    r13
    jmp     .stepped
.written:
    mov     edi, [rbx + CA_NUMBER]
    mov     esi, [rbx + CA_MAGIC]
    call    lf_end
    pop     r14
    pop     r13
    pop     r12
    pop     rbp
    pop     rbx
    ret

section .rodata
    align 8
.types:
    dq get_text, get_char, get_int, get_count, get_groups, get_list, get_era, get_week
    dq get_category, get_rate, get_any
.outputs:
    dq 0, put_str, put_wide, put_byte, put_num, put_raw, lf_open, lf_close, put_set
section .text

put_str:
    mov     rsi, [r13 + V_STR]
    test    rsi, rsi
    jnz     lf_text
    mov     rsi, empty_text
    jmp     lf_text
put_wide:
    mov     rsi, [r13 + V_WIDE]
    test    rsi, rsi
    jnz     lf_wide
    mov     rsi, empty_text
    jmp     lf_wide
put_byte:
    mov     eax, [r13 + V_NUM]
    jmp     lf_byte
put_num:
    mov     eax, [r13 + V_NUM]
    jmp     lf_num
put_raw:
    mov     rsi, [r13 + V_STR]
    mov     rdx, [r13 + V_NUM]
    jmp     lf_raw
put_set:
    mov     rsi, [cm_set]
    jmp     lf_text

; what reads the fields: r12 = the field, r13 = its first value. CF for a syntax
; error.

; not_twice: CF clear when the field is new, else a message
not_twice:
    cmp     qword [r13 + V_SET], 0
    je      .out
    lexerr  "this field was there before"
    stc
.out:
    ret

; text_token: the token must be a string -> the value r13. CF when it is not.
text_token:
    cmp     eax, tk_string
    jne     .no
    mov     rax, [tk_str]
    test    rax, rax
    jz      .unknown
.set:
    mov     [r13 + V_STR], rax
    mov     rax, [tk_wide]
    mov     [r13 + V_WIDE], rax
    mov     qword [r13 + V_SET], 1
    clc
    ret
.unknown:
    lexerr  "the character map does not have all characters of this string"
    mov     qword [tk_wide], empty_text
    mov     rax, empty_text
    jmp     .set
.no:
    stc
    ret

get_text:
    call    lx_token
    cmp     eax, tk_string
    jne     get_none
    push    rax
    call    not_twice
    pop     rax
    jnc     text_token
    clc
    ret
get_none:
    stc
    ret

get_char:
    call    lx_token
    cmp     eax, tk_string
    jne     get_none
    push    rax
    call    not_twice
    pop     rax
    jc      .out
    cmp     qword [tk_wlen], 2
    ja      .long
    call    text_token
    mov     rax, [r13 + V_WIDE]
    mov     eax, [rax]
    mov     [r13 + V_NUM], rax
.out:
    clc
    ret
.long:
    lexerr  "this must be a single character"
    clc
    ret

get_any:
    call    lx_token
    cmp     eax, tk_number
    jne     .text
    call    not_twice
    jc      .done
    mov     rax, [tk_num]
    call    fmt_uint
    call    keep_text
    mov     [r13 + V_STR], rax
    mov     qword [r13 + V_SET], 1
.done:
    clc
    ret
.text:
    cmp     eax, tk_string
    jne     get_none
    push    rax
    call    not_twice
    pop     rax
    jnc     text_token
    clc
    ret

get_int:
    call    lx_token
    cmp     eax, tk_minus1
    jne     .number
    mov     qword [tk_num], -1
    mov     eax, tk_number
.number:
    cmp     eax, tk_number
    jne     get_none
    call    not_twice
    jc      .out
    mov     rax, [tk_num]
    mov     [r13 + V_NUM], rax
    mov     qword [r13 + V_SET], 1
.out:
    clc
    ret

get_count:
    call    lx_token
    cmp     eax, tk_number
    jne     get_none
    call    not_twice
    jc      .out
    mov     rax, [tk_num]
    mov     [r13 + V_NUM], rax
    test    rax, rax                    ;0 is as if it were not there
    setnz   [r13 + V_SET]
.out:
    clc
    ret

get_groups:
    push    rbp
    push    r14
    mov     edi, 256
    call    alloc
    mov     r14, rax
    xor     ebp, ebp
    call    lx_token
.number:
    cmp     eax, tk_minus1
    je      .last
    cmp     eax, tk_number
    jne     .bad
    mov     rax, [tk_num]
    cmp     rax, 126
    ja      .big
    test    eax, eax
    jnz     .add
    mov     al, 0xFF
    jmp     .add
.big:
    lexerr  "a group must be smaller than 127"
    jmp     .next
.last:
    mov     al, 127
.add:
    test    ebp, ebp
    jz      .put
    cmp     byte [r14 + rbp - 1], 127
    jne     .put
    lexerr  "-1 must be the last group"
    call    lx_skip
    jmp     .end
.put:
    cmp     ebp, 250
    jae     .next
    mov     [r14 + rbp], al
    inc     ebp
.next:
    call    lx_token
    cmp     eax, tk_semi
    jne     .line
    call    lx_token
    cmp     eax, tk_eol                 ;there can be a ; at the end
    jne     .number
.line:
    cmp     eax, tk_eol
    jne     .bad
.end:
    cmp     ebp, 1
    jne     .set
    cmp     byte [r14], 127
    jne     .set
    xor     ebp, ebp
.set:
    mov     byte [r14 + rbp], 0
    inc     ebp
    mov     [r13 + V_STR], r14
    mov     [r13 + V_NUM], rbp
    mov     qword [r13 + V_SET], 1
    clc
    jmp     .out
.bad:
    stc
.out:
    pop     r14
    pop     rbp
    ret

; get_list: strings with ; between them
get_list:
    push    rbx
    push    rbp
    push    r13
    movzx   ebx, word [r12 + FI_COUNT]
    xor     ebp, ebp
.item:
    call    lx_token
    cmp     eax, tk_eol
    je      .line
    call    text_token
    jc      .out
    add     r13, V_SIZE
    inc     ebp
    call    lx_token
    cmp     eax, tk_eol
    je      .line
    cmp     eax, tk_semi
    jne     .bad
    cmp     ebp, ebx
    jb      .item
    call    lx_token
    cmp     eax, tk_eol
    je      .line
    lexerr  "there are too many values"
    call    lx_skip
.line:
    cmp     ebp, [r12 + FI_MIN]
    jae     .set
    lexerr  "there are not enough values"
.set:
    mov     r13, [rsp]
    mov     qword [r13 + V_SET], 1
    clc
    jmp     .out
.bad:
    stc
.out:
    pop     r13
    pop     rbp
    pop     rbx
    ret

get_era:
    call    lx_token
    call    text_token
    jc      .out
    mov     rdi, eras
    mov     esi, 16
    call    vec_room
    mov     rcx, [r13 + V_STR]
    mov     [rax], rcx
    mov     rcx, [r13 + V_WIDE]
    mov     [rax + 8], rcx
    inc     qword [r13 + V_NUM]
    call    lx_token
    cmp     eax, tk_semi
    je      get_era
    cmp     eax, tk_eol
    je      .out
    stc
.out:
    ret

get_week:
    push    rbp
    push    r13
    mov     ebp, 3
.number:
    call    lx_token
    cmp     eax, tk_number
    jne     .bad
    mov     rax, [tk_num]
    mov     [r13 + V_NUM], rax
    add     r13, V_SIZE
    dec     ebp
    jz      .done
    call    lx_token
    cmp     eax, tk_semi
    je      .number
.bad:
    stc
    jmp     .out
.done:
    call    lx_skip_all
    clc
.out:
    pop     r13
    pop     rbp
    ret

get_rate:
    call    lx_token
    cmp     eax, tk_number
    jne     get_none
    mov     rax, [tk_num]
    mov     [r13 + V_NUM], rax
    call    lx_token
    cmp     eax, tk_semi
    jne     get_none
    call    lx_token
    cmp     eax, tk_number
    jne     get_none
    mov     rax, [tk_num]
    mov     [r13 + V_SIZE + V_NUM], rax
    mov     qword [r13 + V_SET], 1
    test    rax, rax
    jz      .zero
    cmp     qword [r13 + V_NUM], 0
    jne     .rate
.zero:
    lexerr  "the conversion rate cannot be 0"
    mov     qword [r13 + V_NUM], 1
    mov     qword [r13 + V_SIZE + V_NUM], 1
.rate:
    call    lx_skip_all
    clc
    ret

get_category:
    push    r13
    call    lx_token
    cmp     eax, tk_ident
    je      .name
    cmp     eax, tk_string
    jne     .bad
    cmp     qword [tk_str], 0
    je      .bad
.name:
    push    qword [tk_str]
    call    lx_token
    cmp     eax, tk_semi
    jne     .drop
    call    lx_token
    sub     eax, kw_LC_CTYPE
    cmp     eax, 12
    ja      .drop
    cmp     eax, 6
    je      .drop
    shl     eax, 5
    add     r13, rax
    pop     rcx
    cmp     qword [r13 + V_STR], 0
    jne     .twice
    mov     [r13 + V_STR], rcx
    clc
    jmp     .out
.twice:
    lexerr  "this category was there before"
    clc
    jmp     .out
.drop:
    pop     rcx
.bad:
    stc
.out:
    pop     r13
    ret

; take_defaults: complete the category rbx, and say what is wrong
take_defaults:
    push    r12
    push    r13
    push    r14
    mov     r12, [rbx + CA_FIELDS]
    cmp     r12, time_fields
    jne     .field
    mov     rdi, vals + s_alt_mon * V_SIZE ;this comes before the defaults
    mov     rsi, vals + s_mon * V_SIZE
    call    .months
    mov     rdi, vals + s_ab_alt_mon * V_SIZE
    mov     rsi, vals + s_abmon * V_SIZE
    call    .months
.field:
    cmp     qword [r12 + FI_NAME], 0
    je      .out
    movzx   r13d, word [r12 + FI_SLOT]
    shl     r13d, 5
    add     r13, vals
    cmp     qword [r13 + V_SET], 0
    jne     .there
    movzx   eax, byte [r12 + FI_MISS]
    cmp     qword [absent], 0
    jne     .default
    cmp     eax, M_ERROR
    je      .error
    cmp     eax, M_WARN
    je      .warn
    cmp     eax, M_MORE
    jne     .default
    cmp     byte [verbose], 0
    je      .default
.warn:
    cmp     byte [be_quiet], 0
    jne     .default
    inc     qword [warnings]
    jmp     .message
.error:
    inc     qword [errors]
.message:
    mov     rsi, not_defined
    call    field_message
.default:
    movzx   eax, byte [r12 + FI_DEFAULT]
    mov     rsi, [r12 + FI_VALUE]
    cmp     eax, D_TEXT
    je      .text
    cmp     eax, D_WIDE
    je      .wide
    cmp     eax, D_NUM
    je      .number
    cmp     eax, D_FIELD
    jne     .next
    shl     rsi, 5
    add     rsi, vals
    mov     rdi, r13
    mov     ecx, V_SIZE / 8
    rep     movsq
    jmp     .next
.number:
    movzx   ecx, word [r12 + FI_COUNT]
.each_number:
    mov     [r13 + V_NUM], rsi
    add     r13, V_SIZE
    dec     ecx
    jnz     .each_number
    jmp     .next
.wide:
    mov     [r13 + V_STR], rsi
    call    widen
    mov     [r13 + V_WIDE], rax
    mov     eax, [rax]
    mov     [r13 + V_NUM], rax
    jmp     .next
.text:
    movzx   ecx, word [r12 + FI_COUNT]
    mov     rdi, rsi
.each_text:
    mov     [r13 + V_STR], rdi
    call    text_end
    inc     rdi
    add     r13, V_SIZE
    dec     ecx
    jnz     .each_text
    jmp     .next
.there:                                 ;is it in its range?
    cmp     byte [r12 + FI_TYPE], T_INT
    je      .range
    cmp     byte [r12 + FI_TYPE], T_COUNT
    jne     .next
.range:
    mov     ecx, [r12 + FI_MIN]
    mov     edx, [r12 + FI_MAX]
    cmp     ecx, edx
    jge     .next
    movsxd  rcx, ecx
    movsxd  rdx, edx
    mov     rax, [r13 + V_NUM]
    cmp     rax, rcx
    jl      .outside
    cmp     rax, rdx
    jle     .next
.outside:
    inc     qword [errors]
    mov     rsi, out_of
    call    field_message
.next:
    add     r12, FI_SIZE
    jmp     .field
.out:
    pop     r14
    pop     r13
    pop     r12
    ret
.months:
    cmp     qword [rdi + V_SET], 0
    jne     .kept
    mov     ecx, 12 * V_SIZE / 8
    rep     movsq
.kept:
    ret

; field_message: "localedef: CATEGORY: FIELD" and the text rsi, for the field r12
field_message:
    push    rsi
    mov     rsi, util_prog
    call    err_str
    mov     rsi, util_colon
    call    err_str
    mov     rsi, [this_cat]
    mov     rsi, [rsi + CA_NAME]
    call    err_str
    mov     rsi, util_colon
    call    err_str
    mov     rsi, [r12 + FI_NAME]
    call    err_str
    pop     rsi
    jmp     err_str

; bad_field: rsi = text, rdi = name of a field: something is wrong with it
bad_field:
    push    r12
    push    rsi
    push    0
    push    rdi
    mov     r12, rsp
    mov     rsi, util_colon
    call    field_message
    pop     rdi
    pop     rdi
    pop     rsi
    pop     r12
    call    err_str
    mov     rsi, lx_newline
    call    err_str
    inc     qword [errors]
    ret

    %macro badfield 2
    [section .rodata]
%%name:
    db %1, 0
%%text:
    db %2, 0
    __SECT__
    mov     rdi, %%name
    mov     rsi, %%text
    call    bad_field
    %endmacro

; widen: rsi = ASCII text -> rax = the same as numbers
widen:
    push    rsi
    mov     rdi, rsi
    call    text_end
    sub     rdi, rsi
    lea     rdi, [rdi*4 + 4]
    call    alloc
    mov     rdi, rax
.byte:
    movzx   ecx, byte [rsi]
    mov     [rdi], ecx
    inc     rsi
    add     rdi, 4
    test    ecx, ecx
    jnz     .byte
    pop     rsi
    ret

    %define val(slot, part) [vals + (slot) * V_SIZE + part]

numeric_done:
    cmp     qword val(s_decimal_point, V_NUM), 0
    jne     .set
    mov     qword val(s_decimal_point, V_NUM), '.'
.set:
    cmp     qword [absent], 0
    jne     .out
    mov     rax, val(s_decimal_point, V_STR)
    cmp     byte [rax], 0
    jne     .out
    badfield "decimal_point", "this cannot be empty"
.out:
paper_done:
    ret

measurement_done:
    ret

messages_done:
    mov     rsi, val(s_yesexpr, V_STR)
    call    .check
    jnc     .no
    badfield "yesexpr", "this is not an extended regular expression"
.no:
    mov     rsi, val(s_noexpr, V_STR)
    call    .check
    jnc     .out
    badfield "noexpr", "this is not an extended regular expression"
.out:
    ret
.check:
    mov     rdi, rsi
    call    text_end
    mov     rdx, rdi
    sub     rdx, rsi
    jz      .bad
    mov     edi, RX_ERE
    jmp     rx_compile
.bad:
    stc
    ret

name_done:
    mov     rsi, val(s_name_fmt, V_STR)
    mov     rdi, name_fields.letters
    call    check_format
    jnc     .out
    badfield "name_fmt", "this is empty or has a wrong letter after %"
.out:
    ret

telephone_done:
    mov     rsi, val(s_tel_int_fmt, V_STR)
    mov     rdi, telephone_fields.letters
    call    check_format
    jnc     .home
    badfield "tel_int_fmt", "this is empty or has a wrong letter after %"
.home:
    mov     rsi, val(s_tel_dom_fmt, V_STR)
    test    rsi, rsi
    jz      .out
    cmp     byte [rsi], 0
    je      .out
    mov     rdi, telephone_fields.letters
    call    check_format
    jnc     .out
    badfield "tel_dom_fmt", "this has a wrong letter after %"
.out:
    ret

; check_format: rsi = text that must not be empty, rdi = letters that can follow a %
; in it, where an R can come between if there are more than a few. CF when wrong.
check_format:
    cmp     byte [rsi], 0
    je      .bad
.byte:
    lodsb
    test    al, al
    jz      .good
    cmp     al, '%'
    jne     .byte
    lodsb
    cmp     al, 'R'
    jne     .letter
    cmp     rdi, telephone_fields.letters
    je      .letter
    lodsb
.letter:
    test    al, al
    jz      .bad
    mov     rcx, rdi
.find:
    cmp     byte [rcx], 0
    je      .bad
    cmp     al, [rcx]
    je      .byte
    inc     rcx
    jmp     .find
.good:
    clc
    ret
.bad:
    stc
    ret

identification_done:
    cmp     qword [absent], 0
    jne     .out
    push    rbx
    push    r12
    xor     ebx, ebx
.category:
    mov     rax, rbx
    shl     rax, 5
    mov     r12, [vals + s_category * V_SIZE + V_STR + rax]
    test    r12, r12
    jz      .next
    mov     rsi, identification_fields.standards
.standard:
    mov     rdi, r12
    push    rsi
    call    streq
    pop     rdi
    je      .next
    call    text_end
    lea     rsi, [rdi + 1]
    cmp     byte [rsi], 0
    jne     .standard
    badfield "category", "this is not a standard that is known"
.next:
    inc     ebx
    cmp     ebx, 13
    jb      .category
    pop     r12
    pop     rbx
.out:
    ret

monetary_done:
    push    rbx
    mov     rbx, val(s_int_curr_symbol, V_STR)
    test    rbx, rbx
    jnz     .symbol
    mov     rbx, empty_text
.symbol:
    mov     rdi, rbx
    call    text_end
    sub     rdi, rbx
    jz      .sign
    cmp     rdi, 4
    je      .known
    badfield "int_curr_symbol", "this must be three letters and what separates them"
    jmp     .sign
.known:
    cmp     byte [no_money_warn], 0
    jne     .sign
    cmp     byte [be_quiet], 0
    jne     .sign
    mov     edx, [rbx]
    and     edx, 0xFFFFFF
    mov     rsi, iso_money
    mov     ecx, iso_money_count
.code:
    mov     eax, [rsi]
    and     eax, 0xFFFFFF
    cmp     eax, edx
    je      .sign
    add     rsi, 3
    dec     ecx
    jnz     .code
    badfield "int_curr_symbol", "warning: this is not in ISO 4217"
    dec     qword [errors]
    inc     qword [warnings]
.sign:
    mov     rsi, val(s_currency_symbol, V_STR)
    test    rsi, rsi
    jnz     .money
    mov     rsi, empty_text
.money:
    mov     rdi, rsi
    call    text_end
    sub     rdi, rsi
    push    rdi
    add     rdi, 2
    call    alloc
    pop     rcx
    mov     val(s_crncystr, V_STR), rax
    mov     byte [rax], '+'
    cmp     qword val(s_p_cs_precedes, V_NUM), 0
    je      .plus
    mov     byte [rax], '-'
.plus:
    lea     rdi, [rax + 1]
    rep     movsb
    cmp     qword val(s_mon_grouping, V_SET), 0
    jne     .out
    mov     qword val(s_mon_grouping, V_STR), .none
    mov     qword val(s_mon_grouping, V_NUM), 1
.out:
    pop     rbx
    ret
section .rodata
.none:
    db 127
section .text

; ---- LC_ADDRESS -------------------------------------------------------------

address_done:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    mov     rsi, val(s_postal_fmt, V_STR)
    mov     rdi, address_fields.letters
    call    check_format
    jnc     .language
    badfield "postal_fmt", "this is empty or has a wrong letter after %"
.language:                              ;r12 = its entry, or 0
    mov     rsi, val(s_lang_term, V_STR)
    mov     edx, 2
    mov     ecx, 3
    call    .find_language
    mov     r12, rax
    jnc     .short
    badfield "lang_term", "this language is not known"
.short:
    mov     rsi, val(s_lang_ab, V_STR)
    test    rsi, rsi
    jz      .library
    cmp     byte [rsi], 0
    je      .library
    test    r12, r12
    jz      .by_short
    cmp     byte [r12], 0
    jne     .same_short
    badfield "lang_ab", "this language has no short code"
    mov     qword val(s_lang_ab, V_STR), empty_text
    jmp     .library
.same_short:
    mov     rdi, r12
    mov     ecx, 2
    call    .same
    je      .library
    badfield "lang_ab", "this is not the language of lang_term"
    jmp     .library
.by_short:
    xor     edx, edx
    mov     ecx, 2
    call    .find_language
    mov     r12, rax
    jnc     .library
    badfield "lang_ab", "this language is not known"
.library:
    cmp     qword val(s_lang_lib, V_SET), 0
    je      .country
    test    r12, r12
    jnz     .same_library
    mov     rsi, val(s_lang_lib, V_STR)
    mov     edx, 5
    mov     ecx, 3
    call    .find_language
    jnc     .country
    badfield "lang_lib", "this language is not known"
    jmp     .country
.same_library:                          ;GNU looks at the short code here
    mov     rdi, r12
    mov     rsi, val(s_lang_ab, V_STR)
    test    rsi, rsi
    jnz     .has_short
    mov     rsi, empty_text
.has_short:
    mov     ecx, 2
    call    .same
    je      .country
    badfield "lang_lib", "this does not fit to the other codes"

.country:
    mov     rax, val(s_country_num, V_NUM)
    test    rax, rax
    jz      .out
    mov     r12, iso_countries
    mov     ecx, iso_countries_count
.number:
    movzx   edx, word [r12 + 5]
    cmp     rdx, rax
    je      .numbered
    add     r12, 7
    dec     ecx
    jnz     .number
    badfield "country_num", "this country is not known"
    jmp     .out
.numbered:
    cmp     qword val(s_country_ab2, V_SET), 0
    je      .three
    mov     rsi, val(s_country_ab2, V_STR)
    mov     rdi, r12
    mov     ecx, 2
    call    .same
    je      .three
    badfield "country_ab2", "this is not the country of country_num"
.three:
    cmp     qword val(s_country_ab3, V_SET), 0
    je      .out
    mov     rsi, val(s_country_ab3, V_STR)
    lea     rdi, [r12 + 2]
    mov     ecx, 3
    call    .same
    je      .out
    badfield "country_ab3", "this is not the country of country_num"
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

.same:                                  ;ZF when rsi is the ecx letters at rdi, or both are empty
    cmp     byte [rdi], 0
    jne     .letter
    cmp     byte [rsi], 0
    ret
.letter:
    mov     al, [rsi]
    cmp     al, [rdi]
    jne     .same_out
    inc     rsi
    inc     rdi
    dec     ecx
    jnz     .letter
    cmp     byte [rsi], 0
.same_out:
    ret

.find_language:                         ;rsi = code, edx = where it is in an entry, ecx = its
    xor     eax, eax                    ;length -> rax = the entry, 0 when the text is empty, or CF
    test    rsi, rsi
    jz      .not_there
    cmp     byte [rsi], 0
    je      .not_there
    mov     rbx, rsi
    mov     r13d, edx
    mov     r14d, ecx
    mov     r15, iso_languages
.entry:
    mov     rsi, rbx
    lea     rdi, [r15 + r13]
    mov     ecx, r14d
    call    .same
    je      .this
    add     r15, 8
    cmp     r15, iso_languages + iso_languages_count * 8
    jb      .entry
    xor     eax, eax
    stc
    ret
.this:
    mov     rax, r15
.not_there:
    clc
    ret

; ---- LC_TIME ----------------------------------------------------------------

time_done:
    cmp     qword val(s_t_fmt_ampm, V_SET), 0
    jne     .week
    mov     rsi, vals + s_t_fmt * V_SIZE
    mov     rax, val(s_am_pm, V_STR)
    cmp     byte [rax], 0
    jne     .ampm
    mov     rax, val(s_am_pm + 1, V_STR)
    cmp     byte [rax], 0
    jne     .ampm
    mov     rdi, vals + s_t_fmt_ampm * V_SIZE
    mov     ecx, V_SIZE / 8
    rep     movsq
    jmp     .week
.ampm:
    mov     rsi, time_fields.ampm_fmt
    mov     val(s_t_fmt_ampm, V_STR), rsi
    call    widen
    mov     val(s_t_fmt_ampm, V_WIDE), rax
.week:
    cmp     qword val(s_week, V_NUM), 0
    jne     .first
    mov     qword val(s_week, V_NUM), 7
.first:
    cmp     qword val(s_week + 1, V_NUM), 0
    jne     .weeks
    mov     qword val(s_week + 1, V_NUM), 19971130
.weeks:
    cmp     qword val(s_week + 2, V_NUM), 0
    jne     .limits
    mov     qword val(s_week + 2, V_NUM), 7
.limits:
    mov     rax, val(s_week, V_NUM)
    cmp     val(s_week + 2, V_NUM), rax
    jbe     .weekday
    badfield "week", "the last number is more than the days of a week"
.weekday:
    mov     rax, val(s_week, V_NUM)
    cmp     val(s_first_weekday, V_NUM), rax
    jbe     .workday
    badfield "first_weekday", "this is more than the days of a week"
.workday:
    mov     rax, val(s_week, V_NUM)
    cmp     val(s_first_workday, V_NUM), rax
    jbe     .out
    badfield "first_workday", "this is more than the days of a week"
.out:
    ret

era_texts:
    push    rbx
    push    r14
    call    lf_open
    mov     rbx, [eras]
    mov     r14, [eras + 8]
    add     r14, rbx
.era:
    cmp     rbx, r14
    jae     .out
    mov     rsi, [rbx]
    call    lf_text
    add     rbx, 16
    jmp     .era
.out:
    call    lf_close
    pop     r14
    pop     rbx
    ret

era_count:
    mov     rax, [eras + 8]
    shr     rax, 4
    jmp     lf_num

; era_values: what stands in each era, "+:2:1990/01/01:+*:NAME:FORMAT"
era_values:
    push    rbx
    push    r12
    push    r13
    push    r14
    call    lf_open
    mov     rbx, [eras]
    mov     r14, [eras + 8]
    add     r14, rbx
.era:
    cmp     rbx, r14
    jae     .out
    mov     r12, [rbx]
    movzx   eax, byte [r12]
    cmp     al, '+'
    je      .direction
    cmp     al, '-'
    je      .direction
    badfield "era", "this does not begin with + or -"
    jmp     .skip
.direction:
    call    lf_num
    cmp     byte [r12 + 1], ':'
    jne     .bad
    add     r12, 2
    call    .number
    jc      .bad
    cmp     byte [r12], ':'
    jne     .bad
    inc     r12
    call    lf_num
    call    .date
    jc      .bad
    call    .date
    jc      .bad
    mov     r13, r12                    ;the name
.name:
    cmp     byte [r12], 0
    je      .bad
    inc     r12
    cmp     byte [r12 - 1], ':'
    jne     .name
    mov     rsi, r13
    mov     rdx, r12
    sub     rdx, r13
    dec     rdx
    call    keep_text
    mov     rsi, rax
    call    lf_text
    cmp     byte [r12], 0
    je      .bad
    mov     rsi, r12
    call    lf_text
    mov     rsi, [rbx + 8]              ;the same in the wide text
    mov     ecx, 4
    call    .wide_part
    mov     r13, rsi
    mov     ecx, 1
    call    .wide_part
    push    rsi
    mov     rdx, rsi
    sub     rdx, r13
    sub     rdx, 4
    mov     rsi, r13
    call    keep_wide
    mov     rsi, rax
    call    lf_wide
    pop     rsi
    call    lf_wide
.next:
    add     rbx, 16
    jmp     .era
.bad:
    badfield "era", "there is something wrong in an era"
.skip:
    jmp     .next
.out:
    call    lf_close
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

.wide_part:                             ;rsi behind ecx colons
    lodsd
    test    eax, eax
    jz      .wide_end
    cmp     eax, ':'
    jne     .wide_part
    dec     ecx
    jnz     .wide_part
    ret
.wide_end:
    sub     rsi, 4
    ret

.number:                                ;r12 -> eax = a number with a sign, CF when none
    xor     ecx, ecx
    xor     eax, eax
    mov     dl, [r12]
    cmp     dl, '-'
    je      .signed
    cmp     dl, '+'
    jne     .digits
.signed:
    inc     r12
.digits:
    movzx   esi, byte [r12]
    sub     esi, '0'
    cmp     esi, 10
    jae     .digits_end
    imul    eax, eax, 10
    add     eax, esi
    inc     r12
    inc     ecx
    jmp     .digits
.digits_end:
    cmp     dl, '-'
    jne     .positive
    neg     eax
.positive:
    cmp     ecx, 1                      ;CF without a digit
    ret

.date:                                  ;a date and a colon at r12 to the file. CF when wrong.
    push    r13
    push    r14
    mov     r13d, 0x80000000
    cmp     word [r12], "-*"
    je      .forever
    mov     r13d, 0x7FFFFFFF
    cmp     word [r12], "+*"
    je      .forever
    call    .number                     ;the year
    jc      .date_out
    sub     eax, 1900
    cmp     eax, -1900
    jge     .year
    inc     eax
.year:
    call    lf_num
    cmp     byte [r12], '/'
    jne     .date_bad
    inc     r12
    call    .number                     ;the month
    jc      .date_out
    dec     eax
    cmp     eax, 12
    jae     .date_bad
    mov     r13d, eax
    call    lf_num
    cmp     byte [r12], '/'
    jne     .date_bad
    inc     r12
    call    .number                     ;and the day
    jc      .date_out
    movzx   ecx, byte [.days + r13]
    cmp     eax, ecx
    ja      .date_bad
    call    lf_num
    jmp     .colon
.forever:
    add     r12, 2
    mov     r14d, 3
.each:
    mov     eax, r13d
    call    lf_num
    dec     r14d
    jnz     .each
.colon:
    cmp     byte [r12], ':'
    jne     .date_bad
    inc     r12
    clc
    jmp     .date_out
.date_bad:
    stc
.date_out:
    pop     r14
    pop     r13
    ret
section .rodata
.days:
    db 31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31
section .text

; keep_wide: rsi = numbers, rdx = bytes -> rax = a copy with a 0
keep_wide:
    lea     rdi, [rdx + 4]
    call    alloc
    mov     rdi, rax
    mov     rcx, rdx
    rep     movsb
    ret

; ---- the files --------------------------------------------------------------

; lf_begin: edi = how many elements the next file has
lf_begin:
    mov     [lf_count], rdi
    mov     qword [lf_stage], 0
    mov     qword [lf_offs + 8], 0
    mov     qword [lf_data], 0
    mov     qword [lf_data + 8], 0
    mov     qword [lf_data + 16], 0
    ret

; lf_offset: the next element is here
lf_offset:
    cmp     qword [lf_stage], 2
    jae     .out
    push    rsi
    push    rdi
    push    rcx
    mov     rdi, lf_offs
    mov     esi, 4
    call    vec_room
    mov     rcx, [lf_count]
    lea     rcx, [rcx*4 + 8]
    add     rcx, [lf_data + 8]
    mov     [rax], ecx
    pop     rcx
    pop     rdi
    pop     rsi
    cmp     qword [lf_stage], 1
    jne     .out
    mov     qword [lf_stage], 2
.out:
    ret

; lf_align: numbers must begin at a multiple of 4
lf_align:
    push    rsi
    push    rdi
    mov     rsi, [lf_data + 8]
    neg     rsi
    and     esi, 3
    mov     rdi, lf_data
    call    vec_room
    pop     rdi
    pop     rsi
    ret

lf_open:
    mov     qword [lf_stage], 1
    ret
lf_close:
    call    lf_offset
    mov     qword [lf_stage], 0
    ret

; lf_raw: rdx bytes at rsi
lf_raw:
    call    lf_offset
; lf_more: the same without an offset
lf_more:
    push    rsi
    mov     rsi, rdx
    mov     rdi, lf_data
    call    vec_room
    pop     rsi
    mov     rdi, rax
    mov     rcx, rdx
    rep     movsb
    ret

; lf_text: a string, with its NUL
lf_text:
    mov     rdi, rsi
    call    text_end
    lea     rdx, [rdi + 1]
    sub     rdx, rsi
    jmp     lf_raw

; lf_wide: the numbers at rsi up to a 0
lf_wide:
    mov     rdx, rsi
.number:
    add     rdx, 4
    cmp     dword [rdx - 4], 0
    jne     .number
    sub     rdx, rsi
; lf_nums: rdx bytes of numbers at rsi
lf_nums:
    call    lf_align
    jmp     lf_raw

lf_num:
    mov     ecx, eax
    call    lf_align
    call    lf_offset
    mov     rdi, lf_data
    mov     esi, 4
    call    vec_room
    mov     [rax], ecx
    ret

lf_byte:
    mov     ecx, eax
    call    lf_offset
    mov     rdi, lf_data
    mov     esi, 1
    call    vec_room
    mov     [rax], cl
    ret

; lf_end: put the file together: edi = number of the category, esi = magic
lf_end:
    push    rbx
    push    r12
    mov     ebx, edi
    mov     r12d, esi
    mov     rdi, [lf_count]
    lea     rdi, [rdi*4 + 8]
    add     rdi, [lf_data + 8]
    shl     ebx, 4
    mov     [outputs + rbx + 8], rdi
    call    alloc
    mov     [outputs + rbx], rax
    mov     [rax], r12d
    mov     rcx, [lf_count]
    mov     [rax + 4], ecx
    lea     rdi, [rax + 8]
    mov     rsi, [lf_offs]
    mov     rcx, [lf_offs + 8]
    rep     movsb
    mov     rsi, [lf_data]
    mov     rcx, [lf_data + 8]
    rep     movsb
    pop     r12
    pop     rbx
    ret

section .rodata
    align 8
file_names:
    dq ctype_name, numeric_name, time_name, collate_name, monetary_name, messages_name, 0
    dq paper_name, name_name, address_name, telephone_name, measurement_name
    dq identification_name
section .text

; write_files: all of them, into the directory that the operand names
write_files:
    push    rbx
    push    r12
    push    r13
    mov     rdi, path_buf
    mov     rsi, [out_name]
    push    rdi
    mov     rdi, rsi
    call    has_slash
    pop     rdi
    jnz     .path
    mov     rsi, [prefix]
    test    rsi, rsi
    jz      .system
    call    put_path
.system:
    mov     rsi, out_dir
    call    put_path
    mov     rsi, [out_name]
    call    put_locale
    jmp     .made
.path:
    call    put_path
.made:
    jc      .long
    mov     word [rdi], '/'
    lea     r12, [rdi + 1]
    mov     eax, SYS_MKDIR
    mov     rdi, path_buf
    mov     esi, 0o777
    syscall                             ;what is wrong shows when a file is made
    xor     ebx, ebx
.file:
    mov     rsi, [file_names + rbx*8]
    test    rsi, rsi
    jz      .next
    mov     rdi, r12
    call    put_path
    jc      .long
    cmp     ebx, 5
    jne     .plain
    push    rdi
    mov     eax, SYS_MKDIR
    mov     rdi, path_buf
    mov     esi, 0o777
    syscall
    pop     rdi
    mov     rsi, base_name_m
    call    put_path
    jc      .long
.plain:
    mov     eax, SYS_UNLINK             ;programs can have the old one in use
    mov     rdi, path_buf
    syscall
    mov     eax, SYS_OPEN
    mov     rdi, path_buf
    mov     esi, 0o1301                 ;O_WRONLY | O_CREAT | O_TRUNC
    mov     edx, 0o666
    syscall
    test    rax, rax
    js      .failed
    mov     r13, rax
    mov     rdi, rax
    mov     rax, rbx
    shl     rax, 4
    mov     rsi, [outputs + rax]
    mov     rdx, [outputs + rax + 8]
    call    write_all
    jc      .failed
    mov     eax, SYS_CLOSE
    mov     rdi, r13
    syscall
.next:
    inc     ebx
    cmp     ebx, 13
    jb      .file
    pop     r13
    pop     r12
    pop     rbx
    ret
.long:
    mov     rax, -36                    ;ENAMETOOLONG
.failed:
    mov     rdi, path_buf
    call    warn_errno
    finish  4

; put_locale: the name of a locale rsi after rdi. Its character set becomes small
; letters and digits only, and "iso" comes before one that is just a number.
put_locale:
    push    rbx
.byte:
    lodsb
    cmp     rdi, path_buf + 4100
    jae     .long
    mov     [rdi], al
    inc     rdi
    test    al, al
    jz      .end
    cmp     al, '@'
    je      .rest
    cmp     al, '.'
    jne     .byte
    mov     rbx, rsi
    xor     ecx, ecx                    ;1 when there are letters
.look:
    mov     al, [rbx]
    test    al, al
    jz      .looked
    cmp     al, '@'
    je      .looked
    inc     rbx
    or      al, 0x20
    sub     al, 'a'
    cmp     al, 26
    jae     .look
    mov     ecx, 1
    jmp     .look
.looked:
    cmp     rbx, rsi
    je      .rest
    test    ecx, ecx
    jnz     .set
    mov     word [rdi], "is"
    mov     byte [rdi + 2], 'o'
    add     rdi, 3
.set:
    cmp     rsi, rbx
    jae     .rest
    lodsb
    mov     dl, al
    sub     dl, '0'
    cmp     dl, 10
    jb      .keep
    or      al, 0x20
    mov     dl, al
    sub     dl, 'a'
    cmp     dl, 26
    jae     .set
.keep:
    cmp     rdi, path_buf + 4100
    jae     .long
    mov     [rdi], al
    inc     rdi
    jmp     .set
.rest:
    pop     rbx
    jmp     put_path
.end:
    dec     rdi
    clc
    pop     rbx
    ret
.long:
    stc
    pop     rbx
    ret
