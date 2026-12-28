; src/mailx.asm -- mailx(1): send and read mail.
;
; Usage: mailx [-EiInv] [-s SUBJECT] [-c LIST] [-b LIST] [-a FIELD] [-r FROM] [-F] ADDRESS...
;        mailx [-iIHnN] [-u USER | -f [FILE]]
;        mailx -e [-u USER | -f [FILE]]
;
; Sending
;   The text is read from standard input. A user of this system gets it into
;   /var/mail/USER, and the caller into $MAIL if that is set. An address with
;   a "/" is a file that it is added to. Other addresses go to the program in the
;   variable sendmail, or /usr/sbin/sendmail. What cannot be sent is saved in
;   $HOME/dead.letter, or the variable DEAD.
;
; Reading
;   Without addresses, mailx shows the mailbox and takes commands; "help" lists
;   them. The commands, lists of messages, variables and the escapes with "~"
;   are those of POSIX. /etc/mail.rc and $MAILRC or $HOME/.mailrc are read first.
;
; A line of a text that starts with "From " would begin another message, so it
; gets a ">" in front, and so does one that has some of those already. A mailbox
; is locked with flock(2) while it changes, and gets its old size back when a
; message cannot be written completely. No MIME parts are taken apart.
;
; In this file, rbx is a message and r12 its number wherever one is handled.

    %include "include/sysdefs.inc"

    %define PROG "mailx"

    %include "include/util.inc"
    %include "include/slurp.inc"
    %include "include/permute.inc"
    %include "include/accounts.inc"
    %include "include/timezone.inc"
    %include "include/datefmt.inc"
    %include "include/mailbox.inc"

    %define SYS_FSTAT 5
    %define SYS_PWRITE 18
    %define SYS_DUP2 33
    %define SYS_FORK 57
    %define SYS_WAIT4 61
    %define SYS_UNAME 63
    %define SYS_FLOCK 73
    %define SYS_CHDIR 80
    %define SYS_MEMFD 319
    %define SYS_SIGACTION 13
    %define LOCK_EX 2
    %define SEEK_END 2
    %define TCGETS 0x5401
    %define TIOCGWINSZ 0x5413
    %define SIGINT 2
    %define SA_RESTORER 0x4000000
    %define NEW_FILE 0xc2               ;O_RDWR | O_CREAT | O_EXCL
    %define INPUT_SIZE 65536
    %define ALIAS_DEPTH 20

    struc   INPUT                       ;something that lines are read from
.fd:
    resq 1
.pos:
    resq 1
.end:
    resq 1
.outer:                                 ;what "source" was in
    resq 1
.if:                                    ;1 = skip the commands, after "if"
    resq 1
.in_if:
    resq 1
.data:
    resb INPUT_SIZE
.size_of:
    endstruc

section .bss
    input       resq 1
    line        resb GB.size_of         ;what get_line has read
    text        resb GB.size_of         ;the letter
    outbuf         resb GB.size_of      ;for one command
    out2        resb GB.size_of
    letter      resb GB.size_of         ;with its header
    envelope    resb GB.size_of
    vars        resb TABLE.size_of
    alias_tab   resb TABLE.size_of
    alternate   resb TABLE.size_of
    me          resq 1
    interactive resb 1                  ;prompts, and escapes with "~"
    is_tty      resb 1                  ;standard output
    reading     resb 1                  ;commands, not only sending
    only_check  resb 1
    only_head   resb 1
    no_rc       resb 1
    no_head     resb 1
    skip_empty  resb 1
    use_folder  resb 1
    interrupted resb 1
    failed      resb 1
    box         resq 1                  ;path of the mailbox
    old_box     resq 1
    box_len     resq 1
    is_system   resb 1                  ;it is not a folder
    dot         resq 1
    dot_seen    resb 1
    termios     resb 64
    winsize     resb 8
    uts         resb 390
    stat_buf    resb 144
    action      resq 4
    wait_status resq 1
    argv        resq 8
; the letter
    c_to        resq 1
    c_cc        resq 1
    c_bcc       resq 1
    c_subject   resq 1
    c_reference resq 1
    c_fields    resq 1                  ;-a
    c_from      resq 1                  ;-r
    c_record    resq 1                  ;-F, followup
    c_trust     resb 1                  ;a file can be an address
    rcpts       resb TABLE.size_of
    remote      resq TABLE_MAX + 8
    remote_n    resq 1
    want        resb 1                  ;parse_list
    kinds       resq 1
    list_n      resq 1
    list_one    resq 1

section .rodata
    optstring   db "a:b:c:EeFfHiInNr:s:u:v", 0
    s_empty     db 0
    s_dash      db "-", 0
    s_nl        db 10, 0
    s_comma     db ", ", 0
    s_quote     db '"', 0
    sys_rc      db "/etc/mail.rc", 0
    home_rc     db "~/.mailrc", 0
    home_mbox   db "~/mbox", 0
    home_dead   db "~/dead.letter", 0
    var_mail    db "/var/mail/", 0
    def_mta     db "/usr/sbin/sendmail", 0
    def_sh      db "/bin/sh", 0
    def_user    db "user", 0
    tmp_dir     db "/tmp", 0
    tmp_name    db "/mailx.", 0
    sh_c        db "-c", 0
    mta_i       db "-i", 0
    mta_f       db "-f", 0
    mta_end     db "--", 0
    devnull     db "/dev/null", 0
    date_env    db "%a %b %e %H:%M:%S %Y", 0
    date_field  db "%a, %d %b %Y %H:%M:%S %z", 0
    date_id     db "%Y%m%d%H%M%S.", 0
; names of variables
    v_home      db "HOME", 0
    v_mail      db "MAIL", 0
    v_mailrc    db "MAILRC", 0
    v_logname   db "LOGNAME", 0
    v_user      db "USER", 0
    v_mbox      db "MBOX", 0
    v_dead      db "DEAD", 0
    v_shell     db "SHELL", 0
    v_editor    db "EDITOR", 0
    v_visual    db "VISUAL", 0
    v_pager     db "PAGER", 0
    v_lister    db "LISTER", 0
    v_tmpdir    db "TMPDIR", 0
    v_sendmail  db "sendmail", 0
    v_append    db "append", 0
    v_ask       db "ask", 0
    v_asksub    db "asksub", 0
    v_askcc     db "askcc", 0
    v_askbcc    db "askbcc", 0
    v_autoprint db "autoprint", 0
    v_bang      db "bang", 0
    v_cmd       db "cmd", 0
    v_crt       db "crt", 0
    v_dot       db "dot", 0
    v_escape    db "escape", 0
    v_flipr     db "flipr", 0
    v_folder    db "folder", 0
    v_header    db "header", 0
    v_hold      db "hold", 0
    v_ignore    db "ignore", 0
    v_ignoreeof db "ignoreeof", 0
    v_indent    db "indentprefix", 0
    v_keep      db "keep", 0
    v_keepsave  db "keepsave", 0
    v_metoo     db "metoo", 0
    v_outfolder db "outfolder", 0
    v_page      db "page", 0
    v_prompt    db "prompt", 0
    v_quiet     db "quiet", 0
    v_record    db "record", 0
    v_save      db "save", 0
    v_screen    db "screen", 0
    v_showto    db "showto", 0
    v_sign      db "sign", 0
    v_sign2     db "Sign", 0
    v_toplines  db "toplines", 0
    d_prompt    db "? ", 0
    d_indent    db 9, 0
    d_editor    db "ed", 0
    d_visual    db "vi", 0
    d_pager     db "more", 0
    d_lister    db "ls", 0
; fields
    f_to        db "to", 0
    f_cc        db "cc", 0
    f_subject   db "subject", 0
    f_reply     db "reply-to", 0
    f_id        db "message-id", 0
    n_from      db "From: ", 0
    n_to        db "To: ", 0
    n_cc        db "Cc: ", 0
    n_bcc       db "Bcc: ", 0
    n_subject   db "Subject: ", 0
    n_date      db "Date: ", 0
    n_id        db "Message-ID: <", 0
    n_reply     db "In-Reply-To: ", 0
    n_refs      db "References: ", 0
    n_mime      db "MIME-Version: 1.0", 10, "Content-Type: text/plain; charset=utf-8", 10
    db "Content-Transfer-Encoding: 8bit", 10, 0
    n_env       db "From ", 0
    s_re        db "Re: ", 0
    s_re_low    db "re:", 0
; messages
    m_nomail    db "No mail for ", 0
    m_box       db ": ", 0
    m_message   db " message", 0
    m_messages  db " messages", 0
    m_new       db " new", 0
    m_unread    db " unread", 0
    m_deleted   db " deleted", 0
    m_saved     db " saved", 0
    m_head      db "Message ", 0
    m_colon     db ":", 10, 0
    m_none      db "No applicable messages", 10, 0
    m_number    db "Invalid message number: ", 0
    m_is_gone   db "The message is deleted: ", 0
    m_not_gone  db "The message is not deleted: ", 0
    m_list      db "This is not a list of messages: ", 0
    m_eof       db "At EOF", 10, 0
    m_unknown   db "Unknown command: ", 0
    m_args      db "The operands are not right for: ", 0
    m_newfile   db '" [New file]', 10, 0
    m_appended  db '" [Appended]', 10, 0
    m_kept      db "Held ", 0
    m_moved     db "Saved ", 0
    m_in        db " in ", 0
    m_nobody    db "No recipients", 10, 0
    m_nomta     db ": there is no such user, and no program that sends mail elsewhere", 10, 0
    m_refused   db ": this address in the message is not used", 10, 0
    m_mta       db "The letter could not be sent to other systems", 10, 0
    m_dead      db "The letter is in ", 0
    m_once      db 10, "(Interrupt -- one more to kill letter)", 10, 0
    m_continue  db "(continue)", 10, 0
    m_dot       db 'Use "." to end the letter', 10, 0
    m_quit      db 'Use "quit" to quit', 10, 0
    m_escape    db "Unknown escape: ~", 0
    m_changed   db ": another program changed it, so it stays as it is", 10, 0
    m_nofolder  db "The variable folder is not set", 10, 0
    m_status    db "The command failed", 10, 0
    m_nocmd     db "There is no command", 10, 0
    m_full      db "There are too many of them", 10, 0
    m_size      db "/", 0
    m_top       db "On first screenful of messages", 10, 0
    m_bottom    db "On last screenful of messages", 10, 0
    m_interp    db "Interpolating: ", 0
    m_rule      db "-------", 10, "Message contains:", 10, 0
    m_ask_to    db "To", 0
    m_ask_cc    db "Cc", 0
    m_ask_bcc   db "Bcc", 0
    m_ask_subj  db "Subject", 0
    m_print     db "print", 0
    m_no_if     db "There is no if", 10, 0
    m_tilde     db "~!COMMAND  run a command        ~.        end the letter", 10
    db "~:COMMAND  a command of mailx   ~?        this list", 10
    db "~a ~A      insert sign, Sign    ~b ~c ~t  add to Bcc, Cc, To", 10
    db "~d         insert dead.letter   ~e ~v     edit the letter", 10
    db "~f ~F      insert messages      ~h        ask for the header", 10
    db "~iNAME     insert a variable    ~m ~M     insert with a prefix", 10
    db "~p         print the letter     ~q ~x     quit, and drop it", 10
    db "~rFILE ~<  insert a file        ~r!CMD    insert its output", 10
    db "~sTEXT     set the subject      ~wFILE    write it to a file", 10
    db "~|COMMAND  replace it by the output of a command", 10
    db "~~         a line that begins with ~", 10, 0
    m_help      db "alias NAME ADDRESS...   a name for addresses", 10
    db "copy [LIST] FILE        add messages to a file", 10
    db "delete, undelete [LIST] remove messages at the end, or not", 10
    db "dp                      delete, and print the next", 10
    db "edit, visual [LIST]     edit messages", 10
    db "exit                    leave, and change nothing", 10
    db "file [NAME]             go to another mailbox: % # & +FOLDER", 10
    db "from, headers [LIST]    print the list of messages; z z- for more", 10
    db "hold, mbox [LIST]       where messages are kept at the end", 10
    db "list                    names of all commands", 10
    db "mail ADDRESS...         send mail", 10
    db "next                    print the next message", 10
    db "pipe [LIST] COMMAND     give messages to a command", 10
    db "print, Print [LIST]     print messages; Print with all fields", 10
    db "quit                    leave", 10
    db "reply, Reply [LIST]     answer all, or only the sender", 10
    db "save, write [LIST] FILE like copy, and delete; write only the text", 10
    db "set, unset [NAME]       variables", 10
    db "top, size [LIST]        the first lines, or the size", 10
    db "!COMMAND                run a command", 10
    db "LIST is like 3, 2-5, *, ^, $, +, -, a sender, /subject, or", 10
    db ":n :r :u :o :d for new, read, unread, old, deleted.", 10, 0

    %macro  CMD 3                       ;name, letters that are enough, handler
    db      %2, %strlen(%1), %1
    dw      %3 - commands_base
    %endmacro
commands:
    CMD     "alias", 1, do_alias
    CMD     "alternates", 3, do_alternates
    CMD     "cd", 2, do_cd
    CMD     "chdir", 2, do_cd
    CMD     "copy", 1, do_copy
    CMD     "Copy", 1, do_copy_author
    CMD     "delete", 1, do_delete
    CMD     "discard", 2, do_ignore
    CMD     "dp", 2, do_dp
    CMD     "dt", 2, do_dp
    CMD     "echo", 2, do_echo
    CMD     "edit", 1, do_edit
    CMD     "else", 2, do_else
    CMD     "endif", 2, do_endif
    CMD     "exit", 2, do_exit
    CMD     "file", 2, do_folder
    CMD     "folder", 3, do_folder
    CMD     "folders", 7, do_folders
    CMD     "followup", 2, do_followup
    CMD     "Followup", 1, do_followup_author
    CMD     "from", 1, do_from
    CMD     "group", 1, do_alias
    CMD     "headers", 1, do_headers
    CMD     "help", 3, do_help
    CMD     "hold", 2, do_hold
    CMD     "if", 1, do_if
    CMD     "ignore", 3, do_ignore
    CMD     "list", 1, do_commands
    CMD     "mail", 1, do_mail
    CMD     "mbox", 2, do_mbox
    CMD     "new", 3, do_new
    CMD     "next", 1, do_next
    CMD     "pipe", 2, do_pipe
    CMD     "preserve", 3, do_hold
    CMD     "print", 1, do_print
    CMD     "Print", 1, do_print_all
    CMD     "quit", 1, do_quit
    CMD     "reply", 1, do_reply
    CMD     "respond", 3, do_reply
    CMD     "retain", 3, do_retain
    CMD     "Reply", 1, do_reply_sender
    CMD     "Respond", 3, do_reply_sender
    CMD     "save", 1, do_save
    CMD     "Save", 1, do_save_author
    CMD     "set", 2, do_set
    CMD     "shell", 2, do_shell
    CMD     "size", 2, do_size
    CMD     "source", 2, do_source
    CMD     "top", 2, do_top
    CMD     "touch", 3, do_touch
    CMD     "type", 1, do_print
    CMD     "Type", 1, do_print_all
    CMD     "undelete", 1, do_undelete
    CMD     "unread", 3, do_new
    CMD     "unalias", 3, do_unalias
    CMD     "unset", 3, do_unset
    CMD     "visual", 1, do_visual
    CMD     "write", 1, do_write
    CMD     "xit", 1, do_exit
    CMD     "z", 1, do_scroll
    db      0

section .text
commands_base:

global _start
_start:
    args_init
    mov     rdi, [opt_envp]
    call    tz_init
    call    who_am_i
    mov     byte [c_trust], 1
    xor     ebx, ebx                    ;-f
    xor     r12d, r12d                  ;-u
    mov     eax, SYS_IOCTL
    xor     edi, edi
    mov     esi, TCGETS
    mov     rdx, termios
    syscall
    test    rax, rax
    setns   [interactive]
    mov     eax, SYS_IOCTL
    mov     edi, 1
    mov     esi, TCGETS
    mov     rdx, termios
    syscall
    test    rax, rax
    setns   [is_tty]
