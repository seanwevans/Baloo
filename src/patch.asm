; src/patch.asm -- patch(1): change files as a diff says.
; Usage: patch [OPTION...] [FILE [DIFF]]
;   -i DIFF     read this file, not the standard input
;   -p N        take N directories off the names in the diff; without it all
;   -d DIR      go to this directory first
;   -R          undo the changes
;   -N          leave out what seems to be applied already
;   -f, -t      ask nothing: apply it anyway, or decide on -R by itself
;   -c -e -n -u the diff is context, ed, normal or unified, not what it seems
;   -l          any white space is as good as any other
;   -F N        leave out up to N lines of context (2)
;   -o FILE     write there, and leave the original alone
;   -r FILE     for the hunks that do not fit ("-": nowhere), not FILE.rej
;   -b          keep the original as FILE.orig; -B PREFIX and -z SUFFIX change
;               that name
;   -D NAME     keep the old lines too, with #ifdef NAME
;   -E          remove files that become empty
;   -s          only tell about errors
;   --dry-run   change nothing
; Most have a long name, too.
;
; The kind of the diff is found from its text; it can have any text around it
; and be for several files. For context and unified diffs the file is that of
; "---", "+++" (or "***", "---") or "Index:" that exists and has the shortest
; name. For others it has to be given, or is asked for.
;
; A hunk that does not fit where it should be is tried further and further
; away, then the same with less and less context. If the first one fits only the
; other way round, the user is asked whether -R was meant.
;
; Exit status is 0 when all went well, 1 when a hunk did not fit and 2 for
; other errors.

    %define PROG "patch"
    %include "include/sysdefs.inc"
    %include "include/util.inc"
    %include "include/permute.inc"
    %include "include/longopts.inc"

    %define NAME_CAP 4096
    %define ENOENT 2
    %define SYS_LSTAT 6
    %define ST_MODE 24
    %define S_IFMT 0xf000
    %define S_IFREG 0x8000
    %define ST_SIZE 48
    %define KIND_NORMAL 1
    %define KIND_CONTEXT 2
    %define KIND_UNIFIED 3
    %define KIND_ED 4

    struc line                          ;of a file, the diff or a hunk
    .text       resq 1
    .len        resq 1                  ;with the newline, if there is one
    .changed    resq 1                  ;in a hunk: is this one of the changes?
.size_of:
    endstruc

section .bss
; options
    diff_name   resq 1
    operand     resq 1
    out_name    resq 1
    reject_name resq 1
    define_name resq 1
    prefix      resq 1
    suffix      resq 1
    strip       resq 1                  ;-1 without -p
    max_fuzz    resq 1
    forced      resb 1                  ;KIND_...
    opt_reverse resb 1
    opt_forward resb 1
    opt_force   resb 1
    opt_batch   resb 1
    opt_blank   resb 1
    opt_backup  resb 1
    opt_empty   resb 1
    opt_quiet   resb 1
    opt_dry     resb 1
    messages    resb 1                  ;1 when they go to standard error
    failure     resb 1                  ;exit status
; the diff
    diff_lines  resq 1
    diff_count  resq 1
    here        resq 1                  ;the next line
    first_line  resq 1                  ;of the hunks, from 1
    patches     resq 1                  ;how many were found
    kind        resb 1
    strip_cr    resb 1
    alignb 8
    heads       resq 3                  ;"***" or "---", the next one, Index:, 0
    names       resq 3                  ;the names from them, 0 for none
    stamps      resq 2                  ;where the times are
    stars       resq 1                  ;while looking for a diff: lines with
    minus       resq 1                  ;"*** ", "--- ", "+++ " and "Index:"
    plus        resq 1
    index_line  resq 1
    name_text   resb 3 * NAME_CAP
; the hunk
    old         resq 1
    new         resq 1
    nold        resq 1
    nnew        resq 1
    old_first   resq 1                  ;number of the first line
    new_first   resq 1
    prefix_len  resq 1                  ;lines of context
    suffix_len  resq 1
    absent      resb 2                  ;as the diff says: 1 if a file has
    alignb 8                            ;nothing, 2 if it does not exist
; the file
    target      resq 1
    target_text resb NAME_CAP
    src         resq 1
    src_len     resq 1
    src_lines   resq 1
    src_count   resq 1
    frozen      resq 1                  ;lines that are done with
    offset      resq 1                  ;how far the last hunk was away
    grown       resq 1                  ;lines that have been added
    out_text    resq 1
    out_size    resq 1
    hunk        resq 1
    failed      resq 1
    applied     resq 1
    rejects     resq 1
    rejects_len resq 1
    out_used    resq 1                  ;1 once -o or -r was written
    rej_used    resq 1
    missing     resb 1
    creating    resb 1
    missing_dirs resb 1
    reverse     resb 1
    anyway      resb 1
    skip_file   resb 1
    skip_rest   resb 1
    alignb 8
    stat_buf    resb 144
    scratch     resb NAME_CAP * 2
    answer      resb 4096
    tty         resq 1

section .rodata
    optstring   db "bB:cd:D:eEfF:g:i:lnNo:p:r:RstuvV:z:", 1, 2, 0
    longnames   db "backup", 0, "b", "prefix", 0, "B", "context", 0, "c"
    db "directory", 0, "d", "ifdef", 0, "D", "ed", 0, "e", "remove-empty-files", 0, "E"
    db "force", 0, "f", "fuzz", 0, "F", "get", 0, "g", "input", 0, "i"
    db "ignore-whitespace", 0, "l", "normal", 0, "n", "forward", 0, "N"
    db "output", 0, "o", "strip", 0, "p", "reject-file", 0, "r", "reverse", 0, "R"
    db "silent", 0, "s", "quiet", 0, "s", "batch", 0, "t", "unified", 0, "u"
    db "verbose", 0, "v", "version-control", 0, "V", "suffix", 0, "z"
    db "dry-run", 0, 1, "binary", 0, 2, "posix", 0, 2, "no-backup-if-mismatch", 0, 2, 0
    s_dash      db "-", 0
    s_epoch     db "Thu Jan  1 00:00:00 1970"
    s_epoch_len equ $ - s_epoch
    s_orig      db ".orig", 0
    s_rej       db ".rej", 0
    s_env       db "SIMPLE_BACKUP_SUFFIX=", 0
    s_null      db "/dev/null", 0
    s_tty       db "/dev/tty", 0
    s_stars     db "***************", 0
    s_ifdef     db "#ifdef ", 0
    s_ifndef    db "#ifndef ", 0
    s_else      db "#else", 10, 0
    s_endif     db "#endif", 10, 0
    s_garbage   db "only garbage was found in the diff", 0
    s_patching  db "patching file ", 0
    s_checking  db "checking file ", 0
    s_read_from db " (read from ", 0
    s_paren_nl  db ")", 10, 0
    s_hunk      db "Hunk #", 0
    s_succeeded db " succeeded at ", 0
    s_failed_at db " FAILED at ", 0
    s_with_fuzz db " with fuzz ", 0
    s_offset    db " (offset ", 0
    s_line      db " line", 0
    s_dot_nl    db ".", 10, 0
    s_out_of    db " out of ", 0
    s_hunks     db " hunk", 0
    s_FAILED    db " FAILED", 0
    s_ignored   db " ignored", 0
    s_saving    db " -- saving rejects to file ", 0
    s_no_file   db "can't find file to patch at input line ", 0
    s_ask_file  db "File to patch: ", 0
    s_ask_skip  db "Skip this patch? [y] ", 0
    s_none      db "No file to patch.  ", 0
    s_skipping  db "Skipping patch.", 10, 0
    s_next      db "The next patch", 0
    s_reversed  db ", when reversed,", 0
    s_would     db " would ", 0
    s_delete    db "delete", 0
    s_empty_out db "empty out", 0
    s_create    db "create", 0
    s_the_file  db " the file ", 0
    s_which     db ",", 10, "which ", 0
    s_not_there db "does not exist", 0
    s_is_empty  db "is already empty", 0
    s_exists    db "already exists", 0
    s_bang      db "!", 0
    s_looks     db "Reversed (or previously applied) patch detected!", 0
    s_looks_un  db "Unreversed patch detected!", 0
    s_blanks    db "  ", 0
    s_anyway    db "Applying it anyway.", 10, 0
    s_assuming  db "Assuming -R.", 10, 0
    s_ignoring  db "Ignoring -R.", 10, 0
    s_ask_R     db "Assume -R? [n] ", 0
    s_ask_no_R  db "Ignore -R? [n] ", 0
    s_ask_any   db "Apply anyway? [n] ", 0
    s_kept      db "Not deleting file ", 0
    s_differs   db " as content differs from patch", 10, 0
    s_danger    db "Ignoring potentially dangerous file name ", 0
    s_malformed db "malformed patch at line ", 0
    s_regular   db "not a regular file", 0
    e_what      db ": ", 0

section .text
global _start

_start:
    args_init
    mov     qword [strip], -1
    mov     qword [max_fuzz], 2
    mov     rdi, optstring
    mov     rsi, longnames
    xor     edx, edx
    mov     ecx, 2
    call    long_args
parse:
    mov     rdi, optstring
    call    getopt_any
    mov     rdi, [opt_arg]
    test    al, al
    jz      .operands
    mov     rsi, .table
.find:
    cmp     al, [rsi]
    je      .found
    add     rsi, 9
    cmp     byte [rsi], 0
    jne     .find
    jmp     bad_usage
.found:
    jmp     [rsi + 1]

section .rodata
    %macro  option 2
    db %1
    dq %2
    %endmacro
.table:
    option  "b", .backup
    option  "B", .prefix
    option  "c", .context
    option  "d", .directory
    option  "D", .define
    option  "e", .ed
    option  "E", .empty
    option  "f", .force
    option  "F", .fuzz
    option  "g", parse
    option  "i", .input
    option  "l", .blank
    option  "n", .normal
    option  "N", .forward
    option  "o", .output
    option  "p", .strip
    option  "r", .reject
    option  "R", .reverse
    option  "s", .quiet
    option  "t", .batch
    option  "u", .unified
    option  "v", parse
    option  "V", parse
    option  "z", .suffix
    option  1, .dry
    option  2, parse
    db 0
section .text

.backup:
    mov     byte [opt_backup], 1
    jmp     parse
.prefix:
    mov     [prefix], rdi
    jmp     parse
.suffix:
    mov     [suffix], rdi
    jmp     parse
.context:
    mov     byte [forced], KIND_CONTEXT
    jmp     parse
.ed:
    mov     byte [forced], KIND_ED
    jmp     parse
.normal:
    mov     byte [forced], KIND_NORMAL
    jmp     parse
.unified:
    mov     byte [forced], KIND_UNIFIED
    jmp     parse
.directory:
    push    rdi
    mov     eax, SYS_CHDIR
    syscall
    pop     rdi
    test    rax, rax
    jns     parse
    jmp     fatal_errno
.define:
    mov     [define_name], rdi
    jmp     parse
.empty:
    mov     byte [opt_empty], 1
    jmp     parse
.force:
    mov     byte [opt_force], 1
    jmp     parse
.batch:
    mov     byte [opt_batch], 1
    jmp     parse
.fuzz:
    call    parse_uint
    jc      .bad_number
    mov     [max_fuzz], rax
    jmp     parse
.strip:
    call    parse_uint
    jc      .bad_number
    mov     [strip], rax
    jmp     parse
.bad_number:
    die     2, "invalid number"
.input:
    mov     [diff_name], rdi
    jmp     parse
.blank:
    mov     byte [opt_blank], 1
    jmp     parse
.forward:
    mov     byte [opt_forward], 1
    jmp     parse
.output:
    mov     [out_name], rdi
    cmp     word [rdi], '-'
    sete    [messages]
    jmp     parse
.reject:
    mov     [reject_name], rdi
    jmp     parse
.reverse:
    mov     byte [opt_reverse], 1
    jmp     parse
.quiet:
    mov     byte [opt_quiet], 1
    jmp     parse
