; src/pr.asm
;
; pr - lay out text files in pages for printing.
;
; Supported usage
;   pr [+FIRST[:LAST]] [-COLUMNS] [-abcdFfJmrTtv] [-D FORMAT] [-e[CHAR][WIDTH]]
;      [-h TEXT] [-i[CHAR][WIDTH]] [-l LINES] [-N NUMBER] [-n[CHAR][DIGITS]]
;      [-o MARGIN] [-S[TEXT]] [-s[CHAR]] [-W WIDTH] [-w WIDTH] [FILE...]
;
;   +FIRST[:LAST]   only these pages
;   -COLUMNS        lay the lines out in columns, one after the other, which
;                   are equally long
;   -a              fill the columns across, and not down
;   -m              each file has a column of its own
;   -d              a blank line after each line
;   -l LINES        lines on a page: 66, of which the header and the trailer
;                   have 5 each. With 10 or less there is neither.
;   -t, -T          no header and no trailer; -T leaves out form feeds as well
;   -F, -f          end a page with a form feed, and not with blank lines
;   -h TEXT         in the header instead of the name of the file
;   -D FORMAT       for the date in the header
;   -o MARGIN       spaces in front of each line
;   -n              number the lines, with 5 digits and a tab after them
;   -N NUMBER       of the first line that is printed
;   -w WIDTH        of a page with columns: 72
;   -W WIDTH        of all pages: cut off what is longer
;   -J              do not cut off lines and do not line the columns up
;   -s, -S          what to print between the columns
;   -e, -i          tabs to spaces in the input, spaces to tabs in the output
;   -c, -v          show characters that cannot be printed as ^G and \033, or
;                   all as \033
;   -r              no messages about files that cannot be opened
;
; The date in the header is the time when the file was changed last, or for
; -m and the standard input the time now, in the local time zone. A form feed
; in a file starts a new page.
;
; A page is read as a whole before it is written: each line that belongs to it
; is a cell, and the text of all of them is in one buffer.

    %include "include/sysdefs.inc"

    %define PROG "pr"

    %include "include/util.inc"
    %include "include/permute.inc"
    %include "include/longopts.inc"
    %include "include/slurp.inc"
    %include "include/timezone.inc"
    %include "include/datefmt.inc"

    %define SYS_FSTAT 5
    %define SYS_MUNMAP 11
    %define READ_CAP 65536
    %define TEXT_START 65536

    struc file
    .fd         resq 1
    .buf        resq 1
    .pos        resq 1
    .end        resq 1
    .name       resq 1
    .count      resq 1                  ;lines on this page
    .over       resb 1                  ;read to its end
    .held       resb 1                  ;a form feed ended its page
    .full       resb 1                  ;its last page was full
    align 8, resb 1
.size_of:
    endstruc

    struc cell
    .text       resq 1                  ;an offset in the buffer
    .len        resq 1
    .num        resq 1                  ;number of the line
.size_of:
    endstruc

section .bss
    statbuf     resb 144
    first_page  resq 1
    last_page   resq 1
    page_no     resq 1
    columns     resq 1
    page_lines  resq 1
    body        resq 1                  ;lines of text on a page
    page_w      resq 1
    margin      resq 1
    header      resq 1                  ;-h text, or 0
    head_text   resq 1
    date_format resq 1
    date_len    resq 1
    in_tab_w    resq 1
    out_tab_w   resq 1
    digits      resq 1
    number_w    resq 1                  ;width of a number with what follows it
    first_num   resq 1
    line_num    resq 1
    sep         resq 1                  ;between columns
    sep_len     resq 1
    column_w    resq 1
    files       resq 1
    file_count  resq 1
    cells       resq 1
    cell_count  resq 1
    rows        resq 1
    text        resq 1
    text_len    resq 1
    text_cap    resq 1
    in_pos      resq 1                  ;column in the text of a cell
    out_pos     resq 1                  ;column on the page
    spaces      resq 1                  ;that are not printed yet
    in_tab      resb 1
    out_tab     resb 1
    num_sep     resb 1
    opt_across  resb 1
    opt_control resb 1
    opt_octal   resb 1
    opt_double  resb 1
    opt_expand  resb 1
    opt_tabs    resb 1
    opt_feed    resb 1
    opt_join    resb 1
    opt_merge   resb 1
    opt_number  resb 1
    opt_start   resb 1                  ;-N
    opt_silent  resb 1
    opt_s       resb 1
    opt_w       resb 1
    opt_cut     resb 1                  ;-W
    use_sep     resb 1
    plain       resb 1                  ;no header and trailer
    keep_feeds  resb 1
    page_held   resb 1
    status      resb 1

section .data
    space_sep   db " "
    tab_sep     db 9