.options:
    mov     rdi, optstring
    call    getopt_any
    mov     rdx, [opt_arg]
    test    al, al
    jz      .parsed
    cmp     al, '?'
    je      .usage
    cmp     al, 'a'
    je      .field
    cmp     al, 'b'
    je      .bcc
    cmp     al, 'c'
    je      .cc
    cmp     al, 'E'
    je      .no_empty
    cmp     al, 'e'
    je      .check
    cmp     al, 'F'
    je      .record
    cmp     al, 'f'
    je      .folder
    cmp     al, 'H'
    je      .heads
    cmp     al, 'i'
    je      .ignore
    cmp     al, 'I'
    je      .interactive
    cmp     al, 'n'
    je      .no_rc
    cmp     al, 'N'
    je      .no_head
    cmp     al, 'r'
    je      .sender
    cmp     al, 's'
    je      .subject
    cmp     al, 'u'
    jne     .options                    ;-v
    mov     r12, rdx
    jmp     .options
.field:
    mov     rdi, outbuf
    mov     rsi, rdx
    call    one_line
    mov     al, 10
    call    gb_byte
    jmp     .options
.bcc:
    mov     rdi, c_bcc
    call    add_list
    jmp     .options
.cc:
    mov     rdi, c_cc
    call    add_list
    jmp     .options
.no_empty:
    mov     byte [skip_empty], 1
    jmp     .options
.check:
    mov     byte [only_check], 1
    jmp     .options
.record:
    mov     byte [use_folder], 1
    jmp     .options
.folder:
    mov     ebx, 1
    jmp     .options
.heads:
    mov     byte [only_head], 1
    jmp     .options
.ignore:
    mov     rdi, vars
    mov     rsi, v_ignore
    mov     rdx, s_empty
    call    tab_set
    jmp     .options
.interactive:
    mov     byte [interactive], 1
    jmp     .options
.no_rc:
    mov     byte [no_rc], 1
    jmp     .options
.no_head:
    mov     byte [no_head], 1
    jmp     .options
.sender:
    mov     [c_from], rdx
    jmp     .options
.subject:
    mov     [c_subject], rdx
    jmp     .options

.parsed:
    cmp     qword [outbuf + GB.len], 0
    je      .no_fields
    mov     rdi, outbuf
    call    gb_end
    mov     rsi, rax
    call    str_dup
    mov     [c_fields], rax
    mov     qword [outbuf + GB.len], 0
.no_fields:
    call    next_arg
    mov     r13, rax
    test    ebx, ebx
    jnz     .read_folder
    test    r12, r12
    jnz     .read_user
    test    r13, r13
    jz      .read_mine

.send:
    mov     rdx, r13
    mov     rdi, c_to
    call    add_list
    call    next_arg
    mov     r13, rax
    test    rax, rax
    jnz     .send
    mov     rdi, 0
    call    push_input
    call    read_rc
    call    set_signal
    cmp     byte [use_folder], 0
    je      .compose
    mov     rsi, [c_to]
    call    author_file
    mov     [c_record], rax
.compose:
    call    compose
    jc      .not_sent
    call    send_letter
    jmp     .end
.not_sent:
    mov     byte [failed], 1
.end:
    movzx   edi, byte [failed]
    jmp     finish_rdi

.read_folder:
    test    r13, r13
    jnz     .named
    mov     rsi, home_mbox
    call    mbox_name
    jmp     .open
.named:
    call    next_arg
    test    rax, rax
    jnz     .usage
    mov     rsi, r13
    call    file_name
    jmp     .open
.read_user:
    test    r13, r13
    jnz     .usage
    mov     rdi, outbuf
    mov     rsi, var_mail
    call    gb_str
    mov     rsi, r12
    call    gb_str
    call    take_out
    mov     [me], r12
    mov     byte [is_system], 1
    jmp     .open
.read_mine:                             ;these are only for a new letter
    mov     rax, [c_subject]
    or      rax, [c_cc]
    or      rax, [c_bcc]
    jnz     .no_recipients
    call    my_box
    mov     byte [is_system], 1
.open:
    mov     [box], rax
    mov     byte [reading], 1
    mov     rdi, rax
    call    load_box
    jnc     .loaded
    cmp     byte [is_system], 0
    je      .unreadable
    cmp     rax, -ENOENT
    je      .no_mail
.unreadable:
    cmp     byte [only_check], 0
    jne     .none
    mov     rdi, [box]
    call    warn_errno
.none:
    finish  1
.no_recipients:
    die     1, "no recipients for this letter"
.no_mail:
    cmp     byte [only_check], 0
    jne     .none
    mov     rsi, m_nomail
    call    err_str
    mov     rsi, [me]
    call    err_str
    mov     rsi, s_nl
    call    err_str
    jmp     .none
.loaded:
    cmp     byte [only_check], 0
    je      .show
    cmp     qword [msg_count], 0
    je      .none
    finish  0
.show:
    cmp     qword [msg_count], 0
    jne     .some
    cmp     byte [is_system], 0
    jne     .no_mail
.some:
    xor     edi, edi
    call    push_input
    call    read_rc
    call    set_signal
    cmp     byte [only_head], 0
    jne     .only_head
    cmp     byte [no_head], 0
    jne     .loop
    mov     rsi, v_header
    call    value
    jnz     .greet
    mov     rsi, v_header               ;"set noheader"
    mov     rdi, vars
    call    tab_find
    test    rax, rax
    jnz     .loop
.greet:
    mov     rsi, v_quiet
    call    value
    jnz     .list
    call    summary
.list:
    call    show_page
.loop:
    call    run_commands
.only_head:
    call    all_heads
    finish  0
.usage:
    usage   1, "mailx [-EiInvF] [-s SUBJECT] [-c LIST] [-b LIST] [-a FIELD] [-r FROM] ADDRESS... | [-eHiInN] [-u USER | -f [FILE]]"

; who_am_i: [me] = $LOGNAME, $USER, the name in /etc/passwd or "user"
who_am_i:
    mov     rsi, v_logname
    call    value
    jnz     .out
    mov     rsi, v_user
    call    value
    jnz     .out
    mov     eax, SYS_GETUID
    syscall
    mov     edi, eax
    call    uid_name
    mov     rax, def_user
    jc      .out
    call    str_dupn
.out:
    mov     [me], rax
    ret

; value: rsi = name -> rax = the value of a variable, or of the environment. ZF
; is set when there is none; then rax = "".
value:
    push    rsi
    mov     rdi, vars
    call    tab_find
    pop     rsi
    test    rax, rax
    jz      .environment
    mov     rax, [rax + 8]
    test    rax, rax                    ;it was unset
    jnz     .out
    jmp     .none
.environment:
    push    rbx
    push    r12
    mov     rbx, [opt_envp]
.next:
    mov     rdi, [rbx]
    add     rbx, 8
    test    rdi, rdi
    jz      .last
    xor     ecx, ecx
.char:
    mov     al, [rsi + rcx]
    test    al, al
    jz      .end
    cmp     al, [rdi + rcx]
    jne     .next
    inc     ecx
    jmp     .char
.end:
    cmp     byte [rdi + rcx], '='
    jne     .next
    lea     rax, [rdi + rcx + 1]
    cmp     byte [rax], 0
    pop     r12
    pop     rbx
    je      .none
    ret
.last:
    pop     r12
    pop     rbx
.none:
    mov     rax, s_empty
    cmp     eax, eax                    ;ZF
.out:
    ret

; value_or: rsi = name, rdx = what it is otherwise -> rax
value_or:
    push    rdx
    call    value
    pop     rdx
    cmovz   rax, rdx
    ret

; number_of: rsi = name, edx = what it is otherwise -> rax
number_of:
    push    rdx
    call    value
    jz      .none
    mov     rdi, rax
    call    parse_uint
    jc      .none
    pop     rdx
    ret
.none:
    pop     rax
    ret

; take_out: rax = a copy of [outbuf], which is empty then
take_out:
    mov     rdi, outbuf
    call    gb_end
    mov     rsi, rax
    call    str_dup
    mov     qword [outbuf + GB.len], 0
    ret

; print_out: [outbuf] goes to standard output, and is empty then
print_out:
    mov     rsi, [outbuf + GB.ptr]
    mov     rdx, [outbuf + GB.len]
    mov     qword [outbuf + GB.len], 0
    test    rdx, rdx
    jz      complain.out
    jmp     out_buf

; complain: the string rsi to standard error, after what was printed
complain:
    push    rsi
    call    out_flush
    pop     rsi
    call    err_str
.out:
    ret

; complain_of: the string rsi, then rdi and a newline
complain_of:
    push    rdi
    call    complain
    pop     rsi
    call    err_str
    mov     rsi, s_nl
    jmp     err_str

; my_box: rax = the system mailbox of the caller
my_box:
    mov     rsi, v_mail
    call    value
    jnz     .out
    mov     rdi, out2
    mov     qword [out2 + GB.len], 0
    mov     rsi, var_mail
    call    gb_str
    mov     rsi, [me]
    call    gb_str
    call    gb_end
    mov     rsi, rax
    jmp     str_dup
.out:
    ret

; mbox_name: rax = the file for messages that were read
mbox_name:
    mov     rsi, v_mbox
    mov     rdx, home_mbox
    call    value_or
    mov     rsi, rax
    jmp     home_name

; home_name: rsi = path, with "~" or "~/" as $HOME -> rax
home_name:
    mov     rax, rsi
    cmp     byte [rsi], '~'
    jne     .out
    cmp     byte [rsi + 1], 0
    je      .home
    cmp     byte [rsi + 1], '/'
    jne     .out
.home:
    push    rsi
    mov     rsi, v_home
    call    value
    mov     rdi, out2
    mov     qword [out2 + GB.len], 0
    mov     rsi, rax
    call    gb_str
    pop     rsi
    inc     rsi
    call    gb_str
    call    gb_end
    mov     rsi, rax
    jmp     str_dup
.out:
    ret

; folder_dir: rax = the variable folder, as a path; ZF when it is not set
folder_dir:
    mov     rsi, v_folder
    call    value
    jz      .out
    cmp     byte [rax], '/'
    je      .set
    cmp     byte [rax], '~'
    je      .tilde
    push    rax
    mov     rdi, out2
    mov     qword [out2 + GB.len], 0
    mov     word [stat_buf], '~/'
    mov     byte [stat_buf + 2], 0
    mov     rsi, stat_buf
    call    gb_str
    pop     rsi
    call    gb_str
    call    gb_end
    mov     rsi, rax
    call    str_dup
.tilde:
    mov     rsi, rax
    call    home_name
.set:
    or      ecx, 1
.out:
    ret

; file_name: rsi = a name such as %, %USER, #, &, +NAME, ~/NAME or a pattern of
; the shell -> rax = path
file_name:
    push    rbx
    mov     rbx, rsi
    mov     al, [rsi]
    cmp     al, '%'
    je      .system
    cmp     al, '+'
    je      .folder
    cmp     byte [rsi + 1], 0
    jne     .path
    cmp     al, '&'
    je      .mbox
    cmp     al, '#'
    jne     .path
    mov     rax, [old_box]
    test    rax, rax
    jz      .path
    jmp     .out
.mbox:
    call    mbox_name
    jmp     .out
.system:
    cmp     byte [rsi + 1], 0
    jne     .user
    call    my_box
    jmp     .out
.user:
    mov     rdi, out2
    mov     qword [out2 + GB.len], 0
    mov     rsi, var_mail
    call    gb_str
    lea     rsi, [rbx + 1]
    call    gb_str
    jmp     .made
.folder:
    call    folder_dir
    jz      .path
    mov     rdi, out2
    mov     qword [out2 + GB.len], 0
    mov     rsi, rax
    call    gb_str
    mov     al, '/'
    call    gb_byte
    lea     rsi, [rbx + 1]
    call    gb_str
.made:
    call    gb_end
    mov     rsi, rax
    call    str_dup
    jmp     .out
.path:
    mov     rsi, rbx                    ;does the shell have work with it?
.char:
    lodsb
    test    al, al
    jz      .plain
    cmp     al, '*'
    je      .shell
    cmp     al, '?'
    je      .shell
    cmp     al, '['
    je      .shell
    cmp     al, '$'
    jne     .char
.shell:
    mov     rdi, out2
    mov     qword [out2 + GB.len], 0
    mov     rsi, .echo
    call    gb_str
    mov     rsi, rbx
    call    gb_str
    call    gb_end
    mov     rsi, rax
    call    str_dup
    mov     rdi, rax
    xor     esi, esi
    mov     rdx, out2
    mov     qword [out2 + GB.len], 0
    call    run_shell
    mov     rdi, out2
    call    gb_end
    mov     rcx, [out2 + GB.len]
    test    rcx, rcx
    jz      .plain
    mov     byte [rax + rcx - 1], 0     ;without the newline
    mov     rsi, rax
    call    str_dup
    jmp     .out
.plain:
    mov     rsi, rbx
    call    home_name
.out:
    pop     rbx
    ret
section .rodata
.echo:
    db      "echo ", 0
section .text

; run_shell: rdi = command, rsi = GB for its standard input or 0, rdx = GB that
; its output is added to or 0 -> eax = 0 when it was good
run_shell:
    push    rsi
    push    rdx
    push    rdi
    mov     rsi, v_shell
    mov     rdx, def_sh
    call    value_or
    pop     rdi
    pop     rdx
    pop     rsi
    mov     [argv], rax
    mov     qword [argv + 8], sh_c
    mov     [argv + 16], rdi
    mov     qword [argv + 24], 0
    mov     rdi, argv

; run_argv: the same with rdi = arguments. r12 = input, r13 = output, r14 = pid
run_argv:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    rbp
    mov     rbx, rdi
    mov     rbp, rdx
    push    rsi
    call    out_flush
    pop     rsi
    mov     r12, -1
    mov     r13, -1
    test    rsi, rsi
    jz      .no_input
    push    rsi
    call    .memory
    mov     r12, rax
    pop     rsi
    mov     rdi, rax
    mov     rdx, [rsi + GB.len]
    mov     rsi, [rsi + GB.ptr]
    call    write_all
    mov     rdi, r12
    call    .rewind
.no_input:
    test    rbp, rbp
    jz      .fork
    call    .memory
    mov     r13, rax
.fork:
    mov     eax, SYS_FORK
    syscall
    test    rax, rax
    js      .failed
    jz      .child
    mov     r14, rax
.wait:
    mov     rdi, r14
    mov     rsi, wait_status
    xor     edx, edx
    xor     r10d, r10d
    mov     eax, SYS_WAIT4
    syscall
    cmp     rax, -EINTR
    je      .wait
    mov     byte [interrupted], 0
    test    rbp, rbp
    jz      .close
    mov     rdi, r13
    call    .rewind
    mov     rdi, rbp
    mov     rsi, r13
    call    read_all
.close:
    mov     rdi, r12
    mov     eax, SYS_CLOSE
    syscall
    mov     rdi, r13
    mov     eax, SYS_CLOSE
    syscall
    mov     eax, [wait_status]
    jmp     .out
.failed:
    mov     eax, 1
.out:
    pop     rbp
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret
.child:
    mov     rdi, r12
    xor     esi, esi
    call    .dup
    mov     rdi, r13
    mov     esi, 1
    call    .dup
    mov     rdi, rbx
    jmp     exec_or_die
.dup:
    test    rdi, rdi
    js      .no_dup
    mov     eax, SYS_DUP2
    syscall
.no_dup:
    ret
.memory:
    mov     eax, SYS_MEMFD
    mov     rdi, util_prog
    mov     esi, 1                      ;close it in other programs
    syscall
    ret
.rewind:
    mov     eax, SYS_LSEEK
    xor     esi, esi
    xor     edx, edx
    syscall
    ret

; read_all: rdi = GB, rsi = descriptor -> CF, rax = -errno
read_all:
    push    rbx
    push    r12
    push    r13
    mov     rbx, rdi
    mov     r12, rsi
    mov     edi, INPUT_SIZE
    call    xalloc
    mov     r13, rax