.dry:
    mov     byte [opt_dry], 1
    jmp     parse

.operands:
    call    next_arg
    mov     [operand], rax
    test    rax, rax
    jz      .parsed
    call    next_arg
    test    rax, rax
    jz      .parsed
    cmp     qword [diff_name], 0
    jne     bad_usage
    mov     [diff_name], rax
    call    next_arg
    test    rax, rax
    jnz     bad_usage
.parsed:
    cmp     qword [suffix], 0
    jne     .suffixed
    mov     rdi, s_env
    mov     rsi, [opt_envp]
    call    __find_env
    test    rax, rax
    jz      .orig
    cmp     byte [rax], 0
    jne     .set_suffix
.orig:
    mov     rax, s_orig
    cmp     qword [prefix], 0
    je      .set_suffix
    inc     rax
    mov     rax, util_nl + 1            ;nothing
.set_suffix:
    mov     [suffix], rax
.suffixed:
    mov     rdi, [diff_name]
    test    rdi, rdi
    jnz     .read
    mov     rdi, s_dash
.read:
    mov     r12, rdi
    call    load
    mov     rdi, r12
    js      fatal_errno
    push    rdx
    mov     rsi, rax
    call    split
    mov     [diff_lines], rax
    mov     [diff_count], rcx
    lea     rdi, [rcx + rcx*2 + 3]
    shl     rdi, 3
    push    rdi
    call    xalloc
    mov     [old], rax
    pop     rdi
    call    xalloc
    mov     [new], rax
.next:
    call    find_patch
    jc      .end
    inc     qword [patches]
    call    apply_patch
    jmp     .next
.end:
    pop     rdx
    test    rdx, rdx
    jz      .fine
    cmp     qword [patches], 0
    jne     .fine
    mov     rdi, s_garbage
    call    say_error
    mov     byte [failure], 2
.fine:
    movzx   edi, byte [failure]
    mov     eax, 2                      ;it can be 1 as well
    cmp     edi, eax
    cmova   edi, eax
    jmp     finish_rdi

bad_usage:
    usage   2, "patch [-bcefElnNRstu] [-B PREFIX] [-d DIR] [-D NAME] [-F N] [-i DIFF] [-o FILE] [-p N] [-r FILE] [-z SUFFIX] [--dry-run] [FILE [DIFF]]"

; fatal_errno: say why (rax) something with the file rdi does not work, and end
fatal_errno:
    call    say_errno
    mov     edi, 2
    jmp     finish_rdi

; say_errno: the same, but go on
say_errno:
    push    rdi
    push    rax
    call    out_flush
    pop     rax
    pop     rdi
    jmp     warn_errno

; say_error: "patch: " and the text rdi
say_error:
    push    rdi
    call    out_flush
    mov     rsi, util_prog
    call    err_str
    mov     rsi, util_colon
    call    err_str
    pop     rsi
    call    err_str
    mov     rsi, util_nl
    jmp     err_str

; malformed: the diff has a mistake in the line [here]
malformed:
    call    out_flush
    mov     byte [messages], 1
    mov     rsi, util_prog
    call    err_str
    mov     rsi, util_colon
    call    err_str
    mov     rsi, s_malformed
    call    err_str
    mov     rax, [here]
    inc     rax
    call    say_num
    mov     rsi, util_nl
    call    err_str
    mov     edi, 2
    jmp     finish_rdi

; ---------------------------------------------------------------------------
; Messages. say and say_num print rsi or rax, note only without -s
; ---------------------------------------------------------------------------
note:
    cmp     byte [opt_quiet], 0
    jne     said
say:
    cmp     byte [messages], 0
    je      out_str
    jmp     err_str
said:
    ret

note_num:
    cmp     byte [opt_quiet], 0
    jne     said
say_num:
    call    fmt_uint                    ;-> rsi, rdx
    cmp     byte [messages], 0
    je      out_buf
    mov     edi, 2
    jmp     write_all

; say_name: the name rsi, in quotes if it has spaces and the like
say_name:
    push    rbx
    push    r12
    mov     rbx, rsi
    mov     r12, rsi
.look:
    mov     al, [r12]
    inc     r12
    test    al, al
    jz      .plain
    cmp     al, ' '
    jbe     .quote
    cmp     al, "'"
    je      .quote
    mov     rcx, .special
.special_one:
    cmp     byte [rcx], 0
    je      .look
    inc     rcx
    cmp     al, [rcx - 1]
    jne     .special_one
.quote:
    call    .mark
.char:
    mov     al, [rbx]
    test    al, al
    jz      .end
    cmp     al, "'"
    jne     .one
    mov     rsi, .escaped
    call    say
    inc     rbx
    jmp     .char
.one:
    mov     [answer], al
    mov     byte [answer + 1], 0
    inc     rbx
    mov     rsi, answer
    call    say
    jmp     .char
.end:
    call    .mark
    jmp     .out
.plain:
    mov     rsi, rbx
    call    say
.out:
    pop     r12
    pop     rbx
    ret
.mark:
    mov     rsi, .escaped
    add     rsi, 3
    jmp     say
section .rodata
.special:
    db '"$&*();<>?[\`|!', 0
.escaped:
    db "'\''", 0
section .text

; ask: print rsi and read a line from the terminal to [answer]. Without a
; terminal that is an empty one. al = its first character
ask:
    call    say
    call    out_flush
    mov     rax, [tty]
    test    rax, rax
    jnz     .opened
    mov     qword [tty], -1
    mov     edi, 1                      ;nobody sees the question?
    call    is_terminal
    jne     .none
    mov     eax, SYS_OPEN
    mov     edi, s_tty
    mov     esi, 2
    xor     edx, edx
    syscall
    test    rax, rax
    js      .none
    mov     [tty], rax
.opened:
    test    rax, rax
    js      .none
    mov     rdi, rax
    xor     eax, eax
    mov     esi, answer
    mov     edx, 4095
    syscall
    test    rax, rax
    jle     .none
    mov     byte [answer + rax], 0
    cmp     byte [answer + rax - 1], 10
    jne     .out
    mov     byte [answer + rax - 1], 0
.out:
    mov     al, [answer]
    ret
.none:
    mov     byte [answer], 0
    mov     rsi, util_nl
    call    say
    xor     eax, eax
    ret

; is_terminal: ZF set when descriptor edi is one
is_terminal:
    mov     eax, SYS_IOCTL
    mov     esi, 0x5401                 ;TCGETS
    mov     edx, stat_buf
    syscall
    test    rax, rax
    ret

; ---------------------------------------------------------------------------
; Files
; ---------------------------------------------------------------------------
; load: the file rdi, "-" for standard input -> rax, rdx = its text, or SF set
; and rax = -errno
load:
    push    rbx
    push    r12
    xor     ebx, ebx
    cmp     word [rdi], '-'
    je      .read
    mov     eax, SYS_OPEN
    xor     esi, esi
    xor     edx, edx
    syscall
    test    rax, rax
    js      .out
    mov     ebx, eax
.read:
    mov     qword [slurp_ptr], 0        ;keep what was read before
    mov     edi, ebx
    call    slurp
    push    rax
    push    rdx
    test    ebx, ebx
    jz      .closed
    mov     edi, ebx
    mov     eax, SYS_CLOSE
    syscall
.closed:
    pop     rdx
    pop     rax
    mov     rcx, [slurp_err]
    test    rcx, rcx
    cmovs   rax, rcx
.out:
    test    rax, rax
    pop     r12
    pop     rbx
    ret

; split: the lines of rsi, rdx -> rax = array of struct line, rcx = how many
split:
    push    rbx
    push    r12
    push    r13
    mov     r12, rsi
    lea     r13, [rsi + rdx]
    xor     ebx, ebx
    mov     rdi, rsi
.count:
    mov     rcx, r13
    sub     rcx, rdi
    jz      .counted
    mov     al, 10
    repne   scasb
    inc     rbx
    jmp     .count
.counted:
    lea     rdi, [rbx + rbx*2 + 3]
    shl     rdi, 3
    call    xalloc
    mov     rdx, rax
    mov     rdi, r12
.line:
    mov     rcx, r13
    sub     rcx, rdi
    jz      .out
    mov     [rdx + line.text], rdi
    push    rax
    mov     al, 10
    mov     rsi, rdi
    repne   scasb
    pop     rax
    mov     rcx, rdi
    sub     rcx, rsi
    mov     [rdx + line.len], rcx
    add     rdx, line.size_of
    jmp     .line
.out:
    mov     rcx, rbx
    pop     r13
    pop     r12
    pop     rbx
    ret

; free_lines: give back the memory rax of split for rcx lines
free_lines:
    lea     rsi, [rcx + rcx*2 + 3]
    shl     rsi, 3
    mov     rdi, rax
free_memory:                            ;rdi, rsi = memory
    test    rdi, rdi
    jz      .out
    add     rsi, 4095
    and     rsi, -4096
    mov     eax, 11                     ;munmap(2)
    syscall
.out:
    ret

; store: write the text rdx, rcx to the file rdi; esi = 1 to add it. CF set
; after an error, which is reported
store:
    push    rbx
    push    r12
    push    r13
    push    r14
    mov     r12, rdi
    mov     r13, rdx
    mov     r14, rcx
    cmp     word [rdi], '-'
    je      .standard
    test    esi, esi
    mov     esi, 1 | 0x40 | 0x200       ;O_WRONLY | O_CREAT | O_TRUNC
    mov     ecx, 1 | 0x40 | 0x400       ;or O_APPEND
    cmovnz  esi, ecx
    mov     edx, 0o666
    mov     eax, SYS_OPEN
    syscall
    test    rax, rax
    js      .failed
    mov     ebx, eax
    mov     edi, eax
    mov     rsi, r13
    mov     rdx, r14
    call    write_all
    jc      .failed
    mov     edi, ebx
    mov     eax, SYS_CLOSE
    syscall
    test    rax, rax
    js      .failed
    clc
    jmp     .out
.standard:
    mov     rsi, r13
    mov     rdx, r14
    call    out_buf
    clc
    jmp     .out
.failed:
    mov     rdi, r12
    call    say_errno
    mov     byte [failure], 2
    stc
.out:
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; make_parents: the directories of the name rdi
make_parents:
    push    rbx
    push    r12
    mov     rbx, rdi
    mov     r12, rdi
.next:
    inc     rbx
    mov     al, [rbx]
    test    al, al
    jz      .out
    cmp     al, '/'
    jne     .next
    mov     byte [rbx], 0
    mov     rdi, r12
    mov     esi, 0o777
    mov     eax, SYS_MKDIR
    syscall
    mov     byte [rbx], '/'
    jmp     .next
.out:
    pop     r12
    pop     rbx
    ret

; remove_file: the file rdi, and the directories it leaves empty
remove_file:
    push    rbx
    push    r12
    mov     r12, rdi
    mov     eax, SYS_UNLINK
    syscall
    test    rax, rax
    js      .failed
    mov     rbx, r12
    xor     eax, eax
.length:
    inc     rbx
    cmp     byte [rbx], 0
    jne     .length
.parent:
    dec     rbx
    cmp     rbx, r12
    jbe     .out
    cmp     byte [rbx], '/'
    jne     .parent
    mov     byte [rbx], 0
    mov     rdi, r12
    mov     eax, SYS_RMDIR
    syscall
    test    rax, rax
    jns     .parent
.out:
    pop     r12
    pop     rbx
    ret
.failed:
    mov     rdi, r12
    call    say_errno
    mov     byte [failure], 2
    jmp     .out

; ---------------------------------------------------------------------------
; Reading the diff
; ---------------------------------------------------------------------------
; peek: line [here] -> rsi, rdx, or CF set and rdx = 0 at the end
peek:
    mov     rax, [here]
peek_at:
    cmp     rax, [diff_count]
    jae     .end
    lea     rcx, [rax + rax*2]
    shl     rcx, 3
    add     rcx, [diff_lines]
    mov     rsi, [rcx + line.text]
    mov     rdx, [rcx + line.len]
    clc
    ret