section .rodata
    long_names  db "across", 0, "a", "columns", 0, 1, "date-format", 0, "D"
    db "double-space", 0, "d", "expand-tabs", 0, 3, "form-feed", 0
    db "F", "header", 0, "h", "indent", 0, "o", "join-lines", 0, "J"
    db "length", 0, "l", "merge", 0, "m", "number-lines", 0, 4
    db "first-line-number", 0, "N", "no-file-warnings", 0, "r"
    db "omit-header", 0, "t", "omit-pagination", 0, "T"
    db "output-tabs", 0, 5, "page-width", 0, "W", "pages", 0, 2
    db "sep-string", 0, 6, "separator", 0, 7, "show-control-chars"
    db 0, "c", "show-nonprinting", 0, "v", "width", 0, "w", 0
    long_opts   db "abcdD:FfJl:mN:o:rTtvW:w:h:", 1, ":", 2, ":", 3, ":", 4, ":"
    db 5, ":", 6, ":", 7, ":", "0123456789einsS", 0
    dash        db "-", 0
    empty       db 0
    page_word   db "Page ", 0
    default_date db "%Y-%m-%d %H:%M", 0
    starts_at   db ": starting page number ", 0
    exceeds     db " exceeds page count ", 0

    align 8
option_table:
    db      'a', 'b', 'c', 'd', 'F', 'f', 'J', 'm', 'r', 'v'
    option_count equ $ - option_table
    align 8
option_flags:
    dq      opt_across, statbuf, opt_control, opt_double, opt_feed, opt_feed
    dq      opt_join, opt_merge, opt_silent, opt_octal

section .text
global _start

_start:
    args_init
    mov     qword [page_w], 72
    mov     qword [page_lines], 66
    mov     qword [in_tab_w], 8
    mov     qword [out_tab_w], 8
    mov     qword [digits], 5
    mov     qword [first_num], 1
    mov     byte [in_tab], 9
    mov     byte [out_tab], 9
    mov     byte [num_sep], 9
    mov     qword [date_format], default_date
    mov     rdi, [opt_envp]
    call    tz_init
    mov     rdi, long_opts
    mov     rsi, long_names
    xor     edx, edx
    mov     ecx, 1
    call    long_args
    xor     r12d, r12d                  ;the last option was a digit
.options:
    mov     rdi, long_opts
    call    getopt_any
    test    al, al
    jz      .parsed
    cmp     al, '?'
    je      show_usage
    movzx   ebx, al
    sub     eax, '0'
    cmp     eax, 9
    ja      .letter
    cmp     r12d, 1                     ;another digit of the same number?
    je      .digit
    mov     qword [columns], 0
.digit:
    mov     rcx, [columns]
    cmp     rcx, 1 << 24
    ja      .bad_columns
    lea     rcx, [rcx + rcx*4]
    lea     rcx, [rax + rcx*2]
    mov     [columns], rcx
    mov     r12d, 1
    jmp     .options
.letter:
    xor     r12d, r12d
    mov     eax, ebx
    mov     rdi, option_table
    mov     ecx, option_count
    repne   scasb
    jne     .value
    sub     rdi, option_table + 1
    mov     rax, [option_flags + rdi*8]
    mov     byte [rax], 1
    jmp     .options

.value:
    cmp     al, 't'
    je      .t
    cmp     al, 'T'
    je      .t
    mov     rdi, [opt_arg]
    cmp     al, 'h'
    je      .h
    cmp     al, 'D'
    je      .date
    cmp     al, 1
    je      .columns
    cmp     al, 2
    je      .pages
    cmp     al, 'l'
    je      .l
    cmp     al, 'o'
    je      .o
    cmp     al, 'N'
    je      .first_number
    cmp     al, 'w'
    je      .w
    cmp     al, 'W'
    je      .cut
    cmp     al, 7
    ja      .optional
    movzx   ebx, byte [rax + .short - 3]
    jmp     .given
.optional:                              ;the rest of the word is its value
    mov     rdi, [opt_pos]
    mov     qword [opt_pos], 0
.given:
    cmp     bl, 'S'
    je      .sep
    cmp     bl, 's'
    je      .old_sep
    mov     r8, in_tab
    mov     r9, in_tab_w
    mov     r10, opt_expand
    cmp     bl, 'e'
    je      .pair
    mov     r8, out_tab
    mov     r9, out_tab_w
    mov     r10, opt_tabs
    cmp     bl, 'i'
    je      .pair
    mov     r8, num_sep
    mov     r9, digits
    mov     r10, opt_number
.pair:                                  ;[CHAR][NUMBER]
    mov     byte [r10], 1
    test    rdi, rdi
    jz      .options
    mov     al, [rdi]
    test    al, al
    jz      .options
    lea     ecx, [rax - '0']
    cmp     cl, 9
    jbe     .pair_number
    mov     [r8], al
    inc     rdi
    cmp     byte [rdi], 0
    je      .options
.pair_number:
    push    r9
    call    parse_uint
    pop     r9
    jc      .bad_pair
    lea     rcx, [rax - 1]
    cmp     rcx, 1 << 20
    jae     .bad_pair
    mov     [r9], rax
    jmp     .options

.sep:
    mov     byte [opt_s], 0
    mov     byte [use_sep], 1
    mov     qword [sep_len], 0
    jmp     .sep_text
.old_sep:
    mov     byte [opt_s], 1
    cmp     byte [use_sep], 0
    jne     .options
.sep_text:
    test    rdi, rdi
    jz      .options
    mov     [sep], rdi
    call    length
    mov     [sep_len], rax
    jmp     .options

.t:
    mov     byte [plain], 1
    cmp     al, 't'
    sete    [keep_feeds]
    jmp     .options
.h:
    mov     [header], rdi
    jmp     .options
.date:
    mov     [date_format], rdi
    jmp     .options