.next:
    xor     eax, eax                    ;SYS_READ
    mov     rdi, r12
    mov     rsi, r13
    mov     edx, INPUT_SIZE
    syscall
    cmp     rax, -EINTR
    je      .next
    test    rax, rax
    jle     .end
    mov     rdi, rbx
    mov     rsi, r13
    mov     rdx, rax
    call    gb_buf
    jmp     .next
.end:
    push    rax
    mov     eax, 11                     ;munmap
    mov     rdi, r13
    mov     esi, INPUT_SIZE
    syscall
    pop     rax
    pop     r13
    pop     r12
    pop     rbx
    add     rax, rax                    ;CF is the sign
    rcr     rax, 1
    bt      rax, 63
    ret

; read_file: rdi = path, rsi = GB -> CF after a message
read_file:
    push    rbx
    push    r12
    push    r13
    mov     r12, rdi
    mov     r13, rsi
    mov     eax, SYS_OPEN
    xor     esi, esi
    syscall
    test    rax, rax
    js      .failed
    mov     rbx, rax
    mov     rdi, r13
    mov     rsi, rax
    call    read_all
    push    rax
    pushf
    mov     rdi, rbx
    mov     eax, SYS_CLOSE
    syscall
    popf
    pop     rax
    jnc     .out
.failed:
    push    rax
    call    out_flush
    pop     rax
    mov     rdi, r12
    call    warn_errno
    stc
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret

; append_file: add the text of the GB rsi to the file rdi, with a lock, and all
; of it or nothing -> CF after a message; al = 1 when the file is new
append_file:
    push    rbx
    push    r12
    push    r13
    push    r14
    mov     r12, rdi
    mov     r13, rsi
    mov     eax, SYS_OPEN
    mov     esi, O_WRONLY | O_CREAT | O_APPEND
    mov     edx, 0o600
    syscall
    test    rax, rax
    js      .failed
    mov     rbx, rax
.lock:
    mov     eax, SYS_FLOCK
    mov     rdi, rbx
    mov     esi, LOCK_EX
    syscall
    cmp     rax, -EINTR
    je      .lock
    mov     eax, SYS_LSEEK              ;fails for what is not a file
    mov     rdi, rbx
    xor     esi, esi
    mov     edx, SEEK_END
    syscall
    mov     r14, rax
    mov     rdi, rbx
    mov     rsi, [r13 + GB.ptr]
    mov     rdx, [r13 + GB.len]
    call    write_all
    jc      .undo
    mov     eax, SYS_CLOSE
    mov     rdi, rbx
    syscall
    test    rax, rax
    js      .failed
    test    r14, r14
    setz    al
    clc
    jmp     .out
.undo:
    push    rax
    test    r14, r14
    js      .no_file
    mov     eax, SYS_FTRUNCATE
    mov     rdi, rbx
    mov     rsi, r14
    syscall
.no_file:
    mov     eax, SYS_CLOSE
    mov     rdi, rbx
    syscall
    pop     rax
.failed:
    push    rax
    call    out_flush
    pop     rax
    mov     rdi, r12
    call    warn_errno
    stc
.out:
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; push_input: read lines from the descriptor rdi, and then from what was before
push_input:
    push    rdi
    mov     edi, INPUT.size_of
    call    xalloc
    pop     rdi
    mov     [rax + INPUT.fd], rdi
    mov     rcx, [input]
    mov     [rax + INPUT.outer], rcx
    mov     [input], rax
    ret

pop_input:
    push    rbx
    mov     rbx, [input]
    mov     rax, [rbx + INPUT.outer]
    mov     [input], rax
    mov     rdi, [rbx + INPUT.fd]
    mov     eax, SYS_CLOSE
    syscall
    mov     eax, 11                     ;munmap
    mov     rdi, rbx
    mov     esi, INPUT.size_of
    syscall
    pop     rbx
    ret

; get_line: rsi, rdx = the next line, with a 0 after it, in [line]. CF at the
; end, or with [interrupted].
get_line:
    push    rbx
    push    r12
    call    out_flush
    mov     qword [line + GB.len], 0
    mov     rbx, [input]
.part:
    mov     rdi, [rbx + INPUT.pos]
    mov     rcx, [rbx + INPUT.end]
    sub     rcx, rdi
    jnz     .some
    xor     eax, eax                    ;SYS_READ
    mov     rdi, [rbx + INPUT.fd]
    lea     rsi, [rbx + INPUT.data]
    mov     edx, INPUT_SIZE
    syscall
    cmp     rax, -EINTR
    je      .interrupt
    test    rax, rax
    jle     .eof
    mov     qword [rbx + INPUT.pos], 0
    mov     [rbx + INPUT.end], rax
    jmp     .part
.interrupt:
    cmp     byte [interrupted], 0
    je      .part
    jmp     .none
.some:
    lea     rsi, [rbx + INPUT.data + rdi]
    mov     r12, rcx
    mov     rdi, rsi
    mov     al, 10
    repne   scasb
    sete    al
    mov     rdx, r12
    sub     rdx, rcx                    ;with the newline
    add     [rbx + INPUT.pos], rdx
    movzx   r12d, al
    sub     rdx, r12
    mov     rdi, line
    call    gb_buf
    test    r12d, r12d
    jz      .part
.whole:
    mov     rdi, line
    call    gb_end
    mov     rsi, rax
    mov     rdx, [line + GB.len]
    clc
    pop     r12
    pop     rbx
    ret
.eof:
    cmp     qword [line + GB.len], 0
    jne     .whole
.none:
    stc
    pop     r12
    pop     rbx
    ret

; ask: rsi = what to ask for -> rax = a copy of the answer, or CF
ask:
    call    out_str
    mov     rsi, m_box
    call    out_str
    call    get_line
    jc      .out
    call    str_dup
    clc
.out:
    ret

set_signal:
    mov     rsi, v_ignore
    call    value
    mov     eax, 1                      ;SIG_IGN
    jnz     .set
    cmp     byte [interactive], 0
    je      .out
    mov     rax, on_signal
.set:
    mov     [action], rax
    mov     qword [action + 8], SA_RESTORER
    mov     qword [action + 16], .restore
    mov     eax, SYS_SIGACTION
    mov     edi, SIGINT
    mov     rsi, action
    xor     edx, edx
    mov     r10d, 8
    syscall
.out:
    ret
.restore:
    mov     eax, 15                     ;rt_sigreturn
    syscall
on_signal:
    mov     byte [interrupted], 1
    ret

; read_rc: the commands in the startup files
read_rc:
    cmp     byte [no_rc], 0
    jne     .mine
    mov     rdi, sys_rc
    call    .file
.mine:
    mov     rsi, v_mailrc
    mov     rdx, home_rc
    call    value_or
    mov     rsi, rax
    call    home_name
    mov     rdi, rax
.file:
    mov     eax, SYS_OPEN
    xor     esi, esi
    syscall
    test    rax, rax
    js      .out
    mov     rdi, rax

; run_input: the commands from the descriptor rdi
run_input:
    push    rbx
    mov     rbx, [input]
    call    push_input
.next:
    call    command_line
    jc      .end
    call    execute
    jmp     .next
.end:
    call    pop_input
    pop     rbx
read_rc.out:
    ret

; command_line: rsi = the next line, joined with those after a "\"; CF at the end
command_line:
    call    get_line
    jc      .out
    test    rdx, rdx
    jz      .good
    cmp     byte [rsi + rdx - 1], '\'
    jne     .good
    mov     byte [rsi + rdx - 1], ' '
    call    str_dup
    push    rax
    call    command_line
    pop     rdx
    jc      .first
    push    rsi
    mov     rdi, out2
    mov     qword [out2 + GB.len], 0
    mov     rsi, rdx
    call    gb_str
    pop     rsi
    call    gb_str
    call    gb_end
    mov     rsi, rax
    call    str_dup
    mov     rsi, rax
.good:
    clc
.out:
    ret
.first:
    mov     rsi, rdx
    clc
    ret

; run_commands: until the end
run_commands:
    cmp     byte [interactive], 0
    je      .read
    mov     rsi, v_prompt
    mov     rdi, vars
    call    tab_find
    mov     rsi, d_prompt
    test    rax, rax
    jz      .prompt
    mov     rsi, [rax + 8]
    test    rsi, rsi
    jz      .read
.prompt:
    call    out_str
.read:
    call    command_line
    jc      .end
    call    execute
    mov     byte [interrupted], 0
    jmp     run_commands
.end:
    cmp     byte [interrupted], 0
    je      .eof
    mov     byte [interrupted], 0
    mov     al, 10
    call    out_byte
    jmp     run_commands
.eof:
    cmp     byte [interactive], 0
    je      do_quit
    mov     rsi, v_ignoreeof
    call    value
    jz      do_quit
    mov     rsi, m_quit
    call    complain
    jmp     run_commands

; execute: the command line rsi
execute:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    push    rbp
    call    str_dup
    mov     rsi, rax
.blank:
    mov     al, [rsi]
    inc     rsi
    cmp     al, ' '
    je      .blank
    cmp     al, 9
    je      .blank
    dec     rsi
    cmp     al, '#'                     ;a comment
    je      .out
    mov     r14, rsi                    ;the name
    mov     rcx, rsi
.letter:
    mov     al, [rcx]
    or      al, 32
    sub     al, 'a'
    cmp     al, 25
    ja      .name_end
    inc     rcx
    jmp     .letter
.name_end:
    mov     r13, rcx
    sub     r13, rsi                    ;its length
    mov     rsi, rcx
.gap:
    mov     al, [rsi]
    cmp     al, ' '
    je      .gap_more
    cmp     al, 9
    jne     .operands
.gap_more:
    inc     rsi
    jmp     .gap
.operands:
    test    r13, r13
    jz      .special
    mov     rbx, commands
.find:
    movzx   ecx, byte [rbx]
    test    ecx, ecx
    jz      .unknown
    movzx   edx, byte [rbx + 1]
    lea     r12, [rbx + rdx + 4]        ;the next one
    cmp     r13, rcx
    jb      .other
    cmp     r13, rdx
    ja      .other
    xor     ecx, ecx
.compare:
    mov     al, [r14 + rcx]
    cmp     al, [rbx + rcx + 2]
    jne     .other
    inc     rcx
    cmp     rcx, r13
    jb      .compare
    movzx   eax, word [r12 - 2]
    lea     rax, [commands_base + rax]
    mov     rcx, [input]
    cmp     qword [rcx + INPUT.if], 0
    je      .call
    cmp     rax, do_else
    je      .call
    cmp     rax, do_endif
    jne     .out
.call:
    call    rax
    call    out_flush
.out:
    pop     rbp
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret
.other:
    mov     rbx, r12
    jmp     .find
.unknown:
    mov     rcx, [input]
    cmp     qword [rcx + INPUT.if], 0
    jne     .out
    mov     byte [r14 + r13], 0
    mov     rsi, m_unknown
    mov     rdi, r14
    call    complain_of
    jmp     .out
.special:
    mov     rcx, [input]
    cmp     qword [rcx + INPUT.if], 0
    jne     .out
    mov     al, [rsi]
    test    al, al
    jz      .next
    cmp     al, '!'
    je      .bang
    cmp     al, '|'
    je      .pipe
    cmp     al, '='
    je      .number
    cmp     al, '?'
    je      .help
    mov     rax, do_print               ;a list of messages
    jmp     .call
.next:
    cmp     byte [reading], 0
    je      .out
    mov     rcx, [input]
    cmp     qword [rcx + INPUT.outer], 0
    jne     .out
    mov     rax, do_next
    jmp     .call
.bang:
    inc     rsi
    mov     rax, do_bang
    jmp     .call
.pipe:
    inc     rsi
    mov     rax, do_pipe
    jmp     .call
.help:
    mov     rax, do_help
    jmp     .call
.number:
    inc     rsi
    mov     rax, do_number
    jmp     .call

; next_word: rsi = text -> rax = a copy of its next word, without quotes and "\",
; or CF; rsi = after it, and the blanks there
next_word:
    push    rbx
    push    r12
    push    r13
    call    .blanks
    cmp     byte [rsi], 0
    je      .none
    push    rsi
    xor     edi, edi
.length:
    inc     rdi
    cmp     byte [rsi + rdi - 1], 0
    jne     .length
    call    balloc
    pop     rsi
    mov     rbx, rax
    mov     rdi, rax
    xor     r12d, r12d                  ;the quote
.char:
    mov     al, [rsi]
    test    al, al
    jz      .end
    inc     rsi
    cmp     al, '\'
    je      .escape
    test    r12b, r12b
    jnz     .quoted
    cmp     al, '"'
    je      .quote
    cmp     al, "'"
    je      .quote
    cmp     al, ' '
    je      .end
    cmp     al, 9
    je      .end
.put:
    stosb
    jmp     .char
.quoted:
    cmp     al, r12b
    jne     .put
    xor     r12d, r12d
    jmp     .char
.quote:
    mov     r12b, al
    jmp     .char
.escape:
    cmp     byte [rsi], 0
    je      .put
    movsb
    jmp     .char
.end:
    call    .blanks
    mov     rax, rbx
    clc
    jmp     .out
.none:
    stc
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret
.blanks:
    cmp     byte [rsi], ' '
    je      .blank
    cmp     byte [rsi], 9
    jne     .blanks_end
.blank:
    inc     rsi
    jmp     .blanks
.blanks_end:
    ret

; last_word: rsi = text -> rax = its last word, which is cut off, or CF
last_word:
    push    rbx
    push    r12
    xor     ebx, ebx
.next:
    call    next_word.blanks
    mov     r12, rsi
    call    next_word
    jc      .end
    push    r12
    push    rax
    cmp     byte [rsi], 0
    pop     rax
    pop     r12
    je      .last
    jmp     .next
.last:
    mov     byte [r12], 0
    clc
    jmp     .out
.end:
    stc
.out:
    pop     r12
    pop     rbx
    ret

; message: r12 = number -> rbx, CF when there is none
message:
    lea     rax, [r12 - 1]
    cmp     rax, [msg_count]
    jae     .none
    imul    rbx, rax, MS.size_of
    add     rbx, [msgs]
    clc
    ret
.none:
    stc
    ret

; parse_list: mark the messages in the list rsi, or the current one when it is
; empty -> rax = how many, after a message when it is 0. parse_deleted is the
; same for messages that are deleted.
parse_deleted:
    mov     byte [want], F_DELETED
    jmp     parse_list.begin
parse_list:
    mov     byte [want], 0
.begin:
    push    rbp
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    mov     r13, rsi
    mov     r12d, 1
.clear:
    call    message
    jc      .cleared
    and     qword [rbx + MS.flags], ~F_MARK
    inc     r12
    jmp     .clear
.cleared:
    mov     qword [kinds], 0
    xor     r15d, r15d                  ;words that name messages
    mov     rsi, r13
.next:
    call    next_word.blanks
    cmp     byte [rsi], 0
    je      .end
    mov     al, [rsi]
    cmp     al, ','
    je      .comma
    cmp     al, ':'
    je      .kind
    inc     r15
    cmp     al, '*'
    je      .all
    cmp     al, '/'
    je      .subject
    call    .number
    jnc     .range
    call    next_word
    mov     r13, rsi
    mov     r14, rax
    mov     rbp, .by_sender
    jmp     .match
.comma:
    inc     rsi
    jmp     .next
.kind:
    movzx   eax, byte [rsi + 1]
    add     rsi, 2
    mov     ecx, 1
    cmp     al, 'n'
    je      .set_kind
    mov     ecx, 2
    cmp     al, 'r'
    je      .set_kind
    mov     ecx, 4
    cmp     al, 'u'
    je      .set_kind
    mov     ecx, 8
    cmp     al, 'o'
    je      .set_kind
    mov     ecx, 16
    cmp     al, 'd'
    jne     .bad
    mov     byte [want], F_DELETED
.set_kind:
    or      [kinds], rcx
    jmp     .next
.all:
    inc     rsi
    mov     r13, rsi
    mov     rbp, .always
    jmp     .match
.subject:
    inc     rsi
    call    next_word
    jnc     .have_subject
    mov     rax, s_empty
.have_subject:
    mov     r13, rsi
    mov     r14, rax
    mov     rbp, .by_subject