.end:
    mov     rsi, util_nl
    xor     edx, edx
    stc
    ret

; find_patch: go to the next one. [kind] = which, [here] = its first hunk, and
; [names] are set. CF set when there is none
find_patch:
    push    rbx
    xor     eax, eax
    mov     [stars], rax
    mov     [minus], rax
    mov     [plus], rax
    mov     [index_line], rax
    mov     byte [strip_cr], 0
.next:
    call    peek
    jc      .none
    cmp     rdx, 4
    jb      .short
    mov     eax, [rsi]
    mov     rdi, stars
    cmp     eax, "*** "
    je      .head
    mov     rdi, minus
    cmp     eax, "--- "
    je      .head
    mov     rdi, plus
    cmp     eax, "+++ "
    je      .head
    mov     rdi, index_line
    cmp     eax, "Inde"
    jne     .hunk
    cmp     rdx, 7
    jb      .hunk
    cmp     word [rsi + 4], "x:"
    jne     .hunk
.head:
    mov     rax, [here]
    inc     rax
    mov     [rdi], rax                  ;number of the line, from 1
    cmp     rdi, minus
    jne     .step
    jmp     .step
.hunk:
    cmp     eax, "@@ -"
    jne     .not_unified
    mov     bl, KIND_UNIFIED
    call    .allowed
    je      .unified
.not_unified:
    cmp     rdx, 15
    jb      .short
    push    rsi
    mov     rdi, s_stars
    mov     ecx, 15
    repe    cmpsb
    pop     rsi
    jne     .short
    mov     bl, KIND_CONTEXT
    call    .allowed
    jne     .short
    mov     rax, [here]                 ;"*** 1,2 ****" is after that
    inc     rax
    call    peek_at
    cmp     rdx, 5
    jb      .step
    cmp     dword [rsi], "*** "
    jne     .step
    mov     rax, [stars]
    mov     rcx, [minus]
    jmp     .names
.short:
    call    command                     ;of a normal diff, or of ed
    jc      .step
    mov     bl, al
    call    .allowed
    je      .plain
.step:
    inc     qword [here]
    jmp     .next
.unified:
    mov     rax, [minus]
    mov     rcx, [plus]
.names:
    mov     [heads], rax
    mov     [heads + 8], rcx
    jmp     .found
.plain:
    mov     qword [heads], 0
    mov     qword [heads + 8], 0
.found:
    mov     [kind], bl
    mov     rax, [index_line]
    mov     [heads + 16], rax
    call    get_names
    clc
    jmp     .out
.none:
    stc
.out:
    pop     rbx
    ret
.allowed:                               ;ZF set when bl may be used
    cmp     byte [forced], 0
    je      .yes
    cmp     bl, [forced]
.yes:
    ret

; command: is line [here] the first one of a normal diff or a script for ed? al =
; which kind, or CF set
command:
    push    rbx
    push    r12
    push    r13
    call    peek
    jc      .no
    call    range
    jc      .no
    mov     bl, al                      ;the letter
    call    range_second
    jc      .ed
    mov     rax, [here]                 ;then "< " or "> " has to follow
    inc     rax
    call    peek_at
    cmp     rdx, 2
    jb      .no
    mov     cx, "< "
    mov     ax, "> "
    cmp     bl, 'a'
    cmove   ecx, eax
    cmp     [rsi], cx
    jne     .no
    mov     al, KIND_NORMAL
    jmp     .yes
.ed:
    cmp     byte [rsi], 10              ;nothing after the letter
    jne     .no
    cmp     bl, 'd'
    je      .is_ed
    mov     r12, [here]                 ;"." ends the text
.text:
    inc     r12
    mov     rax, r12
    call    peek_at
    jc      .no
    cmp     word [rsi], 0x0a2e
    jne     .text
.is_ed:
    mov     al, KIND_ED
.yes:
    clc
    jmp     .out
.no:
    stc
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret

; range: "1a", "1,2c" and so on at rsi: r12, r13 = the numbers, al = the letter,
; rsi = after it. CF set if it is something else
range:
    call    number
    jc      .no
    mov     r12, rax
    mov     r13, rax
    cmp     byte [rsi], ','
    jne     .letter
    inc     rsi
    call    number
    jc      .no
    mov     r13, rax
.letter:
    lodsb
    cmp     al, 'a'
    je      .yes
    cmp     al, 'c'
    je      .yes
    cmp     al, 'd'
    je      .yes
    cmp     al, 'i'
    je      .yes
.no:
    stc
    ret
.yes:
    clc
    ret

; range_second: the numbers after the letter -> rax, rcx, up to the end of the
; line. CF set if there are none
range_second:
    push    rsi
    call    number
    jc      .no
    mov     rcx, rax
    cmp     byte [rsi], ','
    jne     .end
    push    rax
    inc     rsi
    call    number
    mov     rcx, rax
    pop     rax
    jc      .no
.end:
    cmp     byte [rsi], 13
    je      .yes
    cmp     byte [rsi], 10
    jne     .no
.yes:
    add     rsp, 8
    clc
    ret
.no:
    pop     rsi
    stc
    ret

; number: the digits at rsi -> rax, rsi = after them. CF set if there are none.
; The text always has some other character at its end.
number:
    push    rcx
    movzx   ecx, byte [rsi]
    sub     ecx, '0'
    cmp     ecx, 10
    jae     .none
    xor     eax, eax
.digit:
    mov     rdx, 1 << 58                ;too large is large enough
    cmp     rax, rdx
    jae     .skip
    lea     rax, [rax + rax*4]
    lea     rax, [rcx + rax*2]
.skip:
    inc     rsi
    movzx   ecx, byte [rsi]
    sub     ecx, '0'
    cmp     ecx, 10
    jb      .digit
    pop     rcx
    clc
    ret
.none:
    pop     rcx
    stc
    ret

; get_names: find the names in the lines [heads]
get_names:
    push    rbx
    push    r12
    push    r13
    xor     ebx, ebx
.next:
    mov     qword [names + rbx*8], 0
    cmp     ebx, 2
    jae     .no_stamp
    mov     qword [stamps + rbx*8], 0
.no_stamp:
    mov     rax, [heads + rbx*8]
    test    rax, rax
    jz      .done
    dec     rax
    call    peek_at
    lea     r12, [rsi + rdx]            ;end of the line
    cmp     byte [r12 - 1], 10
    jne     .ended
    dec     r12
    cmp     r12, rsi
    jbe     .ended
    cmp     byte [r12 - 1], 13
    jne     .ended
    dec     r12
    cmp     ebx, 2                      ;all lines are like that
    je      .ended
    mov     byte [strip_cr], 1
.ended:
    add     rsi, 4
    cmp     ebx, 2
    jne     .blank
    add     rsi, 2
.blank:
    cmp     rsi, r12
    jae     .done
    cmp     byte [rsi], ' '
    jne     .name
    inc     rsi
    jmp     .blank
.name:
    imul    rdi, rbx, NAME_CAP
    add     rdi, name_text
    mov     r13, rdi
    lea     r8, [rdi + NAME_CAP - 1]
    cmp     byte [rsi], '"'
    je      .quoted
.char:
    cmp     rsi, r12
    jae     .trim
    mov     al, [rsi]
    cmp     al, 9
    je      .stamp
    cmp     al, ' '
    jne     .put
    lea     rax, [rsi + 6]              ;" 2001-" begins a time, too
    cmp     rax, r12
    ja      .space
    cmp     byte [rsi + 5], '-'
    jne     .space
    push    rsi
    push    r8
    inc     rsi
    call    number
    mov     rcx, rsi
    pop     r8
    pop     rsi
    jc      .space
    sub     rcx, rsi
    cmp     rcx, 5
    je      .stamp
.space:
    mov     al, ' '
.put:
    cmp     rdi, r8
    jae     .stamp
    stosb
    inc     rsi
    jmp     .char
.stamp:
    cmp     ebx, 2
    jae     .trim
    inc     rsi
    mov     [stamps + rbx*8], rsi
.trim:
    cmp     rdi, r13
    jbe     .done
    cmp     byte [rdi - 1], ' '
    jne     .end
    dec     rdi
    jmp     .trim
.end:
    mov     byte [rdi], 0
    mov     [names + rbx*8], r13
.done:
    inc     ebx
    cmp     ebx, 3
    jb      .next
    pop     r13
    pop     r12
    pop     rbx
    ret

.quoted:                                ;as in C
    inc     rsi
.quoted_char:
    cmp     rsi, r12
    jae     .end
    lodsb
    cmp     al, '"'
    je      .stamp_after
    cmp     al, '\'
    jne     .quoted_put
    cmp     rsi, r12
    jae     .end
    lodsb
    lea     ecx, [rax - '0']
    cmp     cl, 8
    jb      .octal
    mov     rcx, .letters
.letter:
    cmp     byte [rcx], 0
    je      .quoted_put
    cmp     al, [rcx]
    lea     rcx, [rcx + 2]
    jne     .letter
    mov     al, [rcx - 1]
.quoted_put:
    cmp     rdi, r8
    jae     .end
    stosb
    jmp     .quoted_char
.octal:
    movzx   eax, cl
    mov     edx, 2
.octal_digit:
    movzx   ecx, byte [rsi]
    sub     ecx, '0'
    cmp     ecx, 8
    jae     .quoted_put
    lea     eax, [rcx + rax*8]
    inc     rsi
    dec     edx
    jnz     .octal_digit
    jmp     .quoted_put
.stamp_after:
    cmp     rsi, r12
    jae     .end
    cmp     ebx, 2
    jae     .end
    inc     rsi
    mov     [stamps + rbx*8], rsi
    jmp     .end
section .rodata
.letters:
    db "a", 7, "b", 8, "t", 9, "n", 10, "v", 11, "f", 12, "r", 13, 0
section .text

; is_absent: ZF set when file ebx (0 or 1) has the name /dev/null or a time of 0
is_absent:
    mov     rdi, [names + rbx*8]
    test    rdi, rdi
    jz      .no
    mov     rsi, s_null
    call    streq
    je      .out
    mov     rsi, [stamps + rbx*8]
    test    rsi, rsi
    jz      .no
    mov     rdi, s_epoch
    mov     ecx, s_epoch_len
    push    rsi
    repe    cmpsb
    pop     rsi
    je      .out
    xor     r8d, r8d                    ;the time without that of the zone
    cmp     dword [rsi], "1970"
    je      .year
    mov     r8, -86400
    cmp     dword [rsi], "1969"
    jne     .no
    cmp     dword [rsi + 4], "-12-"
    jne     .no
    cmp     word [rsi + 8], "31"
    jne     .no
    jmp     .day
.year:
    cmp     dword [rsi + 4], "-01-"
    jne     .no
    cmp     word [rsi + 8], "01"
    jne     .no
.day:
    add     rsi, 11
    call    number
    jc      .no
    imul    rax, 3600
    add     r8, rax
    inc     rsi
    call    number
    jc      .no
    imul    rax, 60
    add     r8, rax
    inc     rsi
    call    number
    jc      .no
    add     r8, rax
.fraction:                              ;all zeros, or none at all
    lodsb
    cmp     al, '.'
    je      .fraction
    cmp     al, '0'
    je      .fraction
    cmp     al, ' '
    jne     .utc
    mov     r9b, [rsi]
    inc     rsi
    cmp     r9b, '+'
    je      .zone
    cmp     r9b, '-'
    jne     .no
.zone:
    call    number
    jc      .no
    xor     edx, edx
    mov     ecx, 100
    div     rcx
    imul    rax, 60
    add     rax, rdx
    imul    rax, 60
    cmp     r9b, '-'
    je      .west
    neg     rax
.west:
    add     r8, rax
.utc:
    test    r8, r8
    ret
.no:
    or      eax, 1
.out:
    ret