.columns:
    call    parse_uint
    jc      .bad_columns
    cmp     rax, 1 << 24
    ja      .bad_columns
    test    eax, eax
    jz      .bad_columns
    mov     [columns], rax
    mov     r13d, 1
    jmp     .options
.pages:
    call    page_range
    jnc     .options
    die     1, "invalid page range"
.l:
    call    positive
    mov     [page_lines], rax
    jmp     .options
.o:
    call    parse_uint
    jc      .bad_number
    cmp     rax, 1 << 30
    ja      .bad_number
    mov     [margin], rax
    jmp     .options
.first_number:
    call    parse_int
    jc      .bad_number
    mov     [first_num], rax
    mov     byte [opt_start], 1
    jmp     .options
.w:
    call    positive
    mov     byte [opt_w], 1
    cmp     byte [opt_cut], 0           ;-W is stronger
    jne     .options
    mov     [page_w], rax
    jmp     .options
.cut:
    call    positive
    mov     byte [opt_w], 0
    mov     byte [opt_cut], 1
    mov     [page_w], rax
    jmp     .options

.bad_columns:
    die     1, "invalid number of columns"
.bad_number:
    die     1, "invalid number"
.bad_pair:
    die     1, "invalid number after -e, -i or -n"

; the short forms of the long options 3 to 7
.short:
    db      "eniSs"

.parsed:
    call    collect_files
    call    settle
    cmp     byte [opt_merge], 0
    jne     merge_files
    xor     ebx, ebx
.file:
    imul    rax, rbx, file.size_of
    add     rax, [files]
    push    rbx
    mov     rbx, rax
    call    open_input
    jc      .next
    mov     rdi, rbx
    call    file_header
    call    print_file
    call    close_input
.next:
    pop     rbx
    inc     rbx
    cmp     rbx, [file_count]
    jb      .file
    movzx   edi, byte [status]
    jmp     finish_rdi

show_usage:
    usage   1, "pr [+FIRST[:LAST]] [-COLUMNS] [-abcdFfJmrTtv] [-D FORMAT] [-e[CHAR][WIDTH]] [-h TEXT] [-i[CHAR][WIDTH]] [-l LINES] [-N NUMBER] [-n[CHAR][DIGITS]] [-o MARGIN] [-S[TEXT]] [-s[CHAR]] [-W WIDTH] [-w WIDTH] [FILE...]"

; length: rdi = string -> rax
length:
    xor     eax, eax
    cmp     byte [rdi], 0
    je      .out
.next:
    inc     rax
    cmp     byte [rdi + rax], 0
    jne     .next
.out:
    ret

; positive: rdi = string -> rax = a number from 1, or exit
positive:
    call    parse_uint
    jc      _start.bad_number
    lea     rcx, [rax - 1]
    cmp     rcx, 1 << 30
    jae     _start.bad_number
    ret

; page_range: rdi = "FIRST[:LAST]" -> [first_page], [last_page], or CF
page_range:
    call    .number
    jc      .out
    mov     r8, rax
    xor     r9d, r9d
    cmp     byte [rdi], 0
    je      .set
    cmp     byte [rdi], ':'
    jne     .bad
    inc     rdi
    call    .number
    jc      .out
    cmp     byte [rdi], 0
    jne     .bad
    cmp     rax, r8
    jb      .bad
    mov     r9, rax
.set:
    mov     [first_page], r8
    mov     [last_page], r9
    clc
    ret
.bad:
    stc
.out:
    ret
.number:                                ;rdi -> rax, rdi after it
    xor     eax, eax
.digit:
    movzx   ecx, byte [rdi]
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .end
    lea     rax, [rax + rax*4]
    lea     rax, [rcx + rax*2]
    inc     rdi
    bt      rax, 48
    jnc     .digit
    ret
.end:
    cmp     rax, 1                      ;CF when it is 0
    ret

; collect_files: a struct for each operand, without +FIRST:LAST
collect_files:
    push    rbx
    mov     rdi, [opt_argc]
    inc     rdi
    imul    rdi, rdi, file.size_of
    call    xalloc
    mov     [files], rax
    mov     rbx, rax
.next:
    call    next_arg
    test    rax, rax
    jz      .end
    cmp     byte [rax], '+'
    jne     .file
    cmp     qword [first_page], 0
    jne     .file
    push    rax
    lea     rdi, [rax + 1]
    call    page_range
    pop     rax
    jnc     .next
.file:
    mov     [rbx + file.name], rax
    add     rbx, file.size_of
    inc     qword [file_count]
    jmp     .next
.end:
    cmp     qword [file_count], 0
    jne     .out
    mov     byte [opt_merge], 0
    inc     qword [file_count]
    mov     qword [rbx + file.name], dash
.out:
    cmp     qword [first_page], 0
    jne     .known
    mov     qword [first_page], 1
.known:
    pop     rbx
    ret

; settle: what the options mean together
settle:
    mov     rcx, [columns]
    cmp     byte [opt_merge], 0
    je      .one_file
    test    rcx, rcx
    jnz     .merge_columns
    cmp     byte [opt_across], 0
    jne     .merge_across
    mov     rcx, [file_count]           ;less those that cannot be opened
    call    open_all
    mov     rcx, [file_count]
    test    rcx, rcx
    jz      .nothing
    mov     [columns], rcx
    jmp     .explicit
