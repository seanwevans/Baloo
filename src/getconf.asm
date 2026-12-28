; src/getconf.asm -- getconf(1): print system limits and options.
; Usage: getconf NAME           for example ARG_MAX
;        getconf NAME PATH      for NAME_MAX, PATH_MAX and others that depend on
;                               the file system
;        getconf -a             print all the names this knows
;
; Values that do not change on Linux/x86_64 are in the table below, with the
; ones the kernel does not set as in glibc. LINK_MAX is left out: there is no
; system call that tells it.

    %include "include/sysdefs.inc"

    %define PROG "getconf"

    %include "include/util.inc"

    %define SYS_GETRLIMIT 97
    %define SYS_SYSINFO 99
    %define SYS_STATFS 137
    %define SYS_SCHED_GETAFFINITY 204
    %define RLIMIT_STACK 3
    %define PAGE 4096
    %define F_NAMELEN 64

; what to do with the value that follows a name
    %define K_VALUE 1                   ;print it
    %define K_UNSIGNED 2
    %define K_RLIMIT 3                  ;the resource limit of that number
    %define K_ARG_MAX 4                 ;a quarter of the stack limit
    %define K_MEMORY 5                  ;pages, field of struct sysinfo
    %define K_CPUS 6
    %define K_PATH 7                    ;the standard value of PATH
    %define K_FILE 8                    ;like K_VALUE, but needs a path
    %define K_NAME_MAX 9                ;ask the file system

section .bss
    result      resb 1024

section .rodata
    optstring   db "a", 0
    root        db "/", 0
    undefined   db "undefined", 0
    std_path    db "/bin:/usr/bin", 0