; ---------------------------------------------------------------------------
; read_hunk: the next one of this patch to [old] and [new]; the other way round
; with [reverse]. CF set when there are no more
; ---------------------------------------------------------------------------
read_hunk:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    mov     qword [nold], 0
    mov     qword [nnew], 0
    mov     al, [kind]
    cmp     al, KIND_UNIFIED
    je      .unified
    cmp     al, KIND_CONTEXT
    je      .context

; normal
    call    peek
    jc      .none
    call    range
    jc      .none
    mov     bl, al
    call    range_second
    jc      .none
    mov     r14, rax
    mov     r15, rcx
    inc     qword [here]
    mov     [old_first], r12
    mov     [new_first], r14
    cmp     bl, 'a'
    je      .added
    sub     r13, r12
    inc     r13                         ;how many lines
.old_line:
    test    r13, r13
    jle     .old_end
    call    peek
    cmp     rdx, 2
    jb      malformed
    cmp     byte [rsi], '<'
    jne     malformed
    mov     r8d, 1
    mov     r9d, 2
    call    add_old
    inc     qword [here]
    dec     r13
    jmp     .old_line
.old_end:
    call    unended
    jne     .old_ended
    call    cut_old
.old_ended:
    cmp     bl, 'd'
    je      .deleted
    call    peek
    cmp     rdx, 3
    jb      malformed
    cmp     word [rsi], "--"
    jne     malformed
    inc     qword [here]
    jmp     .new_lines
.deleted:
    inc     qword [new_first]
    jmp     .read
.added:
    inc     qword [old_first]
.new_lines:
    sub     r15, r14
    inc     r15
.new_line:
    test    r15, r15
    jle     .new_end
    call    peek
    cmp     rdx, 2
    jb      malformed
    cmp     byte [rsi], '>'
    jne     malformed
    mov     r8d, 1
    mov     r9d, 2
    call    add_new
    inc     qword [here]
    dec     r15
    jmp     .new_line
.new_end:
    call    unended
    jne     .read
    call    cut_new
    jmp     .read

.unified:
    call    peek
    jc      .none
    cmp     rdx, 10
    jb      .none
    cmp     dword [rsi], "@@ -"
    jne     .none
    add     rsi, 4
    call    .counted
    mov     [old_first], rax
    mov     r12, rcx
    cmp     word [rsi], " +"
    jne     malformed
    add     rsi, 2
    call    .counted
    mov     [new_first], rax
    mov     r13, rcx
    inc     qword [here]
.line:
    mov     rax, r12
    or      rax, r13
    jz      .unified_end
    call    peek
    jc      .cut_short
    mov     r8d, 1
    mov     r9d, 1
    mov     al, [rsi]
    cmp     al, '-'
    je      .minus
    cmp     al, '+'
    je      .plus
    cmp     al, '\'
    je      .no_newline
    xor     r8d, r8d
    cmp     al, ' '
    je      .same
    xor     r9d, r9d                    ;the space is gone
    cmp     al, 10
    je      .same
    cmp     al, 9
    je      .same
    cmp     al, 13
    jne     malformed
.same:
    test    r12, r12
    jz      malformed
    test    r13, r13
    jz      malformed
    mov     r14b, 3                     ;the last line was in both
    call    add_old
    call    add_new
    dec     r12
    dec     r13
    jmp     .line_done
.cut_short:                             ;empty lines may be lost at the end
    cmp     r12, r13
    jne     malformed
    cmp     r12, 3
    ja      malformed
.lost:
    mov     edx, 1
    mov     rsi, util_nl
    xor     r8d, r8d
    xor     r9d, r9d
    call    add_old
    call    add_new
    dec     r12
    jnz     .lost
    jmp     .unified_end
.minus:
    test    r12, r12
    jz      malformed
    mov     r14b, 1
    call    add_old
    dec     r12
    jmp     .line_done
.plus:
    test    r13, r13
    jz      malformed
    mov     r14b, 2
    call    add_new
    dec     r13
.line_done:
    inc     qword [here]
    jmp     .line
.no_newline:
    call    .cut
    jmp     .line_done
.unified_end:
    call    unended
    jne     .unified_first
    call    .cut
.unified_first:
    cmp     qword [nold], 1             ;for no lines it is the one before
    adc     qword [old_first], 0
    cmp     qword [nnew], 1
    adc     qword [new_first], 0
    jmp     .read
.cut:
    test    r14b, 1
    jz      .cut_new
    call    cut_old
.cut_new:
    test    r14b, 2
    jz      .cut_out
    jmp     cut_new
.cut_out:
    ret
.counted:                               ;"1,2" -> rax, rcx; "1" has a 1 for rcx
    call    number
    jc      malformed
    mov     ecx, 1
    cmp     byte [rsi], ','
    jne     .cut_out
    push    rax
    inc     rsi
    call    number
    jc      malformed
    mov     rcx, rax
    pop     rax
    ret

.context:
    call    peek
    jc      .none
    cmp     rdx, 15
    jb      .none
    mov     rdi, s_stars
    mov     ecx, 15
    repe    cmpsb
    jne     .none
    inc     qword [here]
    call    peek
    jc      malformed
    cmp     dword [rsi], "*** "
    jne     malformed
    add     rsi, 4
    call    .from_to
    mov     [old_first], r12
    inc     qword [here]
.old_part:
    call    peek
    jc      malformed
    cmp     rdx, 4
    jb      .old_text
    cmp     dword [rsi], "--- "
    je      .new_part
.old_text:
    call    .marked
    jc      malformed
    cmp     al, '+'
    je      malformed
    call    add_old
    inc     qword [here]
    call    unended
    jne     .old_part
    call    cut_old
    jmp     .old_part
.new_part:
    add     rsi, 4
    call    .from_to
    mov     [new_first], r12
    inc     qword [here]
    sub     r13, r12
    test    r12, r12
    jz      .new_part_line              ;"0" is for no lines
    inc     r13
.new_part_line:
    test    r13, r13
    jle     .parts
    call    peek
    jc      .parts
    call    .marked
    jc      .parts
    cmp     byte [rsi], 10              ;not when there may be no lines
    jne     .new_part_mark
    cmp     r13, 1
    jne     .new_part_mark
    cmp     qword [nnew], 0
    je      .parts
.new_part_mark:
    cmp     al, '-'
    je      malformed
    call    add_new
    inc     qword [here]
    dec     r13
    call    unended
    jne     .new_part_line
    call    cut_new
    jmp     .new_part_line
.parts:                                 ;one that has no changes is left out
    cmp     qword [nold], 0
    jne     .copy_old
    mov     rsi, [new]
    mov     rcx, [nnew]
    mov     rdi, [old]
    call    .copy
    mov     [nold], rax
.copy_old:
    cmp     qword [nnew], 0
    jne     .unified_first
    mov     rsi, [old]
    mov     rcx, [nold]
    mov     rdi, [new]
    call    .copy
    mov     [nnew], rax
    jmp     .unified_first
.copy:                                  ;the lines in common
    xor     eax, eax
    test    rcx, rcx
    jz      .copied
.copy_line:
    cmp     qword [rsi + line.changed], 0
    jne     .copy_next
    inc     rax
    mov     rdx, [rsi + line.text]
    mov     [rdi + line.text], rdx
    mov     rdx, [rsi + line.len]
    mov     [rdi + line.len], rdx
    mov     qword [rdi + line.changed], 0
    add     rdi, line.size_of
.copy_next:
    add     rsi, line.size_of
    dec     rcx
    jnz     .copy_line
.copied:
    ret
.from_to:                               ;"1,2" -> r12, r13
    call    number
    jc      malformed
    mov     r12, rax
    mov     r13, rax
    cmp     byte [rsi], ','
    jne     .copied
    inc     rsi
    call    number
    jc      malformed
    mov     r13, rax
    ret
.marked:                                ;the mark al, and r8 and r9 for add_old
    mov     al, [rsi]
    mov     r9d, 2
    xor     r8d, r8d
    cmp     al, 10
    je      .bare
    cmp     rdx, 2
    jb      .unmarked
    cmp     byte [rsi + 1], ' '
    je      .mark
    cmp     byte [rsi + 1], 9
    jne     .unmarked
.mark:
    cmp     al, ' '
    je      .is_marked
    mov     r8d, 1
    cmp     al, '!'
    je      .is_marked
    cmp     al, '-'
    je      .is_marked
    cmp     al, '+'
    je      .is_marked
.unmarked:
    stc
    ret
.bare:
    xor     r9d, r9d
.is_marked:
    clc
    ret

.none:
    stc
    jmp     .out
.read:
    call    note_context
    cmp     byte [reverse], 0
    je      .forward
    call    swap_hunk
.forward:
    clc
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; swap_hunk: exchange old and new
swap_hunk:
    mov     rax, [old]
    xchg    rax, [new]
    mov     [old], rax
    mov     rax, [nold]
    xchg    rax, [nnew]
    mov     [nold], rax
    mov     rax, [old_first]
    xchg    rax, [new_first]
    mov     [old_first], rax
    ret

; add_old, add_new: line rsi, rdx without its first r9 bytes; r8 = 1 for a
; change. All registers but rax and rcx stay as they are
add_old:
    mov     rcx, [nold]
    inc     qword [nold]
    lea     rcx, [rcx + rcx*2]
    shl     rcx, 3
    add     rcx, [old]
    jmp     add_line
add_new:
    mov     rcx, [nnew]
    inc     qword [nnew]
    lea     rcx, [rcx + rcx*2]
    shl     rcx, 3
    add     rcx, [new]
add_line:
    lea     rax, [rsi + r9]
    mov     [rcx + line.text], rax
    mov     rax, rdx
    sub     rax, r9
    mov     [rcx + line.len], rax
    mov     [rcx + line.changed], r8
    cmp     byte [strip_cr], 0
    je      .out
    cmp     rax, 2
    jb      .out
    add     rax, [rcx + line.text]
    cmp     word [rax - 2], 0x0a0d
    jne     .out
    mov     byte [rax - 2], 10
    dec     qword [rcx + line.len]
.out:
    ret

; unended: ZF set when line [here] is "\ No newline ...", which is passed then
unended:
    call    peek
    jc      .no
    cmp     byte [rsi], '\'
    jne     .out
    inc     qword [here]
    cmp     eax, eax
.out:
    ret
.no:
    or      eax, 1
    ret

; cut_old, cut_new: take the newline off the last line
cut_old:
    mov     rcx, [nold]
    mov     rax, [old]
    jmp     cut_line
cut_new:
    mov     rcx, [nnew]
    mov     rax, [new]
cut_line:
    test    rcx, rcx
    jz      .out
    lea     rcx, [rcx + rcx*2 - 3]
    lea     rcx, [rax + rcx*8]
    mov     rax, [rcx + line.len]
    test    rax, rax
    jz      .out
    dec     rax
    add     rax, [rcx + line.text]
    cmp     byte [rax], 10
    jne     .out
    dec     qword [rcx + line.len]
.out:
    ret

; note_context: count the lines of context before and after the changes
note_context:
    mov     rcx, [nold]
    cmp     rcx, [nnew]
    cmova   rcx, [nnew]                 ;it is in both
    mov     rsi, [old]
    mov     rdi, [new]
    xor     eax, eax
.before:
    cmp     rax, rcx
    jae     .counted
    cmp     qword [rsi + line.changed], 0
    jne     .counted
    cmp     qword [rdi + line.changed], 0
    jne     .counted
    add     rsi, line.size_of
    add     rdi, line.size_of
    inc     rax
    jmp     .before
.counted:
    mov     [prefix_len], rax
    mov     rsi, [nold]
    lea     rsi, [rsi + rsi*2]
    shl     rsi, 3
    add     rsi, [old]
    mov     rdi, [nnew]
    lea     rdi, [rdi + rdi*2]
    shl     rdi, 3
    add     rdi, [new]
    xor     eax, eax