.one_file:
    test    rcx, rcx
    jnz     .explicit
    mov     qword [columns], 1
    cmp     byte [opt_w], 0             ;-w and -s are for columns
    je      .settled
    mov     byte [opt_join], 1
    jmp     .settled
.explicit:
    cmp     byte [opt_w], 0
    je      .no_w
    mov     byte [opt_cut], 1
    movzx   eax, byte [opt_s]
    or      [use_sep], al
    jmp     .settled
.no_w:
    cmp     byte [opt_s], 0
    je      .settled
    cmp     byte [use_sep], 0
    jne     .settled
    cmp     byte [opt_cut], 0
    jne     .with_sep
    mov     byte [opt_join], 1
    cmp     qword [sep_len], 0
    je      .settled
.with_sep:
    mov     byte [use_sep], 1
.settled:

    mov     rax, [page_lines]
    cmp     byte [plain], 0
    jne     .lines
    sub     rax, 10
    ja      .lines
    mov     rax, [page_lines]
    mov     byte [plain], 1
    mov     byte [keep_feeds], 1
.lines:
    cmp     byte [opt_double], 0
    je      .body
    shr     rax, 1
    jnz     .body
    inc     eax
.body:
    mov     [body], rax

    cmp     qword [columns], 1
    jbe     .separated
    mov     byte [opt_tabs], 1
    cmp     byte [use_sep], 0
    jne     .own_sep
    mov     byte [use_sep], 1
    mov     qword [sep_len], 1
    mov     qword [sep], space_sep
    cmp     byte [opt_join], 0
    je      .cut
    mov     qword [sep], tab_sep
    jmp     .cut
.own_sep:                               ;a tab does not fit lined up columns
    call    tab_between
    jne     .cut
    cmp     byte [opt_join], 0
    jne     .cut
    mov     qword [sep], space_sep
.cut:
    mov     byte [opt_cut], 1
    call    tab_between
    je      .separated
    mov     byte [opt_expand], 1
.separated:
    cmp     byte [opt_join], 0
    je      .widths
    mov     byte [opt_cut], 0
.widths:

    xor     ecx, ecx
    cmp     byte [opt_number], 0
    je      .column
    mov     rcx, [digits]
    inc     rcx
    cmp     byte [num_sep], 9
    jne     .number
    add     rcx, 7                      ;to the next tab stop
    and     rcx, -8
.number:
    mov     [number_w], rcx
    cmp     byte [opt_merge], 0
    jne     .column
    xor     ecx, ecx
.column:
    mov     rax, [columns]
    dec     rax
    mul     qword [sep_len]
    jc      .narrow
    add     rcx, rax
    mov     rax, [page_w]
    sub     rax, rcx
    jbe     .narrow
    xor     edx, edx
    div     qword [columns]
    test    rax, rax
    jz      .narrow
    mov     [column_w], rax

    mov     rax, [body]
    mul     qword [columns]
    jc      .narrow
    mov     ecx, cell.size_of
    mul     rcx
    jc      .narrow
    mov     rdi, rax
    call    xalloc
    mov     [cells], rax
    mov     edi, TEXT_START
    mov     [text_cap], rdi
    call    xalloc
    mov     [text], rax
    mov     rax, [first_num]
    mov     [line_num], rax
    ret
.narrow:
    die     1, "page width too narrow"
.merge_columns:
    die     1, "cannot specify number of columns when printing in parallel"
.merge_across:
    die     1, "cannot specify both printing across and printing in parallel"
.nothing:
    movzx   edi, byte [status]
    jmp     finish_rdi

; tab_between: ZF is set when a tab is what separates the columns
tab_between:
    cmp     qword [sep_len], 1
    jne     .out
    mov     rax, [sep]
    cmp     byte [rax], 9
.out:
    ret

; open_all: open all files, and forget those that cannot be opened
open_all:
    push    rbx
    push    r12
    push    r13
    mov     rbx, [files]
    mov     r12, [file_count]
    mov     r13, rbx
    mov     qword [file_count], 0
.next:
    call    open_input
    jc      .skip
    mov     rsi, rbx
    mov     rdi, r13
    mov     ecx, file.size_of
    rep     movsb
    mov     r13, rdi
    inc     qword [file_count]
.skip:
    add     rbx, file.size_of
    dec     r12
    jnz     .next
    pop     r13
    pop     r12
    pop     rbx
    ret

; open_input: rbx = file -> CF when it cannot be opened, after a message
open_input:
    mov     rdi, [rbx + file.name]
    cmp     byte [opt_silent], 0
    je      .aloud
    cmp     word [rdi], '-'
    je      .aloud
    mov     eax, SYS_OPEN
    xor     esi, esi
    xor     edx, edx
    syscall
    test    rax, rax
    jns     .opened
    jmp     .failed
.aloud:
    call    open_in
    jc      .failed
.opened:
    mov     [rbx + file.fd], rax
    mov     edi, READ_CAP
    cmp     qword [rbx + file.buf], 0
    jne     .ready
    call    xalloc
    mov     [rbx + file.buf], rax
.ready:
    clc
    ret
.failed:
    mov     byte [status], 1
    stc
    ret