names:                                  ;kind, name, value
    db K_VALUE,    "AIO_PRIO_DELTA_MAX",           0
    dq 20
    db K_ARG_MAX,  "ARG_MAX",                      0
    dq 0
    db K_VALUE,    "ATEXIT_MAX",                   0
    dq 2147483647
    db K_MEMORY,   "_AVPHYS_PAGES",                0
    dq 40
    db K_VALUE,    "BC_BASE_MAX",                  0
    dq 99
    db K_VALUE,    "BC_DIM_MAX",                   0
    dq 2048
    db K_VALUE,    "BC_SCALE_MAX",                 0
    dq 99
    db K_VALUE,    "BC_STRING_MAX",                0
    dq 1000
    db K_VALUE,    "CHARCLASS_NAME_MAX",           0
    dq 2048
    db K_VALUE,    "CHAR_BIT",                     0
    dq 8
    db K_VALUE,    "CHAR_MAX",                     0
    dq 127
    db K_VALUE,    "CHAR_MIN",                     0
    dq -128
    db K_RLIMIT,   "CHILD_MAX",                    0
    dq 6
    db K_VALUE,    "CLK_TCK",                      0
    dq 100
    db K_VALUE,    "COLL_WEIGHTS_MAX",             0
    dq 255
    db K_PATH,     "CS_PATH",                      0
    dq 0
    db K_VALUE,    "DELAYTIMER_MAX",               0
    dq 2147483647
    db K_VALUE,    "EXPR_NEST_MAX",                0
    dq 32
    db K_FILE,     "FILESIZEBITS",                 0
    dq 64
    db K_VALUE,    "HOST_NAME_MAX",                0
    dq 64
    db K_VALUE,    "INT_MAX",                      0
    dq 2147483647
    db K_VALUE,    "INT_MIN",                      0
    dq -2147483648
    db K_VALUE,    "IOV_MAX",                      0
    dq 1024
    db K_VALUE,    "LINE_MAX",                     0
    dq 2048
    db K_VALUE,    "LOGIN_NAME_MAX",               0
    dq 256
    db K_VALUE,    "LOGNAME_MAX",                  0
    dq 256
    db K_VALUE,    "LONG_BIT",                     0
    dq 64
    db K_FILE,     "MAX_CANON",                    0
    dq 255
    db K_FILE,     "MAX_INPUT",                    0
    dq 255
    db K_VALUE,    "MB_LEN_MAX",                   0
    dq 16
    db K_VALUE,    "MQ_PRIO_MAX",                  0
    dq 32768
    db K_NAME_MAX, "NAME_MAX",                     0
    dq 0
    db K_VALUE,    "NGROUPS_MAX",                  0
    dq 65536
    db K_CPUS,     "_NPROCESSORS_CONF",            0
    dq 0
    db K_CPUS,     "NPROCESSORS_ONLN",             0
    dq 0
    db K_CPUS,     "_NPROCESSORS_ONLN",            0
    dq 0
    db K_VALUE,    "NZERO",                        0
    dq 20
    db K_RLIMIT,   "OPEN_MAX",                     0
    dq 7
    db K_VALUE,    "PAGESIZE",                     0
    dq 4096
    db K_VALUE,    "PAGE_SIZE",                    0
    dq 4096
    db K_PATH,     "PATH",                         0
    dq 0
    db K_FILE,     "PATH_MAX",                     0
    dq 4096
    db K_MEMORY,   "_PHYS_PAGES",                  0
    dq 32
    db K_FILE,     "PIPE_BUF",                     0
    dq 4096
    db K_VALUE,    "POSIX2_VERSION",               0
    dq 200809
    db K_VALUE,    "_POSIX_ASYNCHRONOUS_IO",       0
    dq 200809
    db K_VALUE,    "_POSIX_BARRIERS",              0
    dq 200809
    db K_FILE,     "_POSIX_CHOWN_RESTRICTED",      0
    dq 1
    db K_VALUE,    "_POSIX_CLOCK_SELECTION",       0
    dq 200809
    db K_VALUE,    "_POSIX_CPUTIME",               0
    dq 200809
    db K_VALUE,    "_POSIX_FSYNC",                 0
    dq 200809
    db K_VALUE,    "_POSIX_JOB_CONTROL",           0
    dq 1
    db K_VALUE,    "_POSIX_MAPPED_FILES",          0
    dq 200809
    db K_VALUE,    "_POSIX_MEMLOCK",               0
    dq 200809
    db K_VALUE,    "_POSIX_MEMLOCK_RANGE",         0
    dq 200809
    db K_VALUE,    "_POSIX_MEMORY_PROTECTION",     0
    dq 200809
    db K_VALUE,    "_POSIX_MESSAGE_PASSING",       0
    dq 200809
    db K_VALUE,    "_POSIX_MONOTONIC_CLOCK",       0
    dq 200809
    db K_FILE,     "_POSIX_NO_TRUNC",              0
    dq 1
    db K_VALUE,    "_POSIX_PRIORITY_SCHEDULING",   0
    dq 200809
    db K_VALUE,    "_POSIX_READER_WRITER_LOCKS",   0
    dq 200809
    db K_VALUE,    "_POSIX_REALTIME_SIGNALS",      0
    dq 200809
    db K_VALUE,    "_POSIX_REGEXP",                0
    dq 1
    db K_VALUE,    "_POSIX_SAVED_IDS",             0
    dq 1
    db K_VALUE,    "_POSIX_SEMAPHORES",            0
    dq 200809
    db K_VALUE,    "_POSIX_SHARED_MEMORY_OBJECTS", 0
    dq 200809
    db K_VALUE,    "_POSIX_SHELL",                 0
    dq 1
    db K_VALUE,    "_POSIX_SPAWN",                 0
    dq 200809
    db K_VALUE,    "_POSIX_THREADS",               0
    dq 200809
    db K_VALUE,    "_POSIX_THREAD_SAFE_FUNCTIONS", 0
    dq 200809
    db K_VALUE,    "_POSIX_TIMEOUTS",              0
    dq 200809
    db K_VALUE,    "_POSIX_TIMERS",                0
    dq 200809
    db K_FILE,     "_POSIX_VDISABLE",              0
    dq 0
    db K_VALUE,    "_POSIX_VERSION",               0
    dq 200809
    db K_VALUE,    "PTHREAD_DESTRUCTOR_ITERATIONS", 0
    dq 4
    db K_VALUE,    "PTHREAD_KEYS_MAX",             0
    dq 1024
    db K_VALUE,    "PTHREAD_STACK_MIN",            0
    dq 16384
    db K_VALUE,    "RE_DUP_MAX",                   0
    dq 32767
    db K_VALUE,    "RTSIG_MAX",                    0
    dq 32
    db K_VALUE,    "SCHAR_MAX",                    0
    dq 127
    db K_VALUE,    "SCHAR_MIN",                    0
    dq -128
    db K_VALUE,    "SEM_VALUE_MAX",                0
    dq 2147483647
    db K_VALUE,    "SHRT_MAX",                     0
    dq 32767
    db K_VALUE,    "SHRT_MIN",                     0
    dq -32768
    db K_RLIMIT,   "SIGQUEUE_MAX",                 0
    dq 11
    db K_VALUE,    "SSIZE_MAX",                    0
    dq 32767
    db K_VALUE,    "STREAM_MAX",                   0
    dq 16
    db K_FILE,     "SYMLINK_MAX",                  0
    dq -1
    db K_VALUE,    "TTY_NAME_MAX",                 0
    dq 32
    db K_VALUE,    "UCHAR_MAX",                    0
    dq 255
    db K_VALUE,    "UINT_MAX",                     0
    dq 4294967295
    db K_VALUE,    "UIO_MAXIOV",                   0
    dq 1024
    db K_UNSIGNED, "ULONG_MAX",                    0
    dq -1
    db K_VALUE,    "USHRT_MAX",                    0
    dq 65535
    db K_VALUE,    "WORD_BIT",                     0
    dq 32
    db K_VALUE,    "_XOPEN_VERSION",               0
    dq 700
    db 0

section .text
global _start