.match:
    mov     r12d, 1
.each:
    call    message
    jc      .matched
    call    rbp
    jne     .not_this
    or      qword [rbx + MS.flags], F_MARK
.not_this:
    inc     r12
    jmp     .each
.matched:
    mov     rsi, r13
    jmp     .next
.always:
    cmp     eax, eax
    ret
.by_subject:
    push    rsi
    mov     rsi, f_subject
    call    get_header
    pop     rsi
    test    rax, rax
    jz      .no_subject
    mov     rdi, rax
    mov     rsi, r14
    jmp     find_text
.no_subject:
    cmp     byte [r14], 0
    ret
.by_sender:
    call    sender_of
    mov     rdi, rax
    mov     rsi, r14
    jmp     find_text

.range:
    mov     r12, rax                    ;the first, r14 = the last
    mov     r14, rax
    cmp     byte [rsi], '-'
    jne     .marking
    inc     rsi
    call    .number
    jc      .bad
    mov     r14, rax
.marking:
    cmp     r12, r14
    jne     .mark
    mov     [list_one], r12
.mark:
    cmp     r12, r14
    ja      .next
    call    message
    jc      .no_such
    or      qword [rbx + MS.flags], F_MARK
    inc     r12
    jmp     .mark
.no_such:
    mov     rsi, m_number
    jmp     .about_number
.bad:
    mov     rdi, rsi
    mov     rsi, m_list
    call    complain_of
    jmp     .nothing

.number:                                ;rax = a number at rsi, or CF
    mov     al, [rsi]
    cmp     al, '^'
    je      .first
    cmp     al, '$'
    je      .to_last
    cmp     al, '.'
    je      .current
    cmp     al, '+'
    je      .plus
    cmp     al, '-'
    je      .minus
    xor     eax, eax
    xor     ecx, ecx
.digit:
    movzx   edx, byte [rsi + rcx]
    sub     edx, '0'
    cmp     edx, 9
    ja      .digits_end
    lea     rax, [rax + rax*4]
    lea     rax, [rdx + rax*2]
    inc     ecx
    cmp     ecx, 15
    jb      .digit
.digits_end:
    test    ecx, ecx
    jz      .no_number
    cmp     byte [rsi + rcx], ' '       ;"3com" is a name
    je      .numbered
    cmp     byte [rsi + rcx], 9
    je      .numbered
    cmp     byte [rsi + rcx], '-'
    je      .numbered
    cmp     byte [rsi + rcx], ','
    je      .numbered
    cmp     byte [rsi + rcx], 0
    jne     .no_number
.numbered:
    add     rsi, rcx
    clc
    ret
.no_number:
    stc
    ret
.first:
    xor     r12d, r12d
    jmp     .up
.to_last:
    mov     rax, [msg_count]
    jmp     .one_char
.current:
    mov     rax, [dot]
    jmp     .one_char
.plus:
    mov     r12, [dot]
.up:
    inc     r12
    call    message
    jc      .one_number
    test    byte [rbx + MS.flags], F_DELETED
    jnz     .up
    jmp     .one_number
.minus:
    mov     r12, [dot]
.down:
    dec     r12
    jz      .one_number
    call    message
    test    byte [rbx + MS.flags], F_DELETED
    jnz     .down
.one_number:
    mov     rax, r12
.one_char:
    inc     rsi
    clc
    ret

.end:
    mov     [list_n], r15
    cmp     qword [kinds], 0
    jne     .filter
    test    r15, r15
    jnz     .filter
    mov     r12, [dot]
    call    message
    jc      .nothing_said
    or      qword [rbx + MS.flags], F_MARK
    mov     [list_one], r12
    mov     qword [list_n], 1
.filter:                                ;those that are, or are not, deleted
    xor     r14d, r14d
    mov     r12d, 1
.look:
    call    message
    jc      .counted
    mov     rcx, [rbx + MS.flags]
    test    r15, r15
    jnz     .marked
    cmp     qword [kinds], 0
    jne     .candidate
.marked:
    test    ecx, F_MARK
    jz      .look_next
.candidate:
    mov     eax, ecx
    and     eax, F_DELETED
    cmp     al, [want]
    jne     .drop
    mov     rdx, [kinds]
    test    rdx, rdx
    jz      .take
    mov     eax, ecx
    and     eax, F_READ | F_NEW
    cmp     eax, F_NEW
    jne     .no_new
    test    dl, 1
    jnz     .take
.no_new:
    test    ecx, F_NEW
    jnz     .no_old
    test    dl, 8
    jnz     .take
.no_old:
    test    dl, 16
    jnz     .take
    test    ecx, F_READ
    jz      .not_read
    test    dl, 2
    jnz     .take
    jmp     .drop
.not_read:
    test    dl, 4
    jnz     .take
.drop:
    and     qword [rbx + MS.flags], ~F_MARK
    jmp     .look_next
.take:
    or      qword [rbx + MS.flags], F_MARK
    inc     r14
.look_next:
    inc     r12
    jmp     .look
.counted:
    mov     rax, r14
    test    rax, rax
    jnz     .out
    cmp     qword [list_n], 1           ;say why, for a single one
    jne     .nothing_said
    cmp     qword [kinds], 0
    jne     .nothing_said
    mov     r12, [list_one]
    test    r12, r12
    jz      .nothing_said
    mov     rsi, m_is_gone
    cmp     byte [want], 0
    je      .about_number
    mov     rsi, m_not_gone
.about_number:
    call    complain
    mov     rax, r12
    call    fmt_uint
    mov     byte [rsi + rdx], 0
    call    err_str
    mov     rsi, s_nl
    call    err_str
    jmp     .nothing
.nothing_said:
    mov     rsi, m_none
    call    complain
.nothing:
    xor     eax, eax
.out:
    mov     qword [list_one], 0
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    pop     rbp
    ret

; for_marked: call rax for each marked message, which becomes the current one
for_marked:
    push    rbx
    push    r12
    push    r13
    mov     r13, rax
    mov     r12d, 1
.next:
    call    message
    jc      .out
    test    qword [rbx + MS.flags], F_MARK
    jz      .skip
    cmp     byte [interrupted], 0
    jne     .out
    mov     [dot], r12
    mov     byte [dot_seen], 1
    call    r13
.skip:
    inc     r12
    jmp     .next
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret

; do_print, do_print_all: with or without the ignored fields
do_print_all:
    mov     ebp, PM_ALL
    jmp     print_list
do_print:
    mov     ebp, PM_ALL | PM_FILTER
print_list:
    call    parse_list
    test    rax, rax
    jz      .out
    mov     rax, .one
    call    for_marked
.show:
    call    page_out
.out:
    ret
.one:
    call    print_msg
    ret

; print_msg: message rbx, r12 to [outbuf], and it was read; ebp = PM_...
print_msg:
    or      qword [rbx + MS.flags], F_READ | F_TOUCH
    mov     rdi, outbuf
    cmp     qword [outbuf + GB.len], 0
    je      .first
    mov     rsi, v_page                 ;each on a page of its own
    call    value
    mov     al, 12
    mov     rdi, outbuf
    jz      .first
    call    gb_byte
.first:
    mov     rsi, m_head
    call    gb_str
    mov     rax, r12
    call    gb_num
    mov     rsi, m_colon
    call    gb_str
    mov     ecx, ebp
    jmp     put_msg

; page_out: [outbuf] goes to standard output, or to $PAGER when it is longer than
; the variable crt
page_out:
    cmp     byte [is_tty], 0
    je      print_out
    mov     rsi, v_crt
    call    value
    jz      print_out
    mov     rdi, rax
    call    parse_uint
    jnc     .lines
    call    screen_rows
.lines:
    mov     rsi, [outbuf + GB.ptr]
    mov     rcx, [outbuf + GB.len]
    xor     edx, edx
.count:
    dec     rcx
    js      .counted
    cmp     byte [rsi + rcx], 10
    jne     .count
    inc     rdx
    jmp     .count
.counted:
    cmp     rdx, rax
    jbe     print_out
    mov     rsi, v_pager
    mov     rdx, d_pager
    call    value_or
    mov     rdi, rax
    mov     rsi, outbuf
    xor     edx, edx
    call    run_shell
    mov     qword [outbuf + GB.len], 0
    ret

screen_rows:                            ;rax
    mov     eax, SYS_IOCTL
    mov     edi, 1
    mov     esi, TIOCGWINSZ
    mov     rdx, winsize
    syscall
    test    rax, rax
    js      .unknown
    movzx   eax, word [winsize]
    test    eax, eax
    jnz     .out
.unknown:
    mov     eax, 24
.out:
    ret

; do_next: the current message when nobody has seen it, or the next one, or the
; next one in a list
do_next:
    mov     r12, [dot]
    cmp     byte [rsi], 0
    jne     .list
    cmp     byte [dot_seen], 0
    je      .look
.up:
    inc     r12
.look:
    call    message
    jc      .eof
    test    byte [rbx + MS.flags], F_DELETED
    jnz     .up
.show:
    mov     [dot], r12
    mov     byte [dot_seen], 1
    mov     ebp, PM_ALL | PM_FILTER
    call    print_msg
    jmp     page_out
.eof:
    mov     rsi, m_eof
    jmp     out_str
.list:
    call    parse_list
    test    rax, rax
    jz      .out
    mov     r13d, 2                     ;after this one, or from the start
.marked:
    inc     r12
    call    message
    jnc     .is_marked
    xor     r12d, r12d
    dec     r13d
    jnz     .marked
.out:
    ret
.is_marked:
    test    qword [rbx + MS.flags], F_MARK
    jnz     .show
    jmp     .marked

do_top:
    call    parse_list
    test    rax, rax
    jz      .out
    mov     rsi, v_toplines
    mov     edx, 5
    call    number_of
    mov     [list_n], rax
    mov     rax, .one
    call    for_marked
.out:
    ret
.one:
    mov     ebp, PM_ALL | PM_FILTER
    call    print_msg
    mov     rcx, [list_n]
    inc     rcx                         ;with "Message 1:"
    mov     rsi, [outbuf + GB.ptr]
    mov     rdx, rsi
    add     rdx, [outbuf + GB.len]
.line:
    dec     rcx
    js      .cut
.char:
    cmp     rsi, rdx
    jae     .cut
    lodsb
    cmp     al, 10
    jne     .char
    jmp     .line
.cut:
    sub     rsi, [outbuf + GB.ptr]
    mov     [outbuf + GB.len], rsi
    jmp     print_out

do_size:
    call    parse_list
    test    rax, rax
    jz      .out
    mov     rax, .one
    call    for_marked
.out:
    ret
.one:
    mov     rax, r12
    call    out_uint
    mov     rsi, m_box
    call    out_str
    mov     rax, [rbx + MS.lines]
    call    out_uint
    mov     al, '/'
    call    out_byte
    mov     rax, [rbx + MS.len]
    call    out_uint
    mov     al, 10
    jmp     out_byte

do_number:
    cmp     byte [rsi], 0
    je      .current
    call    parse_list
    test    rax, rax
    jz      .out
    mov     rax, .one
    jmp     for_marked
.current:
    mov     r12, [dot]
.one:
    mov     rax, r12
    call    out_uint
    mov     al, 10
    jmp     out_byte
.out:
    ret

; do_from: the lines about the messages of a list
do_from:
    call    parse_list
    test    rax, rax
    jz      .out
    mov     r12d, 1                     ;the current one is marked
.next:
    call    message
    jc      .last
    test    qword [rbx + MS.flags], F_MARK
    jz      .skip
    call    head_line
    mov     r14, r12
.skip:
    inc     r12
    jmp     .next
.last:
    mov     [dot], r14
.out:
    ret

all_heads:
    mov     r12d, 1
.next:
    call    message
    jc      .out
    call    head_line
    inc     r12
    jmp     .next
.out:
    ret

; head_line: ">N  1 alice@x.org        Mon Dec 28 10:00   11/186   subject"
head_line:
    push    r13
    push    r14
    push    r15
    mov     al, ' '
    cmp     r12, [dot]
    jne     .not_current
    mov     al, '>'
.not_current:
    call    out_byte
    mov     rcx, [rbx + MS.flags]
    mov     eax, ecx
    and     eax, F_READ | F_NEW
    mov     dl, ' '
    cmp     eax, F_NEW
    jne     .old
    mov     dl, 'N'
.old:
    test    eax, eax
    jnz     .known
    mov     dl, 'U'
.known:
    test    ecx, F_SAVED
    jz      .not_saved
    mov     dl, '*'
.not_saved:
    test    ecx, F_HOLD
    jz      .not_held
    mov     dl, 'P'
.not_held:
    test    ecx, F_MBOX
    jz      .not_mbox
    mov     dl, 'M'
.not_mbox:
    test    ecx, F_DELETED
    jz      .not_deleted
    mov     dl, 'D'
.not_deleted:
    mov     al, dl
    call    out_byte
    mov     rax, r12
    mov     r8d, 3
    mov     r9b, ' '
    call    out_uint_pad
    mov     al, ' '
    call    out_byte
    call    sender_of
    mov     r13, rax
    mov     rsi, v_showto
    call    value
    jz      .name
    mov     rsi, r13
    call    is_me
    jne     .name
    mov     rsi, f_to
    call    get_header
    test    rax, rax
    jz      .name
    mov     r13, rax
    mov     rsi, n_to
    call    out_str
    mov     rsi, r13
    mov     r14d, 14
    jmp     .padded
.name:
    mov     rsi, r13
    mov     r14d, 18
.padded:
    call    .field
    mov     al, ' '
    call    out_byte
    call    envelope_of                 ;the date is after it
    xor     esi, esi
.length:
    inc     rsi
    cmp     byte [rax + rsi - 1], 0
    jne     .length
    mov     rcx, [rbx + MS.start]
    lea     rsi, [rcx + rsi + 5]
    mov     r15, [rbx + MS.header]
    mov     r14d, 16
    cmp     rcx, r15                    ;there is no "From " line
    jne     .date
    mov     rsi, r15
.date:
    cmp     rsi, r15
    jae     .blank
    cmp     byte [rsi], ' '
    jne     .date_char
    inc     rsi
    jmp     .date
.date_char:
    cmp     rsi, r15
    jae     .blank
    lodsb
    cmp     al, 10
    je      .blank
    call    .byte
    dec     r14d
    jnz     .date_char
    jmp     .counts
.blank:
    mov     al, ' '
    call    out_byte
    dec     r14d
    jnz     .blank
.counts:
    mov     al, ' '
    call    out_byte
    mov     rax, [rbx + MS.lines]
    mov     r8d, 4
    mov     r9b, ' '
    call    out_uint_pad
    mov     al, '/'
    call    out_byte
    mov     rax, [rbx + MS.len]
    call    fmt_uint
    mov     r14, rdx
    call    out_buf
.pad:
    cmp     r14, 5
    jae     .subject
    mov     al, ' '
    call    out_byte
    inc     r14
    jmp     .pad
.subject:
    mov     al, ' '
    call    out_byte
    mov     rsi, f_subject
    call    get_header
    test    rax, rax
    jz      .end
    mov     rsi, rax
    mov     r14d, 27
.subject_char:
    lodsb
    test    al, al
    jz      .end
    mov     cl, al
    and     cl, 0xc0
    cmp     cl, 0x80                    ;it belongs to the letter before
    je      .same_letter
    dec     r14d
    js      .end
.same_letter:
    call    .byte
    jmp     .subject_char
.end:
    mov     al, 10
    call    out_byte
    pop     r15
    pop     r14
    pop     r13
    ret
.field:                                 ;r14d columns of rsi
    lodsb
    test    al, al
    jz      .fill
    call    .byte
    dec     r14d
    jnz     .field
    ret
.fill:
    mov     al, ' '
    call    out_byte
    dec     r14d
    jnz     .fill
    ret
.byte:                                  ;nothing for the terminal to obey
    push    rsi
    cmp     al, ' '
    jb      .control
    cmp     al, 127
    jne     .fine
.control:
    mov     al, '?'
.fine:
    call    out_byte
    pop     rsi
    ret