; close_input: rbx = file
close_input:
    mov     eax, SYS_MUNMAP
    mov     rdi, [rbx + file.buf]
    mov     esi, READ_CAP
    syscall
    mov     qword [rbx + file.buf], 0
    mov     rdi, [rbx + file.fd]
    jmp     close_in

; file_header: rdi = file, or 0 for several -> [head_text], and the date
file_header:
    push    rbx
    mov     rbx, rdi
    mov     rax, empty
    test    rbx, rbx
    jz      .now
    mov     rdi, [rbx + file.name]
    cmp     word [rdi], '-'
    je      .now
    mov     [head_text], rdi
    mov     eax, SYS_FSTAT
    mov     rdi, [rbx + file.fd]
    mov     rsi, statbuf
    syscall
    mov     rdi, [statbuf + 88]         ;st_mtime
    test    rax, rax
    jns     .date
    mov     rax, [head_text]
.now:
    mov     [head_text], rax
    mov     eax, SYS_TIME
    xor     edi, edi
    syscall
    mov     rdi, rax
.date:
    mov     [date_time], rdi
    call    local_time
    mov     rsi, [date_format]
    call    date_text
    mov     rdi, date_out
    call    width
    mov     [date_len], rax
    mov     rax, [header]
    test    rax, rax
    jz      .out
    mov     [head_text], rax
.out:
    pop     rbx
    ret

; width: rdi = string -> rax = characters in UTF-8
width:
    xor     eax, eax
.next:
    mov     cl, [rdi]
    inc     rdi
    test    cl, cl
    jz      .out
    and     cl, 0xc0
    cmp     cl, 0x80
    je      .next
    inc     rax
    jmp     .next
.out:
    ret

; print_file: rbx = file
print_file:
    mov     qword [page_no], 1
    mov     rax, [first_num]
    mov     [line_num], rax
.page:
    call    past_last
    jc      .out
    call    read_page
    jc      .end
    call    print_page
    jmp     .page
.end:
    call    too_few
.out:
    ret

merge_files:
    xor     edi, edi
    call    file_header
    mov     qword [page_no], 1
.page:
    call    past_last
    jc      .out
    call    read_merged
    jc      .end
    call    print_page
    jmp     .page
.end:
    call    too_few
.out:
    movzx   edi, byte [status]
    jmp     finish_rdi

; past_last: CF is set when the last page to print was printed
past_last:
    mov     rax, [last_page]
    test    rax, rax
    jz      .out
    cmp     rax, [page_no]
.out:
    ret

; too_few: a message when the first page to print does not exist
too_few:
    mov     rax, [first_page]
    cmp     rax, 1
    je      past_last.out
    cmp     [page_no], rax
    ja      past_last.out
    call    out_flush
    mov     rsi, util_prog
    call    err_str
    mov     rsi, starts_at
    call    err_str
    mov     rax, [first_page]
    call    .number
    mov     rsi, exceeds
    call    err_str
    mov     rax, [page_no]
    dec     rax
    jnz     .count
    inc     eax
.count:
    call    .number
    mov     rsi, util_nl
    jmp     err_str
.number:
    call    fmt_uint
    mov     byte [rsi + rdx], 0
    jmp     err_str

; read_page: rbx = file -> the cells of a page, or CF at the end of the file
read_page:
    push    r12
    push    r13
    mov     qword [text_len], 0
    mov     r12, [cells]
    xor     r13d, r13d
.line:
    call    read_cell
    jc      .end
    call    count_line
    add     r12, cell.size_of
    inc     r13
    cmp     byte [rbx + file.held], 0
    jne     .held
    mov     rax, [body]
    imul    rax, [columns]
    cmp     r13, rax
    jb      .line
    mov     byte [rbx + file.full], 1
    jmp     .rows
.end:
    cmp     byte [rbx + file.held], 0
    jne     .held
    test    r13, r13
    jnz     .rows
    stc
    jmp     .out
.held:
.rows:
    mov     [cell_count], r13
    mov     rax, r13
    dec     rax
    add     rax, [columns]
    xor     edx, edx
    div     qword [columns]
    mov     [rows], rax
    cmp     byte [rbx + file.held], 0
    setne   al
    mov     [page_held], al
    mov     byte [rbx + file.held], 0
    clc
.out:
    pop     r13
    pop     r12
    ret

; count_line: the number of the line in the cell r12
count_line:
    cmp     byte [opt_start], 0         ;-N is for the first one printed
    je      .number
    mov     rax, [page_no]
    cmp     rax, [first_page]
    jb      .out
.number:
    mov     rax, [line_num]
    mov     [r12 + cell.num], rax
    inc     qword [line_num]
.out:
    ret

; read_merged: the next page of all files, or CF when all are at their end.
; The lines of a file are together in [cells].
read_merged:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    mov     qword [text_len], 0
    mov     qword [rows], 0
    mov     byte [page_held], 0
    xor     r15d, r15d                  ;a page was found
    mov     rbx, [files]
    xor     r14d, r14d
.file:
    mov     rax, [body]
    mul     r14
    imul    r12, rax, cell.size_of
    add     r12, [cells]
    xor     r13d, r13d
    mov     byte [rbx + file.held], 0
.line:
    call    read_cell
    jc      .last
    add     r12, cell.size_of
    inc     r13
    cmp     byte [rbx + file.held], 0
    jne     .last
    cmp     r13, [body]
    jb      .line