.after:
    cmp     rax, rcx
    jae     .out
    sub     rsi, line.size_of
    sub     rdi, line.size_of
    cmp     qword [rsi + line.changed], 0
    jne     .out
    cmp     qword [rdi + line.changed], 0
    jne     .out
    inc     rax
    jmp     .after
.out:
    mov     [suffix_len], rax
    ret

; ---------------------------------------------------------------------------
; Which file is it?
; ---------------------------------------------------------------------------
; look: rdi = name -> [stat_buf], rax < 0 if it does not exist
look:
    mov     esi, stat_buf
    mov     eax, SYS_LSTAT
    syscall
    test    rax, rax
    ret

; strip_name: the name rdi without what -p takes off -> rax, 0 if it has not
; that many
strip_name:
    mov     rax, rdi
    mov     rcx, [strip]
    test    rcx, rcx
    js      .base
.next:
    test    rcx, rcx
    jz      .out
.char:
    mov     dl, [rax]
    test    dl, dl
    jz      .none
    inc     rax
    cmp     dl, '/'
    jne     .char
.more:
    cmp     byte [rax], '/'
    jne     .taken
    inc     rax
    jmp     .more
.taken:
    dec     rcx
    jmp     .next
.base:
    cmp     byte [rdi], 0
    je      .out
    cmp     byte [rdi], '/'
    lea     rdi, [rdi + 1]
    cmove   rax, rdi
    jmp     .base
.none:
    xor     eax, eax
.out:
    ret

; is_dangerous: ZF set when the name rsi leads out of this directory
is_dangerous:
    cmp     byte [rsi], '/'
    je      .out
.part:
    cmp     word [rsi], ".."
    jne     .skip
    cmp     byte [rsi + 2], '/'
    je      .out
    cmp     byte [rsi + 2], 0
    je      .out
.skip:
    lodsb
    test    al, al
    jz      .no
    cmp     al, '/'
    jne     .skip
    jmp     .part
.no:
    or      eax, 1
.out:
    ret

; choose_file: set [target], or 0 for none
choose_file:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    mov     rax, [operand]
    test    rax, rax
    jnz     .chosen
    mov     rax, [names]                ;Index: is for those without names
    or      rax, [names + 8]
    jz      .use_index
    mov     qword [names + 16], 0
.use_index:
    xor     ebx, ebx
.strip:                                 ;the names as they are here
    mov     rdi, [names + rbx*8]
    test    rdi, rdi
    jz      .next_strip
    mov     rsi, s_null
    call    streq
    je      .no_name
    call    strip_name
    mov     [names + rbx*8], rax
    test    rax, rax
    jz      .next_strip
    cmp     byte [rax], 0
    je      .no_name
    mov     rsi, rax
    call    is_dangerous
    jne     .next_strip
    mov     rsi, s_danger
    call    say
    mov     rsi, [names + rbx*8]
    call    say_name
    mov     rsi, util_nl
    call    say
.no_name:
    mov     qword [names + rbx*8], 0
.next_strip:
    inc     ebx
    cmp     ebx, 3
    jb      .strip
    call    .best
    test    rax, rax
    jnz     .chosen
    cmp     word [absent], 0            ;would it create one, or remove one?
    je      .none
    movzx   ecx, byte [reverse]
    cmp     byte [absent + rcx], 0
    jne     .create
    mov     rax, [names + 8]
    test    rax, rax
    jnz     .chosen
.create:
    inc     byte [creating]             ;then where most directories exist
    call    .best
    dec     byte [creating]
    jmp     .chosen
.none:
    xor     eax, eax
.chosen:
    test    rax, rax
    jz      .out
    mov     rsi, rax
    mov     edi, target_text
    mov     ecx, NAME_CAP - 1
    mov     rax, rdi
.copy:
    mov     dl, [rsi]
    mov     [rdi], dl
    inc     rsi
    inc     rdi
    test    dl, dl
    jz      .out
    dec     ecx
    jnz     .copy
    mov     byte [rdi], 0
.out:
    mov     [target], rax
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret
.best:                                  ;the best name of a file -> rax
    xor     r12d, r12d
    xor     ebx, ebx
.exists:
    mov     rdi, [names + rbx*8]
    test    rdi, rdi
    jz      .next_exists
    xor     r11d, r11d
    cmp     byte [creating], 0
    jne     .directories
    call    look
    js      .next_exists
    xor     r11d, r11d
.measured_dirs:
    mov     rsi, [names + rbx*8]
    call    .measure
    test    r12, r12
    jz      .better
    cmp     r8, r13
    ja      .next_exists
    jb      .better
    cmp     r9, r14
    ja      .next_exists
    jb      .better
    cmp     r10, r15
    jae     .next_exists
.better:
    mov     r12, [names + rbx*8]
    mov     r13, r8
    mov     r14, r9
    mov     r15, r10
.next_exists:
    inc     ebx
    cmp     ebx, 3
    jb      .exists
    mov     rax, r12
    ret
.directories:                           ;count those that are missing
    mov     byte [missing_dirs], 0
.directory:
    inc     rdi
    mov     al, [rdi]
    test    al, al
    jz      .counted_dirs
    cmp     al, '/'
    jne     .directory
    mov     byte [rdi], 0
    push    rdi
    mov     rdi, [names + rbx*8]
    call    look
    pop     rdi
    mov     byte [rdi], '/'
    jns     .directory
    inc     byte [missing_dirs]
    jmp     .directory
.counted_dirs:
    movzx   r11d, byte [missing_dirs]
    shl     r11, 32                     ;more important than the rest
    jmp     .measured_dirs
.measure:                               ;name rsi -> r8 = directories, r9 = length
    xor     r8d, r8d                    ;without them, r10 = length
    xor     r9d, r9d
    xor     r10d, r10d
.measure_char:
    lodsb
    test    al, al
    jz      .measured
    inc     r9
    inc     r10
    cmp     al, '/'
    jne     .measure_char
    inc     r8
    xor     r9d, r9d
    jmp     .measure_char
.measured:
    add     r8, r11
    ret

; ---------------------------------------------------------------------------
; apply_patch: all hunks for one file
; ---------------------------------------------------------------------------
apply_patch:
    push    rbx
    push    r12
    xor     eax, eax
    mov     [frozen], rax
    mov     [offset], rax
    mov     [grown], rax
    mov     [hunk], rax
    mov     [failed], rax
    mov     [applied], rax
    mov     [out_size], rax
    mov     [rejects_len], rax
    mov     [src], rax
    mov     [src_len], rax
    mov     [src_count], rax
    mov     [absent], ax
    mov     [anyway], al
    mov     [skip_file], al
    mov     [skip_rest], al
    mov     [missing], al
    mov     al, [opt_reverse]
    mov     [reverse], al
    mov     rax, [here]
    inc     rax
    mov     [first_line], rax
    cmp     byte [kind], KIND_ED
    je      .choose
    call    read_hunk
    jc      malformed
    movzx   ebx, byte [reverse]         ;does it say that a file is empty?
    mov     rax, [old_first]
    mov     rcx, [nold]
    call    .check
    xor     ebx, 1
    mov     rax, [new_first]
    mov     rcx, [nnew]
    call    .check
.choose:
    call    choose_file
    cmp     qword [target], 0
    jne     .file
    call    ask_file
    jc      .skip
.file:
    call    open_target
    jc      .skip
    cmp     byte [kind], KIND_ED
    je      .ed
    call    maybe_reversed
    cmp     byte [skip_file], 0
    jne     .skip
    call    announce
    mov     rdi, [src_len]              ;room for the result
    call    diff_size
    add     rdi, rax
    add     rdi, [diff_count]
    cmp     qword [define_name], 0
    je      .room
    mov     rsi, [define_name]
    call    length
    add     rax, 32
    imul    rax, [diff_count]
    lea     rdi, [rdi + rax*2]
.room:
    add     rdi, 16
    push    rdi
    call    xalloc
    mov     [out_text], rax
    call    diff_size                   ;and for the rejects
    mov     rcx, [diff_count]
    imul    rcx, 200
    lea     rdi, [rax*4 + rcx + 3 * NAME_CAP]
    push    rdi
    call    xalloc
    mov     [rejects], rax
.hunk:
    call    apply_hunk
    call    read_hunk
    jnc     .hunk
    mov     rax, [src_count]            ;the rest of the file
    call    copy_until
    call    save_result
    call    summary
    call    save_rejects
    pop     rsi
    mov     rdi, [rejects]
    call    free_memory
    pop     rsi
    mov     rdi, [out_text]
    call    free_memory
.done:
    mov     rax, [src_lines]
    mov     rcx, [src_count]
    call    free_lines
    mov     rdi, [src]
    mov     rsi, [slurp_cap]
    call    free_memory
    pop     r12
    pop     rbx
    ret
.ed:
    call    announce
    call    run_script
    jmp     .done
.skip:                                  ;read all hunks of it nevertheless
    cmp     byte [kind], KIND_ED
    je      .skip_script
.count:
    inc     qword [hunk]
    inc     qword [failed]
    call    read_hunk
    jnc     .count
    call    summary
    pop     r12
    pop     rbx
    ret
.skip_script:
    call    script_line
    jnc     .skip_script
    or      byte [failure], 1
    pop     r12
    pop     rbx
    ret

.check:                                 ;the first of rcx lines is number rax
    cmp     byte [kind], KIND_NORMAL
    je      .checked
    test    rcx, rcx
    jnz     .checked
    cmp     rax, 1                      ;one more than in the diff
    jne     .checked
    mov     byte [absent + rbx], 1
    call    is_absent
    jne     .checked
    mov     byte [absent + rbx], 2
.checked:
    ret

; diff_size: rax = bytes in the diff
diff_size:
    mov     rax, [diff_count]
    test    rax, rax
    jz      .out
    lea     rax, [rax + rax*2 - 3]
    shl     rax, 3
    add     rax, [diff_lines]
    mov     rcx, rax
    mov     rax, [rcx + line.text]
    add     rax, [rcx + line.len]
    mov     rcx, [diff_lines]
    sub     rax, [rcx + line.text]
.out:
    ret

; length: of the string rsi -> rax
length:
    xor     eax, eax
.next:
    cmp     byte [rsi + rax], 0
    je      .out
    inc     rax
    jmp     .next
.out:
    ret

; ask_file: which file is it? CF set to skip this patch
ask_file:
    mov     rsi, s_no_file
    call    note
    mov     rax, [first_line]
    call    note_num
    mov     rsi, util_nl
    call    note
    cmp     byte [opt_force], 0
    jne     .no_question
    cmp     byte [opt_batch], 0
    jne     .no_question
.again:
    mov     rsi, s_ask_file
    call    ask
    test    al, al
    jz      .none
    mov     rdi, answer
    call    look
    jns     .found
    mov     rdi, answer
    call    say_errno
.none:
    mov     rsi, s_ask_skip
    call    ask
    or      al, 32
    cmp     al, 'n'
    je      .again
.skip:
    mov     rsi, s_skipping
    call    note
    stc
    ret
.no_question:
    mov     rsi, s_none
    call    note
    jmp     .skip
.found:
    mov     rsi, answer
    mov     edi, target_text
    mov     [target], rdi
    mov     ecx, NAME_CAP - 1
    rep     movsb
    clc
    ret

; open_target: read the file. CF set after an error
open_target:
    mov     rdi, [target]
    call    look
    jns     .there
    cmp     rax, -ENOENT
    jne     .failed
    mov     byte [missing], 1
    xor     edx, edx
    mov     rsi, util_nl
    mov     qword [slurp_cap], 0
    jmp     .split
.there:
    mov     eax, [stat_buf + ST_MODE]
    and     eax, S_IFMT
    cmp     eax, S_IFREG
    jne     .irregular
    mov     rdi, [target]
    call    load
    js      .failed
    mov     [src], rax
    mov     [src_len], rdx
    mov     rsi, rax
.split:
    call    split
    mov     [src_lines], rax
    mov     [src_count], rcx
    clc
    ret