; page_size: rax = lines of messages on a screen
page_size:
    mov     rsi, v_screen
    xor     edx, edx
    call    number_of
    test    rax, rax
    jnz     .out
    call    screen_rows
    sub     rax, 4
    jg      .out
    mov     eax, 1
.out:
    ret

; show_page: the screenful with the current message
show_page:
    call    page_size
    mov     rcx, rax
    mov     rax, [dot]
    dec     rax
    js      .out
    xor     edx, edx
    div     rcx
    mul     rcx
    lea     r12, [rax + 1]
    mov     r13, rcx
.next:
    call    message
    jc      .out
    test    byte [rbx + MS.flags], F_DELETED
    jnz     .skip
    call    head_line
.skip:
    inc     r12
    dec     r13
    jnz     .next
.out:
    ret

do_headers:
    cmp     byte [rsi], 0
    je      show_page
    call    parse_list
    test    rax, rax
    jz      show_page.out
    mov     r12d, 1
.first:
    call    message
    test    qword [rbx + MS.flags], F_MARK
    jnz     .found
    inc     r12
    jmp     .first
.found:
    mov     [dot], r12
    mov     byte [dot_seen], 0
    jmp     show_page

do_scroll:
    push    rsi
    call    page_size
    pop     rsi
    mov     rcx, rax
    mov     rax, [dot]
    dec     rax
    xor     edx, edx
    div     rcx
    mul     rcx
    cmp     byte [rsi], '-'
    je      .back
    add     rax, rcx
    mov     rsi, m_bottom
    cmp     rax, [msg_count]
    jae     .edge
.go:
    inc     rax
    mov     [dot], rax
    mov     byte [dot_seen], 0
    jmp     show_page
.back:
    sub     rax, rcx
    jns     .go
    mov     rsi, m_top
.edge:
    call    out_str
    ret

; summary: "box": 3 messages 1 new 2 unread
summary:
    mov     al, '"'
    call    out_byte
    mov     rsi, [box]
    call    out_str
    mov     al, '"'
    call    out_byte
    mov     rsi, m_box
    call    out_str
    mov     rax, [msg_count]
    mov     rsi, m_messages
    cmp     rax, 1
    jne     .many
    mov     rsi, m_message
.many:
    push    rsi
    call    out_uint
    pop     rsi
    call    out_str
    mov     r13d, F_READ | F_NEW
    mov     r14d, F_NEW
    mov     r15, m_new
    call    .count
    mov     r13d, F_READ
    xor     r14d, r14d
    mov     r15, m_unread
    call    .count
    mov     r13d, F_DELETED
    mov     r14d, r13d
    mov     r15, m_deleted
    call    .count
    mov     r13d, F_SAVED
    mov     r14d, r13d
    mov     r15, m_saved
    call    .count
    mov     al, 10
    jmp     out_byte
.count:
    xor     ebp, ebp
    mov     r12d, 1
.next:
    call    message
    jc      .counted
    mov     rax, [rbx + MS.flags]
    and     rax, r13
    cmp     rax, r14
    jne     .other
    inc     rbp
.other:
    inc     r12
    jmp     .next
.counted:
    test    rbp, rbp
    jz      .out
    mov     al, ' '
    call    out_byte
    mov     rax, rbp
    call    out_uint
    mov     rsi, r15
    call    out_str
.out:
    ret

; do_delete: and the message after it is the current one
do_dp:
    mov     r15d, 1
    jmp     delete_list
do_delete:
    xor     r15d, r15d
delete_list:
    call    parse_list
    test    rax, rax
    jz      .out
    mov     rax, .one
    call    for_marked
    mov     r12, [dot]
.up:
    inc     r12
    call    message
    jc      .before
    test    byte [rbx + MS.flags], F_DELETED
    jnz     .up
    mov     [dot], r12
    mov     byte [dot_seen], 0
    test    r15d, r15d
    jnz     .show
    mov     rsi, v_autoprint
    call    value
    jz      .out
.show:
    jmp     do_next.show
.before:                                ;the one before when it was the last
    test    r15d, r15d
    jz      .down_from
    mov     rsi, m_eof
    call    out_str
.down_from:
    mov     r12, [dot]
.down:
    dec     r12
    jz      .out
    call    message
    test    byte [rbx + MS.flags], F_DELETED
    jnz     .down
    mov     [dot], r12
.out:
    ret
.one:
    or      qword [rbx + MS.flags], F_DELETED
    ret

do_undelete:
    call    parse_deleted
    test    rax, rax
    jz      .out
    mov     rax, .one
    call    for_marked
    mov     byte [dot_seen], 0
.out:
    ret
.one:
    and     qword [rbx + MS.flags], ~F_DELETED
    ret

    %macro  SET_FLAGS 2                 ;to set, to clear
    call    parse_list
    test    rax, rax
    jz      %%out
    mov     rax, %%one
    call    for_marked
%%out:
    ret
%%one:
    and     qword [rbx + MS.flags], ~(%2)
    or      qword [rbx + MS.flags], %1
    ret
    %endmacro
do_hold:
    SET_FLAGS F_HOLD, F_MBOX
do_mbox:
    SET_FLAGS F_MBOX, F_HOLD
do_touch:
    SET_FLAGS F_TOUCH, 0
do_new:
    SET_FLAGS 0, F_READ | F_NEW | F_MBOX

; do_save, do_copy, do_write: rsi = "[LIST] FILE"
do_save:
    mov     ebp, PM_ALL
    mov     r15d, F_SAVED
    jmp     save_list
do_copy:
    mov     ebp, PM_ALL
    xor     r15d, r15d
    jmp     save_list
do_write:
    mov     ebp, PM_BODY
    mov     r15d, F_SAVED
save_list:
    call    save_split
    mov     r13, rax
    test    rax, rax
    jnz     .named
    cmp     ebp, PM_BODY
    je      save_no_file
    push    rsi
    call    mbox_name
    pop     rsi
    mov     r13, rax
.named:
    call    parse_list
    test    rax, rax
    jz      save_marked.out
    mov     rsi, r13
    call    file_name
    mov     r13, rax
save_marked:                            ;r13 = file
    mov     rax, .one
    call    for_marked
    mov     rdi, r13
    mov     rsi, outbuf
    call    append_file
    mov     qword [outbuf + GB.len], 0
    jc      .out
    push    rax
    mov     al, '"'
    call    out_byte
    mov     rsi, r13
    call    out_str
    pop     rax
    mov     rsi, m_appended
    test    al, al
    jz      .say
    mov     rsi, m_newfile
.say:
    call    out_str
    test    r15d, r15d
    jz      .out
    mov     rax, .saved
    call    for_marked
.out:
    ret
.one:
    or      qword [rbx + MS.flags], F_READ | F_TOUCH
    mov     rdi, outbuf
    mov     ecx, ebp
    call    put_msg
    cmp     ebp, PM_BODY
    jne     end_message
    ret
.saved:
    or      qword [rbx + MS.flags], F_SAVED
    ret
save_no_file:
    mov     rsi, m_args
    mov     rdi, .write
    jmp     complain_of
section .rodata
.write:
    db      "write", 0
section .text

; end_message: there is an empty line at the end of [outbuf]
end_message:
    mov     rdi, outbuf
    mov     rcx, [outbuf + GB.len]
    mov     rdx, [outbuf + GB.ptr]
    cmp     rcx, 2
    jb      .newline
    cmp     byte [rdx + rcx - 1], 10
    jne     .two
    cmp     byte [rdx + rcx - 2], 10
    je      .out
.newline:
    mov     al, 10
    jmp     gb_byte
.two:
    mov     al, 10
    call    gb_byte
    jmp     gb_byte
.out:
    ret

; save_split: rsi = "[LIST] FILE" -> rax = file or 0, rsi = list
save_split:
    push    rsi
    call    last_word
    pop     rsi
    jnc     .out
    xor     eax, eax
.out:
    ret

; do_save_author: the file has the name of the first sender
do_save_author:
    mov     r15d, F_SAVED
    jmp     author_list
do_copy_author:
    xor     r15d, r15d
author_list:
    mov     ebp, PM_ALL
    call    parse_list
    test    rax, rax
    jz      .out
    mov     r12d, 1
.first:
    call    message
    test    qword [rbx + MS.flags], F_MARK
    jnz     .found
    inc     r12
    jmp     .first
.found:
    call    sender_of
    mov     rsi, rax
    call    author_file
    mov     r13, rax
    jmp     save_marked
.out:
    ret

; author_file: rsi = addresses -> rax = a file with the name of the first one, in
; the folder when the variable outfolder is set
author_file:
    call    next_addr
    jnc     .copy
    mov     rax, s_dash
.copy:
    push    rbx
    mov     rbx, rax
    mov     rsi, v_outfolder
    call    value
    mov     rdi, out2
    mov     qword [out2 + GB.len], 0
    jz      .name
    mov     al, '+'
    call    gb_byte
.name:
    mov     rdi, out2
.char:
    mov     al, [rbx]
    inc     rbx
    test    al, al
    jz      .end
    cmp     al, '@'
    je      .end
    cmp     al, '/'                     ;a sender does not choose directories
    je      .replace
    cmp     al, '.'
    jne     .put
    cmp     qword [out2 + GB.len], 0
    jne     .put
.replace:
    mov     al, '_'
.put:
    call    gb_byte
    jmp     .char
.end:
    call    gb_end
    mov     rsi, rax
    call    str_dup
    cmp     byte [rax], '+'
    jne     .out
    mov     rsi, rax
    call    file_name
.out:
    pop     rbx
    ret

; do_pipe: rsi = "[[LIST] COMMAND]"
do_pipe:
    call    save_split
    mov     r13, rax
    test    rax, rax
    jnz     .list
    push    rsi
    mov     rsi, v_cmd
    call    value
    pop     rsi
    mov     r13, rax
    jnz     .list
    mov     rsi, m_nocmd
    jmp     complain
.list:
    call    parse_list
    test    rax, rax
    jz      .out
    mov     ebp, PM_ALL | PM_FILTER
    mov     rax, .one
    call    for_marked
    mov     rdi, r13
    mov     rsi, outbuf
    xor     edx, edx
    call    run_shell
    mov     qword [outbuf + GB.len], 0
.out:
    ret
.one:
    or      qword [rbx + MS.flags], F_READ | F_TOUCH
    mov     rdi, outbuf
    mov     ecx, ebp
    call    put_msg
    mov     rsi, v_page
    call    value
    jz      .out
    mov     al, 12
    mov     rdi, outbuf
    jmp     gb_byte

; do_edit, do_visual
do_edit:
    mov     rbp, edit_with_editor
    jmp     edit_list
do_visual:
    mov     rbp, edit_with_visual
edit_list:
    call    parse_list
    test    rax, rax
    jz      .out
    mov     rax, .one
    call    for_marked
.out:
    ret
.one:
    mov     rdi, outbuf
    mov     ecx, PM_FROM
    call    put_msg
    mov     rdi, outbuf
    call    rbp
    jc      .drop
    call    end_message
    call    take_edited
    mov     [rbx + MS.start], rax
    mov     [rbx + MS.len], rdx
    call    parse_msg
    or      qword [rbx + MS.flags], F_EDITED | F_READ | F_TOUCH
.drop:
    mov     qword [outbuf + GB.len], 0
    ret

; take_edited: rax, rdx = the text in [outbuf], for good
take_edited:
    mov     rdx, [outbuf + GB.len]
    mov     rsi, [outbuf + GB.ptr]
    push    rdx
    call    str_dupn
    pop     rdx
    ret

; edit_with_editor, edit_with_visual: the GB rdi in an editor -> CF when that
; fails, and then it is as before
edit_with_visual:
    mov     rsi, v_visual
    mov     rdx, d_visual
    jmp     edit_text
edit_with_editor:
    mov     rsi, v_editor
    mov     rdx, d_editor
edit_text:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    rdi
    call    value_or
    mov     r13, rax
    mov     rsi, v_tmpdir
    mov     rdx, tmp_dir
    call    value_or
    mov     rdi, out2
    mov     qword [out2 + GB.len], 0
    mov     rsi, rax
    call    gb_str
    mov     rsi, tmp_name
    call    gb_str
    mov     eax, SYS_GETPID
    syscall
    mov     rdi, out2
    call    gb_num
    call    gb_end
    mov     rsi, rax
    call    str_dup
    mov     r12, rax
    pop     rbx
    mov     eax, SYS_OPEN
    mov     rdi, r12
    mov     esi, NEW_FILE
    mov     edx, 0o600
    syscall
    test    rax, rax
    js      .failed
    mov     r14, rax
    mov     rdi, rax
    mov     rsi, [rbx + GB.ptr]
    mov     rdx, [rbx + GB.len]
    call    write_all
    pushf
    push    rax
    mov     eax, SYS_CLOSE
    mov     rdi, r14
    syscall
    pop     rax
    popf
    jc      .remove
    mov     rdi, out2                   ;EDITOR FILE
    mov     qword [out2 + GB.len], 0
    mov     rsi, r13
    call    gb_str
    mov     al, ' '
    call    gb_byte
    mov     rsi, r12
    call    gb_str
    call    gb_end
    mov     rsi, rax
    call    str_dup
    mov     rdi, rax
    xor     esi, esi
    xor     edx, edx
    call    run_shell
    test    eax, eax
    jnz     .bad_editor
    push    qword [rbx + GB.len]
    mov     qword [rbx + GB.len], 0
    mov     rdi, r12
    mov     rsi, rbx
    call    read_file
    pop     rax
    jc      .unlink
    call    .unlink
    clc
    jmp     .out
.bad_editor:
    mov     rsi, m_status
    call    complain
    call    .unlink
    stc
    jmp     .out
.remove:
    push    rax
    call    .unlink
    pop     rax
.failed:
    mov     rdi, r12
    call    warn_errno
    stc
.out:
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret
.unlink:
    mov     eax, SYS_UNLINK
    mov     rdi, r12
    syscall
    ret

; do_bang: a command of the shell
do_bang:
    push    rsi
    mov     rsi, v_bang                 ;"!" in it is the last command
    call    value
    pop     rsi
    jz      .run
    mov     rdi, outbuf
    mov     al, [rsi]
.char:
    lodsb
    test    al, al
    jz      .joined
    cmp     al, '\'
    je      .escape
    cmp     al, '!'
    jne     .put
    push    rsi
    mov     rsi, [.last]
    test    rsi, rsi
    jz      .none
    call    gb_str
.none:
    pop     rsi
    jmp     .char
.escape:
    cmp     byte [rsi], '!'
    jne     .put
    lodsb
.put:
    call    gb_byte
    jmp     .char
.joined:
    call    take_out
    mov     [.last], rax
    mov     rsi, rax
.run:
    mov     rdi, rsi
    xor     esi, esi
    xor     edx, edx
    call    run_shell
    mov     al, '!'
    call    out_byte
    mov     al, 10
    jmp     out_byte
section .bss
.last:
    resq    1
section .text

do_shell:
    mov     rsi, v_shell
    mov     rdx, def_sh
    call    value_or
    mov     [argv], rax
    mov     qword [argv + 8], 0
    mov     rdi, argv
    xor     esi, esi
    xor     edx, edx
    jmp     run_argv

do_echo:
    call    next_word
    jc      .end
    push    rsi
    mov     rsi, rax
    call    out_str
    pop     rsi
    cmp     byte [rsi], 0
    je      .end
    mov     al, ' '
    push    rsi
    call    out_byte
    pop     rsi
    jmp     do_echo
.end:
    mov     al, 10
    jmp     out_byte

do_help:
    mov     rsi, m_help
    jmp     out_str

do_commands:
    mov     rbx, commands
.next:
    cmp     byte [rbx], 0
    je      .end
    movzx   edx, byte [rbx + 1]
    lea     rsi, [rbx + 2]
    lea     rbx, [rbx + rdx + 4]
    call    out_buf
    mov     al, ' '
    call    out_byte
    jmp     .next
.end:
    mov     al, 10
    jmp     out_byte

do_cd:
    call    next_word
    jnc     .named
    mov     word [stat_buf], '~'
    mov     rax, stat_buf