.last:
    mov     [rbx + file.count], r13
    or      r15, r13
    movzx   eax, byte [rbx + file.held]
    or      r15, rax
    or      [page_held], al
    cmp     r13, [body]
    sete    al                          ;the next one can begin with a form feed
    cmp     byte [rbx + file.held], 0
    sete    [rbx + file.full]
    and     [rbx + file.full], al
    cmp     r13, [rows]
    jbe     .next
    mov     [rows], r13
.next:
    add     rbx, file.size_of
    inc     r14
    cmp     r14, [file_count]
    jb      .file
    cmp     r15, 1
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; read_cell: rbx = file, r12 = cell -> the next line of it. CF when there is no
; line, at the end of the file or before a form feed, which sets file.held.
read_cell:
    call    next_char
    jc      .out
    cmp     al, 12
    jne     .first
    cmp     byte [rbx + file.full], 0   ;the page ended already
    je      .feed
    mov     byte [rbx + file.full], 0
    call    next_char
    jc      .out
    cmp     al, 10
    jne     .again
    call    next_char
    jc      .out
.again:
    cmp     al, 12
    jne     .first
.feed:
    call    hold
    stc
.out:
    ret
.first:
    mov     byte [rbx + file.full], 0
    mov     rcx, [text_len]
    mov     [r12 + cell.text], rcx
    xor     ecx, ecx
    cmp     byte [opt_cut], 0           ;the number is a part of the column
    je      .start
    cmp     byte [opt_merge], 0
    jne     .start
    mov     rcx, [number_w]
.start:
    mov     [in_pos], rcx
.char:
    cmp     al, 10
    je      .end
    cmp     al, 12
    je      .held
    call    put_char
    jc      .cut
    call    next_char
    jnc     .char
    jmp     .end
.cut:                                   ;the rest does not fit
    call    next_char
    jc      .end
    cmp     al, 10
    je      .end
    cmp     al, 12
    jne     .cut
.held:
    call    hold
.end:
    mov     rax, [text_len]
    sub     rax, [r12 + cell.text]
    mov     [r12 + cell.len], rax
    clc
    ret

; hold: after a form feed of the file rbx, which can have a newline after it
hold:
    mov     byte [rbx + file.held], 1
    call    next_char
    jc      .out
    cmp     al, 10
    je      .out
    dec     qword [rbx + file.pos]
.out:
    ret

; next_char: rbx = file -> al, or CF at its end
next_char:
    mov     rcx, [rbx + file.pos]
    cmp     rcx, [rbx + file.end]
    jae     .fill
.take:
    mov     rax, [rbx + file.buf]
    movzx   eax, byte [rax + rcx]
    inc     qword [rbx + file.pos]
    clc
    ret
.fill:
    cmp     byte [rbx + file.over], 0
    jne     .end
    xor     eax, eax                    ;SYS_READ
    mov     rdi, [rbx + file.fd]
    mov     rsi, [rbx + file.buf]
    mov     edx, READ_CAP
    syscall
    test    rax, rax
    jle     .last
    mov     [rbx + file.end], rax
    xor     ecx, ecx
    mov     [rbx + file.pos], rcx
    jmp     .take
.last:
    mov     byte [rbx + file.over], 1
    jz      .end
    mov     rdi, [rbx + file.name]
    call    warn_errno
    mov     byte [status], 1
.end:
    stc
    ret

; put_char: al = character for the text of a cell, as it is shown. CF is set
; when the column is not wide enough for it.
put_char:
    movzx   eax, al
    mov     r8, [in_pos]
    mov     rdx, [in_tab_w]
    cmp     al, [in_tab]
    je      .tab
    mov     edx, 8
    cmp     al, 9
    je      .tab
    cmp     al, 32
    jb      .control
    cmp     al, 127
    jae     .control
    inc     r8
    call    .fits
    jc      .out
.store:
    mov     rcx, [text_len]
    cmp     rcx, [text_cap]
    jae     .grow
    mov     rdx, [text]
    mov     [rdx + rcx], al
    inc     qword [text_len]
    clc
.out:
    ret
.grow:
    push    rax
    mov     eax, SYS_MREMAP
    mov     rdi, [text]
    mov     rsi, [text_cap]
    lea     rdx, [rsi*2]
    mov     r10d, SLURP_MAYMOVE
    syscall
    cmp     rax, -4095
    jae     .no_memory
    mov     [text], rax
    shl     qword [text_cap], 1
    pop     rax
    jmp     .store
.no_memory:
    die     1, "out of memory"

.fits:                                  ;r8 = the column after the character
    cmp     byte [opt_cut], 0
    je      .yes
    cmp     r8, [column_w]
    ja      .no
.yes:
    mov     [in_pos], r8
    clc
    ret
.no:
    stc
    ret

.tab:                                   ;rdx = distance of the tab stops
    push    rax
    mov     r9, rdx
    mov     rax, r8
    xor     edx, edx
    div     r9
    sub     r9, rdx                     ;spaces to the next one
    pop     rax
    add     r8, r9
    call    .fits
    jc      .out
    cmp     byte [opt_expand], 0
    je      .store
.spaces:
    mov     al, ' '
    call    .store
    dec     r9
    jnz     .spaces
    clc
    ret