.irregular:
    call    out_flush
    mov     rsi, util_prog
    call    err_str
    mov     rsi, util_colon
    call    err_str
    mov     rsi, [target]
    call    err_str
    mov     rsi, util_colon
    call    err_str
    mov     rsi, s_regular
    call    err_str
    mov     rsi, util_nl
    call    err_str
    jmp     .bad
.failed:
    mov     rdi, [target]
    call    say_errno
.bad:
    or      byte [failure], 1
    stc
    ret

announce:
    mov     rsi, s_patching
    cmp     byte [opt_dry], 0
    je      .say
    mov     rsi, s_checking
.say:
    call    note
    cmp     byte [opt_quiet], 0
    jne     .out
    mov     rsi, [out_name]
    test    rsi, rsi
    jnz     .other
    mov     rsi, [target]
    call    say_name
.end:
    mov     rsi, util_nl
    jmp     say
.other:
    call    say_name
    mov     rsi, s_read_from
    call    say
    mov     rsi, [target]
    call    say_name
    mov     rsi, s_paren_nl
    jmp     say
.out:
    ret

; maybe_reversed: a file that would be created can't be there, and one that
; would be removed has to
maybe_reversed:
    push    rbx
    xor     eax, eax
    cmp     qword [src_len], 0
    sete    al                          ;1 if it is empty
    movzx   ebx, al
    movzx   ecx, byte [reverse]
    xor     ecx, eax
    xor     eax, 1
    cmp     al, [absent + rcx]
    jae     .out
    mov     rsi, s_next
    call    say
    cmp     byte [reverse], 0
    je      .forward
    mov     rsi, s_reversed
    call    say
.forward:
    mov     rsi, s_would
    call    say
    mov     rsi, s_delete
    cmp     byte [missing], 0
    jne     .what
    mov     rsi, s_empty_out
    test    ebx, ebx
    jnz     .what
    mov     rsi, s_create
.what:
    call    say
    mov     rsi, s_the_file
    call    say
    mov     rsi, [target]
    call    say_name
    mov     rsi, s_which
    call    say
    mov     rsi, s_not_there
    cmp     byte [missing], 0
    jne     .why
    mov     rsi, s_is_empty
    test    ebx, ebx
    jnz     .why
    mov     rsi, s_exists
.why:
    call    say
    mov     rsi, s_bang
    call    ok_to_reverse
    jne     .out
    xor     byte [reverse], 1
    call    swap_hunk
.out:
    mov     al, [skip_rest]             ;that is for the whole file, then
    mov     [skip_file], al
    pop     rbx
    ret

; ok_to_reverse: say rsi and find out what to do. ZF set when the patch should
; be reversed
ok_to_reverse:
    cmp     byte [opt_quiet], 0
    je      .say
    cmp     byte [opt_forward], 0
    jne     .say
    cmp     byte [opt_force], 0
    jne     .quiet
.say:
    call    say
    mov     rsi, s_blanks
    call    say
.quiet:
    cmp     byte [opt_forward], 0
    jne     .forward
    cmp     byte [opt_force], 0
    jne     .force
    cmp     byte [opt_batch], 0
    jne     .batch
    mov     rsi, s_ask_R
    cmp     byte [reverse], 0
    je      .ask
    mov     rsi, s_ask_no_R
.ask:
    call    ask
    or      al, 32
    cmp     al, 'y'
    je      .out
    mov     rsi, s_ask_any
    call    ask
    or      al, 32
    cmp     al, 'y'
    je      .anyway
.forward:
    mov     rsi, s_skipping
    cmp     byte [opt_forward], 0
    je      .asked
    call    say
    jmp     .skipped
.asked:
    call    note
.skipped:
    mov     byte [skip_rest], 1
    jmp     .no
.force:
    mov     rsi, s_anyway
    call    note
.anyway:
    mov     byte [anyway], 1
.no:
    or      eax, 1
.out:
    ret
.batch:
    mov     rsi, s_assuming
    cmp     byte [reverse], 0
    je      .assume
    mov     rsi, s_ignoring
.assume:
    call    say
    cmp     eax, eax
    ret

; ---------------------------------------------------------------------------
; apply_hunk: find the place for it, and make the changes. rbx = fuzz, r12 = line
; ---------------------------------------------------------------------------
apply_hunk:
    push    rbx
    push    r12
    push    r13
    inc     qword [hunk]
    xor     ebx, ebx
    xor     r12d, r12d
    mov     r13, [prefix_len]           ;most lines that can be left out
    cmp     r13, [suffix_len]
    cmovb   r13, [suffix_len]
    cmp     r13, [max_fuzz]
    cmova   r13, [max_fuzz]
.fuzz:
    cmp     byte [skip_rest], 0
    jne     .located
    call    locate
    mov     r12, rax
    test    rax, rax
    jnz     .located
    cmp     qword [hunk], 1             ;the other way round?
    jne     .more
    cmp     byte [anyway], 0
    jne     .more
    cmp     byte [opt_force], 0
    jne     .more
    mov     al, [reverse]
    cmp     al, [opt_reverse]
    jne     .more
    call    swap_hunk
    call    locate
    mov     r12, rax
    test    rax, rax
    jz      .swap_back
    mov     rsi, s_looks
    cmp     byte [reverse], 0
    je      .ask
    mov     rsi, s_looks_un
.ask:
    mov     qword [offset], 0
    call    ok_to_reverse
    jne     .not_reversed
    xor     byte [reverse], 1
    call    locate
    mov     r12, rax
    jmp     .located
.not_reversed:
    xor     r12d, r12d
.swap_back:
    call    swap_hunk
    cmp     byte [skip_rest], 0
    jne     .located
.more:
    inc     rbx
    cmp     rbx, r13
    jbe     .fuzz
.located:
    test    r12, r12
    jz      .failed
    lea     rax, [r12 - 1]
    cmp     rax, [frozen]
    jb      .failed
    cmp     rax, [src_count]
    ja      .failed
    inc     qword [applied]
    push    rax
    mov     rdi, r12
    add     rdi, [grown]
    call    .report
    pop     rax
    call    copy_until
    call    change
    mov     rax, [nnew]
    sub     rax, [nold]
    add     [grown], rax
    jmp     .out
.failed:
    inc     qword [failed]
    cmp     byte [skip_rest], 0
    jne     .rejected
    mov     rdi, [old_first]
    add     rdi, [grown]
    mov     rax, s_failed_at
    call    .number
    mov     rsi, s_dot_nl
    call    note
.rejected:
    call    reject
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret
.number:                                ;"Hunk #1 ... at 2"
    push    rax
    push    rdi
    mov     rsi, s_hunk
    call    note
    mov     rax, [hunk]
    call    note_num
    pop     rdi
    pop     rsi
    push    rdi
    call    note
    pop     rax
    jmp     note_num
.report:                                ;where it was, if not where expected
    mov     rax, rbx
    or      rax, [offset]
    jz      .reported
    mov     rax, s_succeeded
    call    .number
    test    rbx, rbx
    jz      .no_fuzz
    mov     rsi, s_with_fuzz
    call    note
    mov     rax, rbx
    call    note_num
.no_fuzz:
    mov     rax, [offset]
    test    rax, rax
    jz      .reported_end
    mov     rsi, s_offset
    call    note
    mov     rax, [offset]
    test    rax, rax
    jns     .positive
    mov     rsi, s_dash
    call    note
    mov     rax, [offset]
    neg     rax
.positive:
    call    note_num
    mov     rsi, s_line
    call    note
    cmp     qword [offset], 1
    je      .one
    mov     byte [answer], 's'
    mov     byte [answer + 1], 0
    mov     rsi, answer
    call    note
.one:
    mov     byte [answer], ')'
    mov     byte [answer + 1], 0
    mov     rsi, answer
    call    note
.reported_end:
    mov     rsi, s_dot_nl
    jmp     note
.reported:
    ret

; locate: the place for the hunk without rbx lines of context -> rax = number of
; the line, or 0. [offset] is changed when it fits. r12 = the first guess,
; r13 = lines to leave out before, r14 = after, r15 = how far to go
locate:
    push    rbp
    push    r12
    push    r13
    push    r14
    push    r15
    mov     r12, [old_first]
    add     r12, [offset]
    cmp     qword [nold], 0             ;nothing to compare
    je      .here
    mov     rax, [prefix_len]
    mov     rcx, [suffix_len]
    mov     rdx, rax
    cmp     rdx, rcx
    cmovb   rdx, rcx                    ;less context on one side means that
    mov     r13, rbx                    ;the file begins or ends there
    add     r13, rax
    sub     r13, rdx
    mov     r14, rbx
    add     r14, rcx
    sub     r14, rdx
    test    r13, r13
    jns     .not_first
    cmp     qword [old_first], 1
    jg      .not_first
    test    r14, r14                    ;at the beginning
    jns     .begin
    mov     rax, [nold]                 ;and at the end
    cmp     rax, [src_count]
    jne     .no
    xor     r14d, r14d
.begin:
    xor     r13d, r13d
    mov     eax, 1
    call    fits
    jne     .no
    mov     eax, 1
    jmp     .yes
.not_first:
    test    r13, r13
    jns     .not_begin
    xor     r13d, r13d
.not_begin:
    test    r14, r14
    jns     .search
    xor     r14d, r14d                  ;at the end
    mov     rax, [src_count]
    sub     rax, [nold]
    inc     rax
    cmp     rax, 0
    jle     .no
    push    rax
    call    fits
    pop     rax
    jne     .no
    jmp     .yes
.search:
    xor     ebp, ebp
    mov     r15, r12                    ;as far as the file goes
    mov     rax, [src_count]
    inc     rax
    sub     rax, r12
    cmp     r15, rax
    cmovl   r15, rax
.next:
    cmp     rbp, r15
    jg      .no
    lea     rax, [r12 + rbp]
    call    fits
    je      .after
    mov     rax, r12
    sub     rax, rbp
    call    fits
    je      .before
    inc     rbp
    jmp     .next
.after:
    lea     rax, [r12 + rbp]
    jmp     .yes
.before:
    mov     rax, r12
    sub     rax, rbp
.yes:
    mov     rcx, rax
    sub     rcx, [old_first]
    mov     [offset], rcx
    jmp     .out
.here:
    movzx   eax, byte [reverse]         ;a new file, but it is there
    cmp     byte [absent + rax], 2
    jne     .insert
    cmp     qword [src_count], 0
    jne     .no
.insert:
    mov     rax, [src_count]            ;not after the end
    inc     rax
    cmp     r12, rax
    jg      .yes
    mov     rax, r12
    test    rax, rax
    jg      .out
.no:
    xor     eax, eax
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbp
    ret

; fits: ZF set when the old lines, but r13 at the beginning and r14 at the end,
; are those from line rax on
fits:
    push    rbx
    push    r12
    push    rbp
    dec     rax
    cmp     rax, [frozen]
    jl      .no
    mov     rbp, [nold]
    sub     rbp, r14
    lea     rcx, [rax + rbp]
    cmp     rcx, [src_count]
    jg      .no
    sub     rbp, r13                    ;how many to compare
    add     rax, r13
    lea     rbx, [rax + rax*2]
    shl     rbx, 3
    add     rbx, [src_lines]
    lea     r12, [r13 + r13*2]
    shl     r12, 3
    add     r12, [old]
.next:
    test    rbp, rbp
    jle     .yes
    mov     rsi, [rbx + line.text]
    mov     rdi, [r12 + line.text]
    mov     rcx, [rbx + line.len]
    cmp     byte [opt_blank], 0
    jne     .loosely
    cmp     rcx, [r12 + line.len]
    jne     .no
    cmp     rcx, rcx
    repe    cmpsb
    jne     .no
.same:
    add     rbx, line.size_of
    add     r12, line.size_of
    dec     rbp
    jmp     .next
.loosely:
    mov     rdx, [r12 + line.len]
    call    similar
    je      .same
.no:
    or      eax, 1
    jmp     .out
.yes:
    cmp     eax, eax
.out:
    pop     rbp
    pop     r12
    pop     rbx
    ret