.named:
    mov     rsi, rax
    call    file_name
    mov     rbx, rax
    mov     rdi, rax
    mov     eax, SYS_CHDIR
    syscall
    test    rax, rax
    jns     .out
    mov     rdi, rbx
    call    warn_errno
.out:
    ret

do_source:
    call    next_word
    jc      .out
    mov     rsi, rax
    call    file_name
    mov     rbx, rax
    mov     rdi, rax
    mov     eax, SYS_OPEN
    xor     esi, esi
    syscall
    mov     rdi, rax
    test    rax, rax
    jns     run_input
    mov     rdi, rbx
    call    warn_errno
.out:
    ret

; do_if: "if s" for sending and "if r" for reading
do_if:
    mov     rcx, [input]
    mov     qword [rcx + INPUT.in_if], 1
    mov     al, [rsi]
    or      al, 32
    cmp     al, 's'
    je      .send
    cmp     al, 't'
    je      .terminal
    cmp     al, 'r'
    jne     .bad
    movzx   eax, byte [reading]
    xor     eax, 1
    jmp     .set
.send:
    movzx   eax, byte [reading]
    jmp     .set
.terminal:
    movzx   eax, byte [interactive]
    xor     eax, 1
.set:
    mov     [rcx + INPUT.if], rax
    ret
.bad:
    mov     rdi, rsi
    mov     rsi, m_args
    jmp     complain_of

do_else:
    mov     rcx, [input]
    cmp     qword [rcx + INPUT.in_if], 0
    je      do_endif.none
    xor     qword [rcx + INPUT.if], 1
    ret
do_endif:
    mov     rcx, [input]
    cmp     qword [rcx + INPUT.in_if], 0
    je      .none
    mov     qword [rcx + INPUT.in_if], 0
    mov     qword [rcx + INPUT.if], 0
    ret
.none:
    mov     rsi, m_no_if
    jmp     complain

; do_set: names, noNAME, or NAME=VALUE; without any, print them
do_set:
    cmp     byte [rsi], 0
    je      .print
.next:
    call    next_word
    jc      .out
    push    rsi
    mov     rbx, rax
    mov     rdx, s_empty
.char:
    mov     cl, [rax]
    test    cl, cl
    jz      .no_value
    cmp     cl, '='
    je      .value
    inc     rax
    jmp     .char
.value:
    mov     byte [rax], 0
    lea     rdx, [rax + 1]
    jmp     .set
.no_value:
    cmp     word [rbx], 'no'
    jne     .set
    cmp     byte [rbx + 2], 0
    je      .set
    add     rbx, 2
    xor     edx, edx
.set:
    mov     rdi, vars
    mov     rsi, rbx
    call    tab_set
    jc      .full
    pop     rsi
    jmp     .next
.full:
    pop     rsi
    mov     rsi, m_full
    jmp     complain
.out:
    ret
.print:
    lea     rbx, [vars + TABLE.entries]
    mov     r12, [vars + TABLE.count]
.each:
    dec     r12
    js      .out
    mov     r13, [rbx + 8]
    test    r13, r13
    jz      .skip
    mov     rsi, [rbx]
    call    out_str
    cmp     byte [r13], 0
    je      .line
    mov     al, '='
    call    out_byte
    mov     al, '"'
    call    out_byte
    mov     rsi, r13
    call    out_str
    mov     al, '"'
    call    out_byte
.line:
    mov     al, 10
    call    out_byte
.skip:
    add     rbx, 16
    jmp     .each

do_unset:
    call    next_word
    jc      do_set.out
    push    rsi
    mov     rdi, vars
    mov     rsi, rax
    xor     edx, edx
    call    tab_set
    pop     rsi
    jmp     do_unset

; do_alias: "NAME ADDRESS..." adds to it, "NAME" prints it, "" prints all
do_alias:
    call    next_word
    jc      .all
    mov     rbx, rax
    mov     rdi, alias_tab
    push    rsi
    mov     rsi, rax
    call    tab_find
    pop     rsi
    mov     r12, rax
    cmp     byte [rsi], 0
    je      .one
    mov     rdi, outbuf
    mov     qword [outbuf + GB.len], 0
    test    r12, r12
    jz      .word
    push    rsi
    mov     rsi, [r12 + 8]
    call    gb_str
    pop     rsi
.word:
    call    next_word
    jc      .set
    push    rsi
    mov     rdi, outbuf
    cmp     qword [outbuf + GB.len], 0
    je      .first
    mov     rsi, s_comma
    call    gb_str
.first:
    mov     rsi, rax
    call    gb_str
    pop     rsi
    jmp     .word
.set:
    call    take_out
    mov     rdx, rax
    mov     rdi, alias_tab
    mov     rsi, rbx
    call    tab_set
    jnc     .out
    mov     rsi, m_full
    jmp     complain
.one:
    test    r12, r12
    jz      .out
    mov     rbx, r12
    jmp     .print
.all:
    lea     rbx, [alias_tab + TABLE.entries]
    mov     r12, [alias_tab + TABLE.count]
.each:
    dec     r12
    js      .out
    call    .print
    add     rbx, 16
    jmp     .each
.print:
    mov     rsi, [rbx]
    call    out_str
    mov     al, 9
    call    out_byte
    mov     rsi, [rbx + 8]
    call    out_str
    mov     al, 10
    call    out_byte
.out:
    ret

do_unalias:
    mov     r13, alias_tab
.next:
    call    next_word
    jc      do_alias.out
    push    rsi
    mov     rdi, r13
    mov     rsi, rax
    call    tab_del
    pop     rsi
    jmp     .next

; name_table: add the words at rsi to the table rdi, or print it
name_table:
    push    rbx
    push    r12
    mov     r12, rdi
    cmp     byte [rsi], 0
    je      .print
.next:
    call    next_word
    jc      .out
    push    rsi
    mov     rsi, rax
.lower:
    mov     al, [rsi]
    call    lower
    mov     [rsi], al
    inc     rsi
    test    al, al
    jnz     .lower
.back:
    dec     rsi
    cmp     byte [rsi - 1], 0
    jne     .back
    mov     rdi, r12
    mov     rdx, rsi
    call    tab_set
    pop     rsi
    jmp     .next
.print:
    mov     rbx, [r12 + TABLE.count]
    add     r12, TABLE.entries
.each:
    dec     rbx
    js      .out
    mov     rsi, [r12]
    call    out_str
    mov     al, 10
    call    out_byte
    add     r12, 16
    jmp     .each
.out:
    pop     r12
    pop     rbx
    ret

do_ignore:
    mov     rdi, ignored
    jmp     name_table
do_retain:
    mov     rdi, retained
    jmp     name_table
do_alternates:
    mov     rdi, alternate
    jmp     name_table

do_folders:
    call    folder_dir
    jnz     .set
    mov     rsi, m_nofolder
    jmp     complain
.set:
    mov     rbx, rax
    mov     rsi, v_lister
    mov     rdx, d_lister
    call    value_or
    mov     rdi, outbuf
    mov     rsi, rax
    call    gb_str
    mov     al, ' '
    call    gb_byte
    mov     rsi, rbx
    call    gb_str
    call    take_out
    mov     rdi, rax
    xor     esi, esi
    xor     edx, edx
    jmp     run_shell

; do_folder: go to another mailbox, or say which one this is
do_folder:
    call    next_word
    jc      summary
    mov     rsi, rax
    mov     bl, [rax]
    call    file_name
    mov     r12, rax
    mov     rdi, rax                    ;can it be read?
    mov     eax, SYS_ACCESS
    mov     esi, 4
    syscall
    test    rax, rax
    jns     .leave
    mov     rdi, r12
    call    warn_errno
    ret
.leave:
    cmp     qword [box], 0
    je      .load
    call    write_back
    jc      .out
    mov     rax, [box]
    mov     [old_box], rax
.load:
    mov     [box], r12
    cmp     bl, '%'
    sete    [is_system]
    mov     rdi, r12
    call    load_box
    jnc     .loaded
    mov     rdi, r12
    call    warn_errno
    mov     qword [msg_count], 0
    ret
.loaded:
    mov     byte [reading], 1
    call    summary
    mov     rsi, v_header
    mov     rdi, vars
    call    tab_find
    test    rax, rax
    jz      show_page
    cmp     qword [rax + 8], 0
    jne     show_page
.out:
    ret

; load_box: rdi = path -> [msgs], [dot], or CF and rax = -errno
load_box:
    push    rbx
    push    r12
    mov     eax, SYS_OPEN
    xor     esi, esi
    syscall
    test    rax, rax
    js      .failed
    mov     rbx, rax
    mov     eax, SYS_FLOCK
    mov     rdi, rbx
    mov     esi, 1                      ;LOCK_SH
    syscall
    mov     qword [slurp_ptr], 0        ;the old messages stay in memory
    mov     rdi, rbx
    call    slurp
    mov     rdi, rbx
    mov     eax, SYS_CLOSE
    syscall
    mov     rax, [slurp_err]
    test    rax, rax
    js      .failed
    mov     rsi, [slurp_ptr]
    mov     rdx, [slurp_len]
    mov     [box_len], rdx
    call    split_box
    mov     r12d, 1                     ;the first new one, or unread one, or 1
    mov     qword [dot], 0
    xor     ecx, ecx
.next:
    call    message
    jc      .chosen
    mov     rax, [rbx + MS.flags]
    mov     rdx, rax                    ;to see later whether it changes
    shl     rdx, 16
    or      [rbx + MS.flags], rdx
    and     eax, F_READ | F_NEW
    cmp     eax, F_NEW
    je      .new
    test    eax, eax
    jnz     .other
    test    ecx, ecx
    jnz     .other
    mov     ecx, r12d
.other:
    inc     r12
    jmp     .next
.new:
    mov     ecx, r12d
.chosen:
    test    ecx, ecx
    jnz     .set
    cmp     qword [msg_count], 0
    je      .set
    mov     ecx, 1
.set:
    mov     [dot], rcx
    mov     byte [dot_seen], 0
    pop     r12
    pop     rbx
    clc
    ret
.failed:
    pop     r12
    pop     rbx
    stc
    ret

do_exit:
    cmp     byte [reading], 0
    je      .out
    finish  0
.out:
    ret

do_quit:
    cmp     byte [reading], 0
    je      do_exit.out
    call    write_back
    jc      .failed
    movzx   edi, byte [failed]
    jmp     finish_rdi
.failed:
    finish  1

; write_back: the messages that were read go to mbox, and the others back to the
; mailbox -> CF after a message
; r13 = messages for mbox, r14 = messages that stay, r15 = something changed
write_back:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    push    rbp
    xor     r13d, r13d
    xor     r14d, r14d
    xor     r15d, r15d
    mov     qword [outbuf + GB.len], 0
    mov     qword [letter + GB.len], 0
    mov     rsi, v_hold
    call    value
    setnz   bpl
    movzx   ebp, bpl
    mov     rsi, v_keepsave
    call    value
    jz      .no_keepsave
    or      ebp, 2
.no_keepsave:
    mov     r12d, 1
.next:
    call    message
    jc      .sorted
    mov     rcx, [rbx + MS.flags]
    test    ecx, F_DELETED
    jnz     .drop
    cmp     byte [is_system], 0
    je      .stay
    test    ecx, F_HOLD
    jnz     .stay
    test    ecx, F_MBOX
    jnz     .move
    test    ecx, F_SAVED
    jz      .unsaved
    test    ebp, 2
    jz      .drop
.unsaved:
    test    ecx, F_TOUCH                ;only those of this time
    jz      .stay
    test    ebp, 1
    jnz     .stay
.move:
    inc     r13
    mov     rdi, outbuf
    call    .put
    mov     r15d, 1
    jmp     .counted
.drop:
    mov     r15d, 1
    jmp     .counted
.stay:
    inc     r14
    mov     rax, rcx                    ;did its status change?
    shr     rax, 16
    xor     rax, rcx
    test    eax, F_READ
    jnz     .changed
    test    ecx, F_NEW
    jnz     .changed
    test    ecx, F_EDITED
    jz      .same
.changed:
    mov     r15d, 1
.same:
    mov     rdi, letter
    call    .put
.counted:
    inc     r12
    jmp     .next
.put:
    and     qword [rbx + MS.flags], ~F_NEW
    mov     ecx, PM_ALL
    jmp     put_msg

.sorted:
    test    r15d, r15d
    jz      .good
    test    r13, r13
    jz      .write
    call    mbox_name                   ;first of all, so that nothing is lost
    mov     rbx, rax
    mov     rdi, rbx
    mov     rsi, outbuf
    call    append_file
    jc      .failed
    mov     rsi, m_moved
    mov     rax, r13
    mov     rdi, rbx
    call    .report
.write:
    call    replace_box
    jc      .failed
    test    r14, r14
    jz      .good
    cmp     byte [is_system], 0
    je      .good
    mov     rsi, m_kept
    mov     rax, r14
    mov     rdi, [box]
    call    .report
.good:
    clc
    jmp     .out
.failed:
    stc
.out:
    mov     qword [outbuf + GB.len], 0
    pop     rbp
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret
.report:                                ;"Held 2 messages in ..."
    push    rdi
    push    rax
    call    out_str
    mov     rax, [rsp]
    call    out_uint
    pop     rax
    mov     rsi, m_messages
    cmp     rax, 1
    jne     .many
    mov     rsi, m_message
.many:
    call    out_str
    mov     rsi, m_in
    call    out_str
    pop     rsi
    call    out_str
    mov     al, 10
    jmp     out_byte

; replace_box: the text in [letter] is the mailbox now, with what has come in the
; meantime after it -> CF after a message
replace_box:
    push    rbx
    push    r12
    mov     eax, SYS_OPEN
    mov     rdi, [box]
    mov     esi, 2                      ;O_RDWR
    syscall
    test    rax, rax
    js      .failed
    mov     rbx, rax
.lock:
    mov     eax, SYS_FLOCK
    mov     rdi, rbx
    mov     esi, LOCK_EX
    syscall
    cmp     rax, -EINTR
    je      .lock
    mov     eax, SYS_LSEEK
    mov     rdi, rbx
    mov     rsi, [box_len]
    xor     edx, edx
    syscall
    mov     eax, SYS_FSTAT
    mov     rdi, rbx
    mov     rsi, stat_buf
    syscall
    mov     rax, [stat_buf + 48]        ;st_size
    cmp     rax, [box_len]
    jb      .shorter
    mov     rdi, letter
    mov     rsi, rbx
    call    read_all
    jc      .failed_open
    mov     rsi, [letter + GB.ptr]
    mov     r12, [letter + GB.len]
    xor     r10d, r10d
.write:
    cmp     r10, r12
    jae     .written
    mov     eax, SYS_PWRITE
    mov     rdi, rbx
    mov     rsi, [letter + GB.ptr]
    add     rsi, r10
    mov     rdx, r12
    sub     rdx, r10
    push    r10
    syscall
    pop     r10
    test    rax, rax
    js      .failed_open
    add     r10, rax
    jmp     .write
.written:
    mov     eax, SYS_FTRUNCATE
    mov     rdi, rbx
    mov     rsi, r12
    syscall
    test    rax, rax
    js      .failed_open
    mov     [box_len], r12
    test    r12, r12
    jnz     .close
    cmp     byte [is_system], 0
    je      .close
    mov     rsi, v_keep                 ;remove an empty one
    call    value
    jnz     .close
    mov     eax, SYS_UNLINK
    mov     rdi, [box]
    syscall
.close:
    mov     eax, SYS_CLOSE
    mov     rdi, rbx
    syscall
    clc
    jmp     .out
.shorter:
    mov     eax, SYS_CLOSE
    mov     rdi, rbx
    syscall
    mov     rsi, [box]
    call    complain
    mov     rsi, m_changed
    call    err_str
    stc
    jmp     .out
.failed_open:
    push    rax
    mov     eax, SYS_CLOSE
    mov     rdi, rbx
    syscall
    pop     rax
.failed:
    push    rax
    call    out_flush
    pop     rax
    mov     rdi, [box]
    call    warn_errno
    stc
.out:
    pop     r12
    pop     rbx
    ret

;---------------------------------------------------------------- sending ------