.control:
    cmp     byte [opt_octal], 0
    jne     .octal
    cmp     byte [opt_control], 0
    je      .raw
    test    al, al
    js      .octal
    add     r8, 2
    call    .fits
    jc      .out
    push    rax
    mov     al, '^'
    call    .store
    pop     rax
    xor     al, 0x40
    jmp     .store
.octal:
    add     r8, 4
    call    .fits
    jc      .out
    push    rax
    mov     al, '\'
    call    .store
    mov     ecx, 6
.octal_digit:
    mov     eax, [rsp]
    push    rcx
    shr     eax, cl
    and     al, 7
    add     al, '0'
    call    .store
    pop     rcx
    sub     ecx, 3
    jns     .octal_digit
    pop     rax
    clc
    ret
.raw:                                   ;it takes no space
    cmp     al, 8
    jne     .store
    test    r8, r8
    jz      .yes                        ;nothing to go back over
    dec     qword [in_pos]
    jmp     .store

; print_page: the cells of [rows] rows, if the page is one to print
print_page:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    mov     rax, [page_no]
    cmp     rax, [first_page]
    jb      .skip
    cmp     byte [plain], 0
    jne     .body
    call    print_header
.body:
    xor     r12d, r12d
.row:
    cmp     r12, [rows]
    jae     .trailer
    mov     qword [out_pos], 0
    mov     qword [spaces], 0
    xor     r13d, r13d
.column:
    call    find_cell
    jnc     .cell
    cmp     byte [opt_merge], 0         ;files that ended have columns too
    je      .row_end
    xor     r14d, r14d
.cell:
    call    print_cell
    inc     r13
    cmp     r13, [columns]
    jb      .column
.row_end:
    mov     al, 10
    call    out_byte
    cmp     byte [opt_double], 0
    je      .single
    lea     rax, [r12 + 1]              ;a form feed is enough at the end
    cmp     rax, [rows]
    jb      .double
    mov     al, [plain]
    test    [page_held], al
    jnz     .single
.double:
    mov     al, 10
    call    out_byte
.single:
    inc     r12
    jmp     .row

.trailer:
    cmp     byte [plain], 0
    je      .fill
    mov     al, [page_held]
    test    [keep_feeds], al
    jz      .done
.feed:
    mov     al, 12
    call    out_byte
    jmp     .done
.fill:
    cmp     byte [opt_feed], 0
    je      .lines
    test    r12, r12
    jnz     .feed
    mov     al, 10                      ;an empty page
    call    out_byte
    jmp     .feed
.lines:
    mov     r14, [body]
    sub     r14, r12
    mov     cl, [opt_double]
    shl     r14, cl
    add     r14, 5
.blank:
    mov     al, 10
    call    out_byte
    dec     r14
    jnz     .blank
    jmp     .done
.skip:
    cmp     byte [opt_merge], 0
    je      .done
    cmp     byte [opt_start], 0
    jne     .done
    mov     rax, [rows]                 ;lines have a number when printed
    add     [line_num], rax
.done:
    inc     qword [page_no]
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; find_cell: r12 = row, r13 = column -> r14 = cell, or CF when there is none
find_cell:
    cmp     byte [opt_merge], 0
    jne     .merged
    cmp     byte [opt_across], 0
    jne     .across
    mov     rax, [cell_count]           ;the first columns have one more
    xor     edx, edx
    div     qword [columns]
    mov     rcx, r13
    imul    rcx, rax
    cmp     r13, rdx
    jae     .after
    add     rcx, r13
    inc     rax
    jmp     .down
.after:
    add     rcx, rdx
.down:
    cmp     r12, rax
    jae     .none
    add     rcx, r12
    jmp     .found
.across:
    mov     rcx, r12
    imul    rcx, [columns]
    add     rcx, r13
    cmp     rcx, [cell_count]
    jae     .none
.found:
    imul    r14, rcx, cell.size_of
    add     r14, [cells]
    clc
    ret
.merged:
    imul    rax, r13, file.size_of
    add     rax, [files]
    cmp     r12, [rax + file.count]
    jae     .none
    mov     rcx, r13
    imul    rcx, [body]
    add     rcx, r12
    jmp     .found
.none:
    stc
    ret

; print_cell: r13 = column, r14 = cell, or 0 for an empty one
print_cell:
    mov     rax, [margin]
    test    r13, r13
    jz      .place
    cmp     byte [opt_cut], 0
    je      .separator
    mov     rcx, [column_w]             ;where the one before ends
    imul    rcx, r13
    add     rax, rcx
    lea     rcx, [r13 - 1]
    imul    rcx, [sep_len]
    add     rax, rcx
    cmp     byte [opt_merge], 0
    je      .place
    add     rax, [number_w]
.place:
    sub     rax, [out_pos]
    jbe     .separator
    cmp     byte [opt_tabs], 0
    jne     .later
    mov     rbx, rax
.space:
    mov     al, ' '
    call    emit
    dec     rbx
    jnz     .space
    jmp     .separator
.later:
    mov     [spaces], rax
.separator:
    cmp     byte [use_sep], 0
    je      .text
    test    r13, r13
    jz      .separated
    xor     ebx, ebx
.sep_char:
    cmp     rbx, [sep_len]
    jae     .separated
    mov     rax, [sep]
    mov     al, [rax + rbx]
    call    emit
    inc     rbx
    jmp     .sep_char