; similar: ZF set when rsi, rcx is like rdi, rdx but for white space
similar:
    test    rcx, rcx
    jz      .cut
    cmp     byte [rsi + rcx - 1], 10
    jne     .cut
    dec     rcx
.cut:
    test    rdx, rdx
    jz      .next
    cmp     byte [rdi + rdx - 1], 10
    jne     .next
    dec     rdx
.next:
    test    rdx, rdx
    jz      .blank
    mov     al, [rdi]
    cmp     al, ' '
    je      .blank
    cmp     al, 9
    je      .blank
    test    rcx, rcx
    jz      .no
    cmp     al, [rsi]
    jne     .no
    inc     rsi
    inc     rdi
    dec     rcx
    dec     rdx
    jmp     .next
.blank:
    test    rdx, rdx
    jz      .blanks
    mov     al, [rdi]
    cmp     al, ' '
    je      .skip
    cmp     al, 9
    jne     .blanks
.skip:
    inc     rdi
    dec     rdx
    jmp     .blank
.blanks:
    test    rcx, rcx
    jz      .end
    mov     al, [rsi]
    cmp     al, ' '
    je      .skip_text
    cmp     al, 9
    jne     .no
.skip_text:
    inc     rsi
    dec     rcx
    jz      .end
    mov     al, [rsi]
    cmp     al, ' '
    je      .skip_text
    cmp     al, 9
    je      .skip_text
    test    rdx, rdx
    jnz     .next
.end:
    cmp     rcx, rdx
    ret
.no:
    or      eax, 1
    ret

; ---------------------------------------------------------------------------
; Writing the result
; ---------------------------------------------------------------------------
; put: add rsi, rdx to the result. What was there last gets its newline
put:
    test    rdx, rdx
    jz      .out
    mov     rdi, [out_text]
    mov     rax, [out_size]
    test    rax, rax
    jz      .copy
    cmp     byte [rdi + rax - 1], 10
    je      .copy
    mov     byte [rdi + rax], 10
    inc     rax
.copy:
    add     rdi, rax
    add     rax, rdx
    mov     [out_size], rax
    mov     rcx, rdx
    rep     movsb
.out:
    ret

put_str:
    call    length
    mov     rdx, rax
    jmp     put

; put_line: the line at rbx
put_line:
    mov     rsi, [rbx + line.text]
    mov     rdx, [rbx + line.len]
    jmp     put

; copy_until: the lines of the file up to number rax
copy_until:
    push    rbx
    push    r12
    mov     r12, rax
    sub     r12, [frozen]
    jle     .out
    mov     rcx, [frozen]
    mov     [frozen], rax
    lea     rbx, [rcx + rcx*2]
    shl     rbx, 3
    add     rbx, [src_lines]
.next:
    call    put_line
    add     rbx, line.size_of
    dec     r12
    jnz     .next
.out:
    pop     r12
    pop     rbx
    ret

; change: write the hunk instead of the old lines after [frozen]. rbx = line,
; r12, r13 = old lines, r14, r15 = new ones. Lines of context are those of the
; file, which can be a bit different
change:
    push    rbx
    push    rbp
    push    r12
    push    r13
    push    r14
    push    r15
    call    hunk_ends
    imul    rax, [suffix_len], line.size_of
    sub     r13, rax                    ;the next hunk may want to use the lines
    sub     r15, rax                    ;after the last change, too
.next:
    cmp     r12, r13
    jae     .new
    cmp     qword [r12 + line.changed], 0
    jne     .old
.new:
    cmp     r14, r15
    jae     .no_new
    cmp     qword [r14 + line.changed], 0
    jne     .insert
.no_new:
    cmp     r12, r13
    jae     .out
    mov     rax, [frozen]
    inc     rax
    call    copy_until
    add     r12, line.size_of
    add     r14, line.size_of
    jmp     .next
.insert:
    mov     rsi, s_ifdef
    call    .condition
    xor     ebp, ebp
    jmp     .insert_line
.old:
    mov     rsi, s_ifndef
    call    .condition
.old_line:
    cmp     qword [define_name], 0
    je      .drop
    mov     rax, [frozen]
    inc     rax
    call    copy_until
    jmp     .dropped
.drop:
    inc     qword [frozen]
.dropped:
    add     r12, line.size_of
    cmp     r12, r13
    jae     .replaced
    cmp     qword [r12 + line.changed], 0
    jne     .old_line
.replaced:
    cmp     r14, r15
    jae     .end
    cmp     qword [r14 + line.changed], 0
    je      .end
    mov     rsi, s_else
    call    .text
.insert_line:
    mov     rbx, r14
    call    put_line
    add     r14, line.size_of
    cmp     r14, r15
    jae     .end
    cmp     qword [r14 + line.changed], 0
    jne     .insert_line
.end:
    mov     rsi, s_endif
    call    .text
    jmp     .next
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbp
    pop     rbx
    ret
.condition:
    cmp     qword [define_name], 0
    je      .nothing
    call    put_str
    mov     rsi, [define_name]
    call    length                      ;put would begin a new line
    mov     rcx, rax
    mov     rdi, [out_text]
    add     rdi, [out_size]
    rep     movsb
    mov     byte [rdi], 10
    inc     rdi
    sub     rdi, [out_text]
    mov     [out_size], rdi
.nothing:
    ret
.text:
    cmp     qword [define_name], 0
    jne     put_str
    ret

; hunk_ends: r12, r13 = the old lines, r14, r15 = the new ones
hunk_ends:
    mov     r12, [old]
    mov     r13, [nold]
    lea     r13, [r13 + r13*2]
    lea     r13, [r12 + r13*8]
    mov     r14, [new]
    mov     r15, [nnew]
    lea     r15, [r15 + r15*2]
    lea     r15, [r14 + r15*8]
    ret

; save_result: write the file, or remove it
save_result:
    mov     rdi, [out_name]
    test    rdi, rdi
    jz      .in_place
    cmp     byte [opt_dry], 0
    jne     .out
    mov     rdx, [out_text]
    mov     rcx, [out_size]
    mov     esi, [out_used]
    mov     qword [out_used], 1
    jmp     store
.in_place:
    cmp     byte [skip_rest], 0
    jne     .out
    movzx   eax, byte [reverse]         ;should it still exist?
    xor     eax, 1
    cmp     byte [absent + rax], 2
    je      .remove
    cmp     qword [applied], 0
    je      .out
    cmp     byte [opt_empty], 0
    je      .write
    cmp     qword [out_size], 0
    jne     .write
    jmp     .empty
.remove:
    cmp     qword [out_size], 0
    je      .empty
    cmp     byte [opt_quiet], 0
    jne     .not_said
    mov     rsi, s_kept
    call    say
    mov     rsi, [target]
    call    say_name
    mov     rsi, s_differs
    call    say
.not_said:
    or      byte [failure], 1
    cmp     qword [applied], 0
    je      .out
.write:
    cmp     byte [opt_dry], 0
    jne     .out
    call    back_up
    jc      .out
    cmp     byte [missing], 0
    je      .exists
    mov     rdi, [target]
    call    make_parents
.exists:
    mov     rdi, [target]
    xor     esi, esi
    mov     rdx, [out_text]
    mov     rcx, [out_size]
    jmp     store
.empty:
    cmp     byte [opt_dry], 0
    jne     .out
    call    back_up
    jc      .out
    cmp     byte [missing], 0
    jne     .out
    mov     rdi, [target]
    jmp     remove_file
.out:
    ret

; back_up: keep the original with -b, but only the first one. CF set after an
; error
back_up:
    push    rbx
    cmp     byte [opt_backup], 0
    je      .fine
    mov     edi, scratch
    mov     rsi, [prefix]
    test    rsi, rsi
    jz      .name
    call    copy_name
.name:
    mov     rsi, [target]
    call    copy_name
    mov     rsi, [suffix]
    call    copy_name
    mov     rsi, scratch                ;was that done by an earlier patch?
    call    length
    lea     rbx, [rax + 1]
    mov     rdx, [kept]
.known:
    test    rdx, rdx
    jz      .new
    lea     rdi, [rdx + 8]
    mov     rsi, scratch
    push    rdx
    call    streq
    pop     rdx
    je      .fine
    mov     rdx, [rdx]
    jmp     .known
.new:
    lea     rdi, [rbx + 8]
    call    xalloc
    mov     rcx, [kept]
    mov     [rax], rcx
    mov     [kept], rax
    lea     rdi, [rax + 8]
    mov     rsi, scratch
    mov     rcx, rbx
    rep     movsb
    mov     rdi, scratch
    call    make_parents
    mov     rdi, scratch
    xor     esi, esi
    mov     rdx, [src]
    mov     rcx, [src_len]
    call    store
    jc      .out
    cmp     byte [missing], 0
    jne     .fine
    mov     rdi, scratch                ;with the same permissions
    mov     esi, [stat_buf + ST_MODE]
    and     esi, 0o7777
    mov     eax, SYS_CHMOD
    syscall
.fine:
    clc
.out:
    pop     rbx
    ret

section .bss
    kept        resq 1                  ;list of the copies made
section .text

; copy_name: the string rsi to rdi in [scratch], as far as there is room
copy_name:
    cmp     rdi, scratch + NAME_CAP * 2 - 1
    jae     .end
    lodsb
    stosb
    test    al, al
    jnz     copy_name
    dec     rdi
    ret
.end:
    mov     byte [rdi], 0
    ret

; ---------------------------------------------------------------------------
; Rejects
; ---------------------------------------------------------------------------
; keep, keep_str, keep_num: add rsi, rdx, the string rsi or the number rax
keep:
    mov     rdi, [rejects]
    add     rdi, [rejects_len]
    add     [rejects_len], rdx
    mov     rcx, rdx
    rep     movsb
    ret
keep_str:
    call    length
    mov     rdx, rax
    jmp     keep
keep_num:
    call    fmt_uint
    jmp     keep
keep_char:                              ;al
    mov     [answer], al
    mov     rsi, answer
    mov     edx, 1
    jmp     keep

; reject: add the hunk to the rejects, in the format of the diff; those of a
; normal one are written with context
reject:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    cmp     qword [rejects_len], 0
    jne     .headed
    mov     rsi, .stars
    mov     rdi, .minus
    cmp     byte [kind], KIND_UNIFIED
    jne     .heads
    mov     rsi, .minus
    mov     rdi, .plus
.heads:
    push    rdi
    call    keep_str
    movzx   ebx, byte [reverse]
    call    .name
    pop     rsi
    call    keep_str
    xor     ebx, 1
    call    .name
.headed:
    call    hunk_ends
    cmp     byte [kind], KIND_UNIFIED
    jne     .context
    mov     rsi, .at
    call    keep_str
    mov     rax, [old_first]
    add     rax, [grown]
    mov     rcx, [nold]
    call    .count
    mov     rsi, .at_plus
    call    keep_str
    mov     rax, [new_first]
    add     rax, [grown]
    mov     rcx, [nnew]
    call    .count
    mov     rsi, .at_end
    call    keep_str
.next:
    cmp     r12, r13
    jae     .new
    mov     al, '-'
    cmp     qword [r12 + line.changed], 0
    jne     .old
.new:
    cmp     r14, r15
    jae     .no_new
    cmp     qword [r14 + line.changed], 0
    je      .no_new
    mov     al, '+'
    call    keep_char
    mov     rbx, r14
    call    .text
    add     r14, line.size_of
    jmp     .next
.no_new:
    cmp     r12, r13
    jae     .out
    mov     al, ' '
    add     r14, line.size_of
.old:
    call    keep_char
    mov     rbx, r12
    call    .text
    add     r12, line.size_of
    jmp     .next