; add_list: add the addresses rdx to the list that rdi points to
add_list:
    push    rbx
    mov     rbx, rdi
    mov     rdi, out2
    mov     qword [out2 + GB.len], 0
    mov     rsi, [rbx]
    test    rsi, rsi
    jz      .only
    cmp     byte [rsi], 0
    je      .only
    call    gb_str
    mov     rsi, s_comma
    call    gb_str
.only:
    mov     rsi, rdx
    call    gb_str
    call    gb_end
    mov     rsi, rax
    call    str_dup
    mov     [rbx], rax
    pop     rbx
    ret

; one_line: add the string rsi to the GB rdi. A newline in it would make up a
; field, so it becomes a space.
one_line:
    push    rax
.char:
    lodsb
    test    al, al
    jz      .out
    cmp     al, 10
    je      .space
    cmp     al, 13
    jne     .put
.space:
    mov     al, ' '
.put:
    call    gb_byte
    jmp     .char
.out:
    pop     rax
    ret

clear_letter:
    xor     eax, eax
    mov     [c_to], rax
    mov     [c_cc], rax
    mov     [c_bcc], rax
    mov     [c_subject], rax
    mov     [c_reference], rax
    mov     [c_record], rax
    mov     [text + GB.len], rax
    ret

do_mail:
    call    clear_letter
    mov     byte [c_trust], 1
    cmp     byte [rsi], 0
    je      .nobody
    mov     rdx, rsi
    mov     rdi, c_to
    call    add_list
mail_it:
    call    compose
    jc      .out
    call    send_letter
.out:
    ret
do_mail.nobody:
    mov     rsi, m_nobody
    jmp     complain

; do_reply: to the sender and all recipients; do_reply_sender: only to senders.
; The variable flipr exchanges them.
do_reply:
    xor     r14d, r14d
    jmp     reply_flip
do_reply_sender:
    mov     r14d, 1
reply_flip:
    push    rsi
    mov     rsi, v_flipr
    call    value
    setnz   al
    movzx   eax, al
    xor     r14d, eax
    pop     rsi
    xor     r15d, r15d
    jmp     reply_list
; do_followup: the same, and keep a copy in a file with the name of the author
do_followup:
    xor     r14d, r14d
    jmp     follow
do_followup_author:
    mov     r14d, 1
follow:
    mov     r15d, 1
reply_list:
    call    parse_list
    test    rax, rax
    jz      .out
    call    clear_letter
    mov     byte [c_trust], 0
    mov     rax, .one
    call    for_marked
    test    r15d, r15d
    jz      mail_it
    mov     rsi, [c_to]
    call    author_file
    mov     [c_record], rax
    jmp     mail_it
.out:
    ret
.one:
    cmp     qword [c_to], 0             ;the subject of the first
    jne     .sender
    mov     rsi, f_id
    call    get_header
    mov     [c_reference], rax
    mov     rsi, f_subject
    call    get_header
    test    rax, rax
    jz      .sender
    mov     rsi, rax
    mov     edx, [rax]
    or      edx, 0x2020
    and     edx, 0xffffff
    cmp     edx, 're:'
    je      .have_subject
    mov     rdi, outbuf
    push    rsi
    mov     rsi, s_re
    call    gb_str
    pop     rsi
    call    gb_str
    call    take_out
.have_subject:
    mov     [c_subject], rax
.sender:
    mov     rsi, f_reply
    call    get_header
    test    rax, rax
    jnz     .have_sender
    mov     rsi, h_from
    call    get_header
    test    rax, rax
    jnz     .have_sender
    call    sender_of
.have_sender:
    mov     rsi, rax
    mov     rdi, c_to
    xor     r8d, r8d
    call    add_safe
    test    r14d, r14d
    jnz     .out
    mov     rsi, f_to
    call    get_header
    test    rax, rax
    jz      .no_to
    mov     rsi, rax
    mov     rdi, c_to
    mov     r8d, 1
    call    add_safe
.no_to:
    mov     rsi, f_cc
    call    get_header
    test    rax, rax
    jz      .out
    mov     rsi, rax
    mov     rdi, c_cc
    mov     r8d, 1

; add_safe: add the addresses rsi to the list rdi, but none that is a file or an
; option, as somebody else wrote them. With r8 = 1, leave out the caller.
add_safe:
    push    rbx
    push    r12
    push    r13
    push    r14
    mov     r12, rdi
    mov     r13, r8
.next:
    call    next_addr
    jc      .out
    push    rsi
    mov     rbx, rax
    mov     r14, rdx
    call    is_file
    je      .refuse
    test    r13, r13
    jz      .add
    mov     rsi, rbx
    call    is_me
    je      .skip
.add:
    mov     rdx, r14
    mov     rdi, r12
    call    add_list
.skip:
    pop     rsi
    jmp     .next
.refuse:
    mov     rsi, rbx
    call    complain
    mov     rsi, m_refused
    call    err_str
    jmp     .skip
.out:
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; is_file: ZF when the address rbx is a file, or no address at all
is_file:
    mov     al, [rbx]
    test    al, al
    jz      .out
    cmp     al, '+'
    je      .out
    cmp     al, '-'
    je      .out
    cmp     al, '|'
    je      .out
    mov     rcx, rbx
.char:
    mov     al, [rcx]
    inc     rcx
    cmp     al, '/'
    je      .out
    test    al, al
    jnz     .char
    or      al, 1
.out:
    ret

; is_me: ZF when the address rsi is the caller
is_me:
    push    rbx
    push    r12
    push    r13
    mov     r13, rsi
    mov     rdi, [me]
    call    same_text
    je      .out
    call    host_name                   ;me@host
    mov     rdi, [me]
    mov     rsi, r13
.char:
    mov     al, [rdi]
    test    al, al
    jz      .host
    cmp     al, [rsi]
    jne     .others
    inc     rdi
    inc     rsi
    jmp     .char
.host:
    cmp     byte [rsi], '@'
    jne     .others
    inc     rsi
    mov     rdi, uts + 65
    call    same_text
    je      .out
.others:
    lea     rbx, [alternate + TABLE.entries]
    mov     r12, [alternate + TABLE.count]
.next:
    dec     r12
    js      .no
    mov     rdi, [rbx]
    add     rbx, 16
    mov     rsi, r13
    call    same_text
    jne     .next
    jmp     .out
.no:
    or      eax, 1
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret

host_name:                              ;at uts + 65
    push    rsi
    mov     eax, SYS_UNAME
    mov     rdi, uts
    syscall
    pop     rsi
    ret

; compose: read the letter -> CF when it is not to be sent
compose:
    push    rbx
    push    r12
    push    r13
    push    r14
    cmp     byte [interactive], 0
    je      .begin
    cmp     qword [c_subject], 0
    jne     .begin
    mov     rsi, v_asksub               ;on, unless it was turned off
    mov     rdi, vars
    call    tab_find
    test    rax, rax
    jz      .subject
    cmp     qword [rax + 8], 0
    je      .begin
.subject:
    mov     rsi, m_ask_subj
    call    ask
    jc      .interrupt_first
    mov     [c_subject], rax
.begin:
    xor     r12d, r12d                  ;interrupted once
.line:
    mov     byte [interrupted], 0
    call    get_line
    jc      .end
    xor     r12d, r12d
    cmp     byte [interactive], 0
    je      .add
    cmp     word [rsi], '.'
    jne     .escape
    mov     r13, rsi
    mov     rsi, v_dot
    call    value
    jnz     .finished
    mov     rsi, v_ignoreeof
    call    value
    jnz     .finished
    mov     rsi, r13
    mov     rdx, [line + GB.len]
    jmp     .add
.escape:
    mov     r13, rsi
    mov     r14, rdx
    mov     rsi, v_escape
    mov     rdi, vars
    call    tab_find
    mov     cl, '~'
    test    rax, rax
    jz      .have_escape
    mov     rax, [rax + 8]
    test    rax, rax
    jz      .no_escape
    mov     cl, [rax]
.have_escape:
    test    cl, cl
    jz      .no_escape
    cmp     [r13], cl
    jne     .no_escape
    inc     r13
    dec     r14
    cmp     [r13], cl                   ;twice for a line that begins with it
    je      .no_escape
    mov     rsi, r13
    call    escape
    jnc     .line
    cmp     al, 'x'
    je      .dropped
    cmp     al, 'q'
    je      .killed
    jmp     .finished
.no_escape:
    mov     rsi, r13
    mov     rdx, r14
.add:
    mov     rdi, text
    call    gb_buf
    mov     al, 10
    call    gb_byte
    jmp     .line
.end:
    cmp     byte [interrupted], 0
    je      .eof
.interrupt:
    mov     byte [interrupted], 0
    test    r12d, r12d
    jnz     .killed
.interrupt_first:
    mov     byte [interrupted], 0
    mov     r12d, 1
    mov     rsi, m_once
    call    out_str
    jmp     .line
.killed:
    call    save_dead
.dropped:
    stc
    jmp     .out
.eof:
    cmp     byte [interactive], 0
    je      .finished
    mov     rsi, v_ignoreeof
    call    value
    jz      .finished
    mov     rsi, m_dot
    call    complain
    jmp     .line
.finished:
    cmp     byte [interactive], 0
    je      .check
    mov     rsi, v_askcc
    call    value
    jz      .no_cc
    mov     rsi, m_ask_cc
    call    ask
    jc      .no_cc
    mov     rdx, rax
    mov     rdi, c_cc
    call    add_list
.no_cc:
    mov     rsi, v_askbcc
    call    value
    jz      .check
    mov     rsi, m_ask_bcc
    call    ask
    jc      .check
    mov     rdx, rax
    mov     rdi, c_bcc
    call    add_list
.check:
    clc
.out:
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; escape: rsi = the line after "~" -> CF when the letter ends, and then al = its
; letter
escape:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    push    rbp
    call    str_dup
    mov     rsi, rax
    mov     bl, [rsi]                   ;its letter, r12 = what is after it
    test    bl, bl
    jz      .unknown
    inc     rsi
    call    next_word.blanks
    mov     r12, rsi
    mov     rcx, .table
.find:
    mov     al, [rcx]
    test    al, al
    jz      .unknown
    cmp     al, bl
    je      .found
    add     rcx, 3
    jmp     .find
.found:
    movzx   eax, word [rcx + 1]
    lea     rax, [commands_base + rax]
    jmp     rax
.unknown:
    mov     byte [r12], 0
    mov     byte [stat_buf], bl
    mov     byte [stat_buf + 1], 0
    mov     rsi, m_escape
    mov     rdi, stat_buf
    call    complain_of
.good:
    clc
.out:
    pop     rbp
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret
.stop:
    mov     al, bl
    stc
    jmp     .out

    %macro  ESC 2
    db      %1
    dw      %2 - commands_base
    %endmacro
section .rodata
.table:
    ESC     '!', escape.shell
    ESC     '.', escape.stop
    ESC     'q', escape.stop
    ESC     'x', escape.stop
    ESC     ':', escape.command
    ESC     '_', escape.command
    ESC     '?', escape.help
    ESC     'a', escape.sign
    ESC     'A', escape.sign2
    ESC     'b', escape.bcc
    ESC     'c', escape.cc
    ESC     't', escape.to_list
    ESC     'd', escape.dead
    ESC     'e', escape.editor
    ESC     'v', escape.visual
    ESC     'f', escape.messages
    ESC     'F', escape.messages_all
    ESC     'm', escape.quoted
    ESC     'M', escape.quoted_all
    ESC     'h', escape.heads
    ESC     'i', escape.variable
    ESC     'p', escape.show
    ESC     'r', escape.insert
    ESC     '<', escape.insert
    ESC     's', escape.set_subject
    ESC     'w', escape.write
    ESC     '|', escape.filter
    db      0
section .text

.shell:
    mov     rdi, r12
    xor     esi, esi
    xor     edx, edx
    call    run_shell
    mov     al, '!'
    call    out_byte
    mov     al, 10
    call    out_byte
    jmp     .good
.command:                               ;not another letter inside this one
    cmp     byte [reading], 0
    je      .good
    mov     al, [r12]
    or      al, 32
    cmp     al, 'm'
    je      .maybe_mail
    cmp     al, 'r'
    je      .maybe_reply
    cmp     al, 'f'
    je      .maybe_follow
    cmp     al, 'q'
    je      .unknown
    cmp     al, 'x'
    je      .unknown
.run_command:
    mov     rsi, r12
    call    execute
    jmp     .continue
.maybe_mail:
    cmp     byte [r12 + 1], 'b'         ;mbox
    je      .run_command
    jmp     .unknown
.maybe_reply:
    cmp     word [r12 + 1], 'et'        ;retain
    je      .run_command
    jmp     .unknown
.maybe_follow:
    cmp     byte [r12], 'F'
    je      .unknown
    cmp     byte [r12 + 1], 'o'         ;followup
    je      .unknown
    jmp     .run_command
.help:
    mov     rsi, m_tilde
    call    out_str
    jmp     .good
.sign:
    mov     r12, v_sign
    jmp     .variable
.sign2:
    mov     r12, v_sign2
.variable:
    mov     rsi, r12
    call    value
    jz      .good
    mov     rdi, text
    mov     rsi, rax
.sign_char:                             ;"\n" and "\t" in it
    lodsb
    test    al, al
    jz      .sign_end
    cmp     al, '\'
    jne     .sign_put
    mov     al, 10
    cmp     byte [rsi], 'n'
    je      .sign_escape
    mov     al, 9
    cmp     byte [rsi], 't'
    je      .sign_escape
    mov     al, '\'
    jmp     .sign_put
.sign_escape:
    inc     rsi
.sign_put:
    call    gb_byte
    jmp     .sign_char
.sign_end:
    mov     al, 10
    call    gb_byte
    jmp     .good
.bcc:
    mov     rdi, c_bcc
    jmp     .add_to
.cc:
    mov     rdi, c_cc
    jmp     .add_to
.to_list:
    mov     rdi, c_to
.add_to:
    mov     byte [c_trust], 1
    mov     rdx, r12
    call    add_list
    jmp     .good
.dead:
    call    dead_name
    mov     r12, rax
    jmp     .insert_file
.insert:
    cmp     byte [r12], '!'
    je      .insert_output
    mov     rsi, r12
    call    next_word
    jc      .unknown
    mov     rsi, rax
    call    file_name
    mov     r12, rax
.insert_file:
    mov     r13, [text + GB.len]
    mov     rdi, r12
    mov     rsi, text
    call    read_file
    jc      .good
    mov     al, '"'
    call    out_byte
    mov     rsi, r12
    call    out_str
    mov     al, '"'
    call    out_byte
    mov     al, ' '
    call    out_byte
.inserted:                              ;"LINES/BYTES"
    call    whole_line
    mov     rdi, r13
    call    .sizes
    jmp     .good
.insert_output:
    lea     rdi, [r12 + 1]
    mov     r13, [text + GB.len]
    xor     esi, esi
    mov     rdx, text
    call    run_shell
    jmp     .inserted
.sizes:                                 ;of the letter after rdi
    mov     rcx, [text + GB.len]
    mov     rsi, [text + GB.ptr]
    xor     eax, eax
    mov     r8, rcx
    sub     r8, rdi
.count:
    cmp     rdi, rcx
    jae     .counted
    cmp     byte [rsi + rdi], 10
    lea     rdi, [rdi + 1]
    jne     .count
    inc     rax
    jmp     .count
.counted:
    push    r8
    call    out_uint
    mov     al, '/'
    call    out_byte
    pop     rax
    call    out_uint
    mov     al, 10
    jmp     out_byte
.editor:
    mov     rax, edit_with_editor
    jmp     .edit
.visual:
    mov     rax, edit_with_visual
.edit:
    mov     rdi, text
    call    rax
    call    whole_line
.continue:
    mov     rsi, m_continue
    call    out_str
    jmp     .good
.messages:
    mov     ebp, PM_FROM | PM_FILTER
    jmp     .take
.messages_all:
    mov     ebp, PM_FROM
.take:
    mov     r13, 0
    jmp     .marked
.quoted:
    mov     ebp, PM_FROM | PM_FILTER
    jmp     .prefix