_start:
    args_init
    xor     r14d, r14d                  ;print all
.options:
    mov     rdi, optstring
    call    getopt
    test    al, al
    jz      .parsed
    cmp     al, 'a'
    jne     .usage
    inc     r14d
    jmp     .options
.parsed:
    call    next_arg
    mov     r12, rax                    ;name
    test    r14d, r14d
    jnz     .all
    test    r12, r12
    jz      .usage
    call    next_arg
    mov     r13, rax                    ;path
    call    next_arg
    test    rax, rax
    jnz     .usage
    mov     rbx, names
.entry:
    cmp     byte [rbx], 0
    je      .unknown
    lea     rdi, [rbx + 1]
    mov     rsi, r12
    call    streq
    je      .found
    lea     rdi, [rbx + 1]
    call    .skip_name
    lea     rbx, [rdi + 8]
    jmp     .entry
.found:
    cmp     byte [rbx], K_FILE
    setae   al
    test    r13, r13
    setnz   cl
    cmp     al, cl                      ;a path just for those that need one
    jne     .usage
    call    print_value
    finish  0
.all:
    test    r12, r12
    jz      .default
    mov     r13, r12
    call    next_arg
    test    rax, rax
    jz      .list
    jmp     .usage
.default:
    mov     r13, root
.list:
    mov     rbx, names
.each:
    cmp     byte [rbx], 0
    je      .done
    lea     rsi, [rbx + 1]
    call    out_str
    mov     al, ' '
    call    out_byte
    call    print_value
    lea     rdi, [rbx + 1]
    call    .skip_name
    lea     rbx, [rdi + 8]
    jmp     .each
.done:
    finish  0
.unknown:
    die     2, "unknown variable"
.usage:
    usage   2, "getconf NAME [PATH] | -a [PATH]"
.skip_name:                             ;rdi -> past the NUL
    inc     rdi
    cmp     byte [rdi - 1], 0
    jne     .skip_name
    ret

; print_value: print the value of the table entry rbx, for path r13
print_value:
    lea     rdi, [rbx + 1]
.name:
    inc     rdi
    cmp     byte [rdi - 1], 0
    jne     .name
    mov     r12, [rdi]
    movzx   eax, byte [rbx]
    cmp     al, K_UNSIGNED
    je      .unsigned
    cmp     al, K_RLIMIT
    je      .rlimit
    cmp     al, K_ARG_MAX
    je      .arg_max
    cmp     al, K_MEMORY
    je      .memory
    cmp     al, K_CPUS
    je      .cpus
    cmp     al, K_PATH
    je      .path
    cmp     al, K_FILE
    jb      .signed
    mov     eax, SYS_STATFS
    mov     rdi, r13
    mov     rsi, result
    syscall
    test    rax, rax
    js      .no_file
    cmp     byte [rbx], K_FILE
    je      .limit
    mov     r12, [result + F_NAMELEN]
    jmp     .unsigned
.no_file:
    mov     rdi, r13
    call    warn_errno
    finish  1
.signed:
    test    r12, r12
    jns     .unsigned
    mov     al, '-'
    call    out_byte
    neg     r12
.unsigned:
    mov     rax, r12
    call    out_uint
.newline:
    mov     al, 10
    jmp     out_byte
.path:
    mov     rsi, std_path
    call    out_str
    jmp     .newline
.arg_max:
    mov     edi, RLIMIT_STACK
    call    get_limit
    test    rax, rax
    js      .undefined
    shr     rax, 2
    mov     ecx, 32 * PAGE              ;the kernel always allows this much...
    cmp     rax, rcx
    cmovb   rax, rcx
    mov     ecx, 6 << 20                ;...and never more than this
    cmp     rax, rcx
    cmova   rax, rcx
    mov     r12, rax
    jmp     .unsigned
.rlimit:
    mov     edi, r12d
    call    get_limit
    mov     r12, rax
.limit:
    test    r12, r12                    ;-1 for no limit
    jns     .unsigned
.undefined:
    mov     rsi, undefined
    call    out_str
    jmp     .newline
.memory:
    mov     eax, SYS_SYSINFO
    mov     rdi, result
    syscall
    mov     rax, [result + r12]
    mov     ecx, [result + 104]         ;mem_unit
    mul     rcx
    mov     ecx, PAGE
    div     rcx
    mov     r12, rax
    jmp     .unsigned
.cpus:
    mov     eax, SYS_SCHED_GETAFFINITY
    xor     edi, edi
    mov     esi, 1024
    mov     rdx, result
    syscall
    test    rax, rax
    jle     .undefined
    xor     r12d, r12d
.word:
    popcnt  rcx, [result + rax - 8]
    add     r12, rcx
    sub     rax, 8
    jnz     .word
    jmp     .unsigned

; get_limit: rax = the soft limit on resource edi
get_limit:
    mov     eax, SYS_GETRLIMIT
    mov     rsi, result
    syscall
    mov     rax, [result]
    ret