.context:
    mov     rsi, s_stars
    call    keep_str
    mov     rsi, util_nl
    call    keep_str
    mov     rsi, .stars
    call    keep_str
    mov     rax, [old_first]
    add     rax, [grown]
    mov     rcx, [nold]
    call    .from_to
    mov     rsi, .stars_end
    call    keep_str
    mov     al, '-'
    call    .half
    mov     rsi, .minus
    call    keep_str
    mov     rax, [new_first]
    add     rax, [grown]
    mov     rcx, [nnew]
    call    .from_to
    mov     rsi, .minus_end
    call    keep_str
    xchg    r12, r14
    xchg    r13, r15
    mov     al, '+'
    call    .half
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

.half:                                  ;lines r12 to r13, those of the other side
    push    rbp                         ;are r14 to r15; al = mark for changes
    push    r12
    push    r14
    push    rax
    mov     rdi, r12                    ;nothing when there are none
.any:
    cmp     rdi, r13
    jae     .half_out
    cmp     qword [rdi + line.changed], 0
    lea     rdi, [rdi + line.size_of]
    je      .any
.half_next:
    cmp     r12, r13
    jae     .half_out
    cmp     qword [r12 + line.changed], 0
    jne     .half_changed
.half_skip:                             ;go to the same line in the other one
    cmp     r14, r15
    jae     .half_same
    cmp     qword [r14 + line.changed], 0
    lea     r14, [r14 + line.size_of]
    jne     .half_skip
.half_same:
    mov     al, ' '
    call    .half_line
    jmp     .half_next
.half_changed:                          ;are there changes in both?
    mov     bpl, [rsp]
    cmp     r14, r15
    jae     .half_run
    cmp     qword [r14 + line.changed], 0
    je      .half_run
    mov     bpl, '!'
.half_run:
    mov     al, bpl
    call    .half_line
    cmp     r12, r13
    jae     .half_out
    cmp     qword [r12 + line.changed], 0
    jne     .half_run
    jmp     .half_next
.half_out:
    pop     rax
    pop     r14
    pop     r12
    pop     rbp
    ret
.half_line:
    call    keep_char
    mov     al, ' '
    call    keep_char
    mov     rbx, r12
    call    .text
    add     r12, line.size_of
    ret

.name:                                  ;of file ebx, as in the diff
    mov     rsi, [names + rbx*8]
    test    rsi, rsi
    jnz     .named
    mov     rsi, s_null
    mov     eax, ebx
    xor     al, [reverse]
    cmp     byte [absent + rbx], 2
    je      .named
    mov     rsi, [target]
.named:
    call    keep_str
    mov     rsi, [stamps + rbx*8]
    test    rsi, rsi
    jz      .stamped
    dec     rsi
    mov     rdi, rsi
.stamp:
    cmp     byte [rdi], 13
    je      .stamp_end
    cmp     byte [rdi], 10
    je      .stamp_end
    inc     rdi
    jmp     .stamp
.stamp_end:
    mov     rdx, rdi
    sub     rdx, rsi
    call    keep
.stamped:
    mov     rsi, util_nl
    jmp     keep_str
.count:                                 ;"1,2" from rax, rcx
    push    rcx
    cmp     rcx, 1
    sbb     rax, 0
    xor     edx, edx                    ;the file may have shrunk
    test    rax, rax
    cmovs   rax, rdx
    call    keep_num
    pop     rax
    cmp     rax, 1
    je      .counted
    push    rax
    mov     al, ','
    call    keep_char
    pop     rax
    jmp     keep_num
.from_to:
    lea     rcx, [rax + rcx - 1]
    cmp     rax, rcx
    jge     .last
    push    rcx
    call    keep_num
    mov     al, ','
    call    keep_char
    pop     rcx
.last:
    mov     rax, rcx
    jmp     keep_num
.text:                                  ;the line rbx
    mov     rsi, [rbx + line.text]
    mov     rdx, [rbx + line.len]
    call    keep
    mov     rdi, [rejects]
    add     rdi, [rejects_len]
    cmp     byte [rdi - 1], 10
    je      .counted
    mov     rsi, .unended
    jmp     keep_str
.counted:
    ret
section .rodata
.stars:
    db "*** ", 0
.minus:
    db "--- ", 0
.plus:
    db "+++ ", 0
.at:
    db "@@ -", 0
.at_plus:
    db " +", 0
.at_end:
    db " @@", 10, 0
.stars_end:
    db " ****", 10, 0
.minus_end:
    db " ----", 10, 0
.unended:
    db 10, "\ No newline at end of file", 10, 0
section .text

; reject_file: the name for the rejects -> rdi
reject_file:
    mov     rdi, [reject_name]
    test    rdi, rdi
    jnz     .out
    mov     edi, scratch
    mov     rsi, [out_name]
    test    rsi, rsi
    jnz     .name
    mov     rsi, [target]
.name:
    call    copy_name
    mov     rsi, s_rej
    call    copy_name
    mov     rdi, scratch
.out:
    ret

; summary: how many hunks did not fit
summary:
    mov     rax, [failed]
    test    rax, rax
    jz      .out
    or      byte [failure], 1
    call    say_num
    mov     rsi, s_out_of
    call    say
    mov     rax, [hunk]
    call    say_num
    mov     rsi, s_hunks
    call    say
    cmp     qword [hunk], 1
    je      .one
    mov     byte [answer], 's'
    mov     byte [answer + 1], 0
    mov     rsi, answer
    call    say
.one:
    mov     rsi, s_FAILED
    cmp     qword [rejects_len], 0
    je      .ignored
    cmp     byte [skip_rest], 0
    je      .what
.ignored:
    mov     rsi, s_ignored
.what:
    call    say
    cmp     qword [rejects_len], 0
    je      .end
    cmp     byte [opt_dry], 0
    jne     .end
    call    reject_file
    cmp     word [rdi], '-'
    je      .end
    push    rdi
    mov     rsi, s_saving
    call    say
    pop     rsi
    call    say_name
.end:
    mov     rsi, util_nl
    jmp     say
.out:
    ret

save_rejects:
    cmp     qword [rejects_len], 0
    je      .out
    cmp     byte [opt_dry], 0
    jne     .out
    call    reject_file
    cmp     word [rdi], '-'
    je      .out
    xor     esi, esi
    mov     rax, [reject_name]          ;for all files
    or      rax, [out_name]
    jz      .store
    mov     esi, [rej_used]
    mov     qword [rej_used], 1
.store:
    push    rdi
    push    rsi
    call    make_parents
    pop     rsi
    pop     rdi
    mov     rdx, [rejects]
    mov     rcx, [rejects_len]
    jmp     store
.out:
    ret

; ---------------------------------------------------------------------------
; Scripts for ed, with the commands that diff -e writes: a, c, d, i and s/.//
; ---------------------------------------------------------------------------
; script_line: pass the command at [here]. CF set when it is none. al = letter,
; r12, r13 = lines
script_line:
    call    peek
    jc      .no
    cmp     rdx, 6
    jne     .command
    cmp     dword [rsi], "s/./"
    jne     .command
    cmp     word [rsi + 4], 0x0a2f
    jne     .command
    inc     qword [here]
    mov     al, 's'
    clc
    ret
.command:
    mov     r12, [current]
    mov     r13, r12
    cmp     word [rsi], 0x0a61          ;"a" alone
    mov     al, 'a'
    je      .text
    call    range
    jc      .no
    cmp     byte [rsi], 10
    jne     .no
    cmp     al, 'd'
    je      .deleted
.text:
    push    rax
    mov     rax, [here]
    inc     rax
    mov     [text_first], rax
.line:
    inc     qword [here]
    call    peek
    jc      malformed
    cmp     word [rsi], 0x0a2e
    jne     .line
    pop     rax
.deleted:
    inc     qword [here]
    clc
    ret
.no:
    stc
    ret

section .bss
    current     resq 1                  ;line of ed
    text_first  resq 1                  ;the first line of text in the diff
    lines       resq 1                  ;the file as it is now
    lines_count resq 1
section .text

; run_script: do all commands, and write the file. rbx = where to insert, rbp =
; how many
run_script:
    push    rbx
    push    rbp
    push    r12
    push    r13
    cmp     byte [reverse], 0
    jne     .cannot
    mov     rdi, [src_count]
    add     rdi, [diff_count]
    lea     rdi, [rdi + rdi*2 + 3]
    shl     rdi, 3
    push    rdi
    call    xalloc
    mov     [lines], rax
    mov     rdi, rax
    mov     rsi, [src_lines]
    mov     rcx, [src_count]
    mov     [lines_count], rcx
    mov     [current], rcx
    lea     rcx, [rcx + rcx*2]
    rep     movsq
.next:
    mov     rbp, [here]
    call    script_line
    jc      .done
    cmp     al, 's'
    je      .first_character
    cmp     r13, [lines_count]
    ja      .range
    cmp     r12, r13
    ja      .range
    cmp     al, 'a'
    je      .append
    test    r12, r12
    jz      .range
    dec     r12                         ;it is about lines r12 to r13, from 0
    cmp     al, 'i'
    jne     .delete
    mov     rbx, r12
    jmp     .insert
.append:
    mov     rbx, r13
    jmp     .insert
.delete:
    push    rax
    mov     rdi, r12
    call    .address
    xchg    rdi, rax
    mov     rsi, r13
    call    .address_rsi
    mov     rcx, [lines_count]
    sub     rcx, r13
    lea     rcx, [rcx + rcx*2]
    rep     movsq
    sub     r13, r12
    sub     [lines_count], r13
    lea     rax, [r12 + 1]
    cmp     rax, [lines_count]
    cmova   rax, [lines_count]
    mov     [current], rax
    mov     rbx, r12
    pop     rax
    cmp     al, 'd'
    je      .next
.insert:
    mov     rbp, [here]                 ;after the "."
    dec     rbp
    sub     rbp, [text_first]
    mov     rax, rbx
    add     rax, rbp
    mov     [current], rax
    mov     rcx, [lines_count]          ;make room, from the end
    sub     rcx, rbx
    lea     rcx, [rcx + rcx*2]
    mov     rsi, [lines_count]
    call    .address_rsi
    lea     rdi, [rbp + rbp*2]
    lea     rdi, [rsi + rdi*8 - 8]
    sub     rsi, 8
    std
    rep     movsq
    cld
    add     [lines_count], rbp
    mov     rdi, rbx
    call    .address
    mov     rdi, rax
    mov     rsi, [text_first]
    lea     rsi, [rsi + rsi*2]
    shl     rsi, 3
    add     rsi, [diff_lines]
    lea     rcx, [rbp + rbp*2]
    rep     movsq
    jmp     .next
.first_character:                       ;".." was written for "."
    mov     rdi, [current]
    dec     rdi
    js      .range
    call    .address
    cmp     qword [rax + line.len], 1
    jbe     .next
    inc     qword [rax + line.text]
    dec     qword [rax + line.len]
    jmp     .next
.address:                               ;of line rdi -> rax
    lea     rax, [rdi + rdi*2]
    shl     rax, 3
    add     rax, [lines]
    ret
.address_rsi:
    lea     rsi, [rsi + rsi*2]
    shl     rsi, 3
    add     rsi, [lines]
    ret
.done:
    cmp     byte [opt_dry], 0
    jne     .free
    mov     rdi, [src_len]
    call    diff_size
    lea     rdi, [rdi + rax + 16]
    push    rdi
    call    xalloc
    mov     [out_text], rax
    mov     rbx, [lines]
    mov     r12, [lines_count]
.write:
    test    r12, r12
    jz      .written
    call    put_line
    add     rbx, line.size_of
    dec     r12
    jmp     .write
.written:
    mov     qword [applied], 1
    call    save_result
    pop     rsi
    mov     rdi, [out_text]
    call    free_memory
.free:
    pop     rsi
    mov     rdi, [lines]
    call    free_memory
    pop     r13
    pop     r12
    pop     rbp
    pop     rbx
    ret
.range:
    mov     [here], rbp
    mov     rdi, .bad_range
    call    say_error
    jmp     malformed
.cannot:
    die     2, "a script for ed cannot be reversed"
section .rodata
.bad_range:
    db "the script is not for this file", 0
section .text