.quoted_all:
    mov     ebp, PM_FROM
.prefix:
    mov     rsi, v_indent
    mov     rdx, d_indent
    call    value_or
    mov     r13, rax
.marked:
    cmp     byte [reading], 0
    je      .no_messages
    mov     rsi, r12
    call    parse_list
    test    rax, rax
    jz      .good
    mov     rsi, m_interp
    call    out_str
    mov     [indent], r13
    push    qword [dot]
    mov     rax, .message
    call    for_marked
    pop     qword [dot]
    mov     qword [indent], 0
    mov     al, 10
    call    out_byte
    jmp     .continue
.no_messages:
    mov     rsi, m_none
    call    complain
    jmp     .good
.message:
    or      qword [rbx + MS.flags], F_READ | F_TOUCH
    mov     rax, r12
    call    out_uint
    mov     al, ' '
    call    out_byte
    mov     rdi, text
    mov     ecx, ebp
    jmp     put_msg
.heads:
    mov     byte [c_trust], 1
    mov     r12, .fields
.head:
    mov     r13, [r12]                  ;what to ask, and where it goes
    test    r13, r13
    jz      .continue
    mov     r14, [r12 + 8]
    add     r12, 16
    mov     rsi, [r14]
    test    rsi, rsi
    jz      .no_old
    mov     rsi, r13
    call    out_str
    mov     rsi, .now
    call    out_str
    mov     rsi, [r14]
    call    out_str
    mov     r13, .new
.no_old:
    mov     rsi, r13
    call    ask
    jc      .continue
    cmp     byte [rax], 0
    je      .head
    mov     [r14], rax
    jmp     .head
section .rodata
.now:
    db      " is ", 0
.new:
    db      ", or", 0
.fields:
    dq      m_ask_to, c_to, m_ask_subj, c_subject, m_ask_cc, c_cc, m_ask_bcc, c_bcc, 0
section .text
.show:
    mov     rsi, m_rule
    call    out_str
    mov     rdi, outbuf
    mov     rsi, n_to
    mov     rdx, [c_to]
    call    put_field
    mov     rsi, n_subject
    mov     rdx, [c_subject]
    call    put_field
    mov     rsi, n_cc
    mov     rdx, [c_cc]
    call    put_field
    mov     rsi, n_bcc
    mov     rdx, [c_bcc]
    call    put_field
    mov     al, 10
    call    gb_byte
    mov     rsi, [text + GB.ptr]
    mov     rdx, [text + GB.len]
    call    gb_buf
    call    page_out
    jmp     .continue
.set_subject:
    mov     [c_subject], r12
    jmp     .good
.write:
    mov     rsi, r12
    call    next_word
    jc      .unknown
    mov     rsi, rax
    call    file_name
    mov     r12, rax
    mov     rdi, rax
    mov     rsi, text
    call    append_file
    jc      .good
    mov     al, '"'
    call    out_byte
    mov     rsi, r12
    call    out_str
    mov     al, '"'
    call    out_byte
    mov     al, ' '
    call    out_byte
    xor     edi, edi
    call    .sizes
    jmp     .good
.filter:
    mov     qword [outbuf + GB.len], 0
    mov     rdi, r12
    mov     rsi, text
    mov     rdx, outbuf
    call    run_shell
    test    eax, eax
    jnz     .filter_failed
    cmp     qword [outbuf + GB.len], 0
    je      .filter_failed
    mov     qword [text + GB.len], 0
    mov     rdi, text
    mov     rsi, [outbuf + GB.ptr]
    mov     rdx, [outbuf + GB.len]
    call    gb_buf
    mov     qword [outbuf + GB.len], 0
    call    whole_line
    jmp     .continue
.filter_failed:
    mov     qword [outbuf + GB.len], 0
    mov     rsi, m_status
    call    complain
    jmp     .continue

; whole_line: the letter ends with a newline
whole_line:
    mov     rdi, text
    mov     rcx, [text + GB.len]
    test    rcx, rcx
    jz      .out
    mov     rdx, [text + GB.ptr]
    cmp     byte [rdx + rcx - 1], 10
    je      .out
    mov     al, 10
    call    gb_byte
.out:
    ret

; put_field: rdi = GB, rsi = "Name: ", rdx = value, or 0 or "" for no field
put_field:
    test    rdx, rdx
    jz      .out
    cmp     byte [rdx], 0
    je      .out
    call    gb_str
    mov     rsi, rdx
    call    one_line
    mov     al, 10
    call    gb_byte
.out:
    ret

dead_name:
    mov     rsi, v_dead
    mov     rdx, home_dead
    call    value_or
    mov     rsi, rax
    jmp     home_name

; save_dead: the letter is not lost, unless the variable save is off
save_dead:
    push    rbx
    mov     rsi, v_save
    mov     rdi, vars
    call    tab_find
    test    rax, rax
    jz      .save
    cmp     qword [rax + 8], 0
    je      .out
.save:
    cmp     qword [text + GB.len], 0
    je      .out
    call    dead_name
    mov     rbx, rax
    mov     rdi, rax
    mov     rsi, text
    call    append_file
    jc      .out
    mov     rsi, m_dead
    mov     rdi, rbx
    call    complain_of
.out:
    pop     rbx
    ret

; expand: rsi = list of addresses -> rax = the same with the aliases replaced, or
; 0 when there are none; edx = depth
expand:
    push    rbx
    push    r12
    push    r13
    push    r14
    sub     rsp, 32
    mov     r13d, edx
    pxor    xmm0, xmm0
    movups  [rsp], xmm0
    movups  [rsp + 16], xmm0
    test    rsi, rsi
    jz      .end
.next:
    call    next_addr
    jc      .end
    mov     r12, rsi
    mov     rbx, rax
    mov     r14, rdx
    cmp     r13d, ALIAS_DEPTH
    jae     .plain
    mov     rdi, alias_tab
    mov     rsi, rbx
    call    tab_find
    test    rax, rax
    jz      .plain
    mov     rsi, [rax + 8]
    mov     rdi, rsi                    ;an alias for itself, or one with a name
    push    rsi
    mov     rsi, rbx
    call    same_text
    pop     rsi
    je      .plain
    lea     edx, [r13 + 1]
    call    expand
    test    rax, rax
    jz      .skip
    mov     r14, rax
    jmp     .add
.plain:
    test    r13d, r13d                  ;the caller is not told what they send
    jz      .add
    mov     rsi, rbx
    call    is_me
    jne     .add
    mov     rsi, v_metoo
    call    value
    jz      .skip
.add:
    mov     rdi, rsp
    cmp     qword [rsp + GB.len], 0
    je      .first
    mov     rsi, s_comma
    call    gb_str
.first:
    mov     rsi, r14
    call    gb_str
.skip:
    mov     rsi, r12
    jmp     .next
.end:
    xor     eax, eax
    cmp     qword [rsp + GB.len], 0
    je      .out
    mov     rdi, rsp
    call    gb_end
    mov     rsi, rax
    call    str_dup
.out:
    add     rsp, 32
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; collect: put the addresses in the list rsi into [rcpts], each once
collect:
    test    rsi, rsi
    jz      .out
.next:
    call    next_addr
    jc      .out
    push    rsi
    mov     rdi, rcpts
    mov     rsi, rax
    mov     rdx, rax
    call    tab_set
    pop     rsi
    jmp     .next
.out:
    ret

; send_letter: [text] and [c_...] to everybody; sets [failed]
send_letter:
    push    rbx
    push    r12
    push    r13
    push    r14
    cmp     byte [skip_empty], 0
    je      .send
    cmp     qword [text + GB.len], 0
    je      .out
.send:
    call    whole_line
    xor     edx, edx
    mov     rsi, [c_to]
    call    expand
    mov     [c_to], rax
    xor     edx, edx
    mov     rsi, [c_cc]
    call    expand
    mov     [c_cc], rax
    xor     edx, edx
    mov     rsi, [c_bcc]
    call    expand
    mov     [c_bcc], rax
    mov     qword [rcpts + TABLE.count], 0
    mov     rsi, [c_to]
    call    collect
    mov     rsi, [c_cc]
    call    collect
    mov     rsi, [c_bcc]
    call    collect
    cmp     qword [rcpts + TABLE.count], 0
    jne     .somebody
    mov     rsi, m_nobody
    call    complain
    jmp     .dead
.somebody:
    call    make_letter
    mov     qword [remote_n], 0
    lea     r12, [rcpts + TABLE.entries]
    mov     r13, [rcpts + TABLE.count]
    xor     r14d, r14d                  ;what went wrong
.each:
    dec     r13
    js      .delivered
    mov     rbx, [r12]
    add     r12, 16
    call    deliver
    adc     r14d, 0
    jmp     .each
.delivered:
    cmp     qword [remote_n], 0
    je      .record
    call    send_remote
    adc     r14d, 0
.record:
    mov     rax, [c_record]
    test    rax, rax
    jnz     .copy
    mov     rsi, v_record
    call    value
    jz      .done
    mov     rsi, rax
    call    file_name
.copy:
    mov     rdi, rax
    mov     rsi, envelope
    call    append_file
.done:
    test    r14d, r14d
    jz      .out
.dead:
    mov     byte [failed], 1
    call    save_dead
.out:
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; make_letter: [letter] = fields and text for other systems, [envelope] = that for
; a mailbox here
make_letter:
    mov     rdi, letter
    mov     qword [letter + GB.len], 0
    mov     rsi, n_from
    mov     rdx, [c_from]
    test    rdx, rdx
    jnz     .from
    call    gb_str
    mov     rsi, [me]
    call    one_line
    mov     al, '@'
    call    gb_byte
    call    host_name
    mov     rdi, letter
    mov     rsi, uts + 65
    call    one_line
    mov     al, 10
    call    gb_byte
    jmp     .fields
.from:
    call    put_field
.fields:
    mov     rsi, n_to
    mov     rdx, [c_to]
    call    put_field
    mov     rsi, n_cc
    mov     rdx, [c_cc]
    call    put_field
    mov     rsi, n_subject
    mov     rdx, [c_subject]
    call    put_field
    mov     eax, SYS_TIME
    xor     edi, edi
    syscall
    mov     [date_time], rax
    mov     rdi, rax
    call    local_time
    mov     rsi, date_field
    call    date_text
    mov     rdi, letter
    mov     rsi, n_date
    mov     rdx, date_out
    call    put_field
    mov     rsi, n_id
    call    gb_str
    mov     rsi, date_id
    call    date_text
    mov     rdi, letter
    mov     rsi, date_out
    call    gb_str
    push    rdi
    mov     eax, SYS_GETPID
    syscall
    pop     rdi
    call    gb_num
    inc     qword [.sent]
    mov     al, '.'
    call    gb_byte
    mov     rax, [.sent]
    call    gb_num
    mov     al, '@'
    call    gb_byte
    mov     rsi, uts + 65
    call    gb_str
    mov     al, '>'
    call    gb_byte
    mov     al, 10
    call    gb_byte
    mov     rsi, n_reply
    mov     rdx, [c_reference]
    call    put_field
    mov     rsi, n_refs
    mov     rdx, [c_reference]
    call    put_field
    mov     rcx, [text + GB.len]        ;is there more than ASCII?
    mov     rdx, [text + GB.ptr]
.byte:
    dec     rcx
    js      .plain
    cmp     byte [rdx + rcx], 0
    jns     .byte
    mov     rsi, n_mime
    call    gb_str
.plain:
    mov     rsi, [c_fields]
    test    rsi, rsi
    jz      .text
    call    gb_str
.text:
    mov     al, 10
    call    gb_byte

    mov     rdi, envelope
    mov     qword [envelope + GB.len], 0
    mov     rsi, n_env
    call    gb_str
    mov     rsi, [me]
    call    one_line
    mov     al, ' '
    call    gb_byte
    mov     rsi, date_env
    call    date_text
    mov     rdi, envelope
    mov     rsi, date_out
    call    gb_str
    mov     al, 10
    call    gb_byte
    mov     rsi, [letter + GB.ptr]
    mov     rdx, [letter + GB.len]
    call    gb_buf
    push    r12
    push    r13
    mov     rsi, [text + GB.ptr]
    mov     r12, rsi
    add     r12, [text + GB.len]
.line:
    cmp     rsi, r12
    jae     .last
    mov     r13, rsi
.quoted:
    cmp     rsi, r12
    jae     .copy
    cmp     byte [rsi], '>'
    jne     .is_from
    inc     rsi
    jmp     .quoted
.is_from:
    mov     rdx, r12
    call    at_envelope
    jne     .copy
    mov     al, '>'
    call    gb_byte
.copy:
    mov     rsi, r13
    call    skip_line
    mov     rdx, rsi
    sub     rdx, r13
    push    rsi
    mov     rsi, r13
    call    gb_buf
    pop     rsi
    jmp     .line
.last:
    pop     r13
    pop     r12
    mov     al, 10                      ;an empty line goes between messages
    call    gb_byte
    mov     rdi, letter
    mov     rsi, [text + GB.ptr]
    mov     rdx, [text + GB.len]
    jmp     gb_buf
section .bss
.sent:
    resq    1
section .text

; deliver: the letter to the address rbx, or note it in [remote] -> CF after a
; message
deliver:
    cmp     byte [c_trust], 0
    je      .user
    mov     al, [rbx]
    cmp     al, '+'
    je      .file
    cmp     al, '/'
    je      .file
    cmp     al, '~'
    je      .file
    cmp     al, '.'
    je      .file
    mov     rcx, rbx
    xor     edx, edx
.char:
    mov     al, [rcx]
    inc     rcx
    cmp     al, '@'                     ;"a/b@host" is no file
    je      .user
    cmp     al, '/'
    sete    ah
    or      dl, ah
    test    al, al
    jnz     .char
    test    dl, dl
    jz      .user
.file:
    mov     rsi, rbx
    call    file_name
    jmp     .append
.user:
    mov     rsi, rbx
    call    is_own
    jne     .other
    call    my_box
.append:
    mov     rdi, rax
    mov     rsi, envelope
    jmp     append_file
.other:
    mov     rdi, rbx
    call    name_uid
    jc      .remote
    mov     rdi, out2
    mov     qword [out2 + GB.len], 0
    mov     rsi, var_mail
    call    gb_str
    mov     rsi, rbx
    call    gb_str
    call    gb_end
    mov     rsi, rax
    call    str_dup
    jmp     .append
.remote:
    call    mta
    mov     rdi, rax
    mov     eax, SYS_ACCESS
    mov     esi, 1                      ;X_OK
    syscall
    test    rax, rax
    js      .nobody
    cmp     byte [rbx], '-'
    je      .nobody
    mov     rcx, [remote_n]
    cmp     rcx, TABLE_MAX
    jae     .nobody
    mov     [remote + rcx*8 + 40], rbx
    inc     qword [remote_n]
    clc
    ret
.nobody:
    mov     rsi, rbx
    call    complain
    mov     rsi, m_nomta
    call    err_str
    stc
    ret

is_own:                                 ;ZF: me, or me@host
    push    qword [alternate + TABLE.count]
    mov     qword [alternate + TABLE.count], 0
    call    is_me
    pop     qword [alternate + TABLE.count]
    ret

mta:
    mov     rsi, v_sendmail
    mov     rdx, def_mta
    jmp     value_or

; send_remote: sendmail -i [-f FROM] -- ADDRESS...
send_remote:
    call    mta
    mov     rdi, remote + 16
    mov     rdx, [c_from]
    test    rdx, rdx
    jz      .no_from
    mov     rsi, rdx
    push    rax
    call    next_addr
    mov     rdx, rax
    pop     rax
    mov     rdi, remote
    mov     qword [rdi + 16], mta_f
    mov     [rdi + 24], rdx
.no_from:
    mov     [rdi], rax
    mov     qword [rdi + 8], mta_i
    mov     qword [remote + 32], mta_end
    mov     rcx, [remote_n]
    mov     qword [remote + rcx*8 + 40], 0
    mov     rsi, letter
    xor     edx, edx
    call    run_argv
    test    eax, eax
    jz      .out
    mov     rsi, m_mta
    call    complain
    stc
.out:
    ret