.separated:
    call    print_spaces
.text:
    cmp     byte [opt_number], 0
    je      .chars
    cmp     byte [opt_merge], 0
    je      .number
    test    r13, r13
    jnz     .chars
    mov     rax, [line_num]
    inc     qword [line_num]
    jmp     .print_number
.number:
    mov     rax, [r14 + cell.num]
.print_number:
    call    print_number
.chars:
    test    r14, r14
    jz      .out
    mov     rbx, [r14 + cell.text]
    add     rbx, [text]
    mov     r15, [r14 + cell.len]
    cmp     byte [opt_tabs], 0
    jne     .char
    mov     rsi, rbx                    ;as it is
    mov     rdx, r15
    jmp     out_buf
.char:
    test    r15, r15
    jz      .out
    mov     al, [rbx]
    inc     rbx
    dec     r15
    call    emit
    jmp     .char
.out:
    ret

; print_number: rax, cut on the left to [digits], and what follows it
print_number:
    push    rbx
    push    r12
    push    r15
    mov     r8, rax
    test    rax, rax
    jns     .positive
    neg     rax
.positive:
    push    r8
    call    fmt_uint
    pop     r8
    test    r8, r8
    jns     .ready
    dec     rsi
    inc     rdx
    mov     byte [rsi], '-'
.ready:
    mov     rbx, rsi
    mov     r12, rdx
    mov     r15, [digits]
.pad:
    cmp     r15, r12
    jbe     .cut
    mov     al, ' '
    call    emit
    dec     r15
    jmp     .pad
.cut:
    add     rbx, r12
    sub     rbx, r15
.digit:
    mov     al, [rbx]
    inc     rbx
    call    emit
    dec     r15
    jnz     .digit
    mov     al, [num_sep]
    cmp     al, 9
    jne     .last
    cmp     qword [columns], 1
    jbe     .last
    mov     r15, [number_w]             ;columns begin at any place
    sub     r15, [digits]
.wide:
    mov     al, ' '
    call    emit
    dec     r15
    jnz     .wide
    jmp     .out
.last:
    call    emit
.out:
    pop     r15
    pop     r12
    pop     rbx
    ret

; emit: al = character of a line; spaces wait for what follows them with -i
emit:
    cmp     byte [opt_tabs], 0
    je      .count
    cmp     al, ' '
    jne     .other
    inc     qword [spaces]
    ret
.other:
    cmp     qword [spaces], 0
    je      .count
    push    rax
    call    print_spaces
    pop     rax
.count:
    cmp     al, 9
    je      .tab
    cmp     al, 8
    je      .back
    lea     ecx, [rax - 32]
    cmp     cl, 95
    jae     .print
    inc     qword [out_pos]
.print:
    jmp     out_byte
.tab:
    add     qword [out_pos], 8
    and     qword [out_pos], -8
    jmp     .print
.back:
    dec     qword [out_pos]
    jmp     .print

; print_spaces: the spaces that wait, as tabs where that is shorter
print_spaces:
    push    rbx
    push    r12
    mov     rbx, [out_pos]
    mov     r12, [spaces]
    add     r12, rbx
    mov     [out_pos], r12
    mov     qword [spaces], 0
.next:
    mov     rax, r12
    sub     rax, rbx
    jbe     .out
    dec     rax
    jz      .space
    mov     rax, rbx
    cqo
    idiv    qword [out_tab_w]
    neg     rdx
    add     rdx, [out_tab_w]
    add     rdx, rbx                    ;the next tab stop
    cmp     rdx, r12
    ja      .space
    mov     rbx, rdx
    mov     al, [out_tab]
    call    out_byte
    jmp     .next
.space:
    inc     rbx
    mov     al, ' '
    call    out_byte
    jmp     .next
.out:
    pop     r12
    pop     rbx
    ret

; print_header: the date, the text in the middle and the number of the page
print_header:
    push    rbx
    push    r12
    call    .margin
    mov     rsi, util_nl
    call    out_str
    mov     rsi, util_nl
    call    out_str
    call    .margin
    mov     rsi, date_out
    call    out_str
    mov     rdi, [head_text]
    call    width
    mov     rbx, [page_w]
    sub     rbx, rax
    sub     rbx, [date_len]
    sub     rbx, 5                      ;"Page "
    mov     rax, [page_no]
    call    fmt_uint
    sub     rbx, rdx
    jns     .fits
    xor     ebx, ebx
.fits:
    mov     r12, rbx
    shr     r12, 1
    sub     rbx, r12
    call    .gap
    mov     rsi, [head_text]
    call    out_str
    mov     r12, rbx
    call    .gap
    mov     rsi, page_word
    call    out_str
    mov     rax, [page_no]
    call    out_uint
    mov     r12d, 3
.newline:
    mov     al, 10
    call    out_byte
    dec     r12
    jnz     .newline
    pop     r12
    pop     rbx
    ret
.margin:                                ;like that of a line
    mov     r12, [margin]
    test    r12, r12
    jz      .out
    jmp     .space
.gap:                                   ;at least one space
    test    r12, r12
    jnz     .space
    inc     r12d
.space:
    mov     al, ' '
    call    out_byte
    dec     r12
    jnz     .space
.out:
    ret
