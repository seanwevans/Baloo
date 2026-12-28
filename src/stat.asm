; src/stat.asm -- stat(1): show what is known about files.
; Usage: stat [-L] [-c FORMAT] FILE...
;   -L  follow symbolic links
;   -c  print FORMAT for each file, in which these stand for:
;       %n name          %N name, and what a link points to
;       %s size          %b blocks          %B size of these   %o best I/O size
;       %f mode in hex   %a permissions     %A the same as text
;       %F type          %i inode           %h links
;       %u %U owner      %g %G group        as number and as name
;       %d %D device     as number and in hex, %Hd %Ld its major and minor
;       %r %R %t %T      for a device file: which, in hex, major, minor in hex
;       %w %x %y %z      times of creation, access, modification and change
;       %W %X %Y %Z      the same in seconds since 1970
;       %%               a percent sign
;   and between the % and the letter, like in printf: - 0 # and a width; and
;   .N for the digits of a fraction of the seconds
;
; Times are in UTC, whatever TZ says.

    %include "include/sysdefs.inc"

    %define PROG "stat"

    %include "include/util.inc"
    %include "include/permute.inc"
    %include "include/slurp.inc"
    %include "include/accounts.inc"

    %define SYS_READLINK_ID 89
    %define SYS_STATX 332
    %define AT_SYMLINK_NOFOLLOW 0x100
    %define STATX_ALL 0xFFF
    %define STATX_BTIME 0x800

; struct statx
    %define STX_MASK 0
    %define STX_BLKSIZE 4
    %define STX_NLINK 16
    %define STX_UID 20
    %define STX_GID 24
    %define STX_MODE 28
    %define STX_INO 32
    %define STX_SIZE 40
    %define STX_BLOCKS 48
    %define STX_ATIME 64
    %define STX_BTIME 80
    %define STX_CTIME 96
    %define STX_MTIME 112
    %define STX_RDEV 128
    %define STX_DEV 136

    %define TEXT_CAP 8192

section .bss
    info        resb 256
    format      resq 1
    name        resq 1
    width       resq 1
    precision   resq 1                  ;-1 when there is none
    text_len    resq 1
    nanos       resd 1
    text        resb TEXT_CAP
    f_left      resb 1
    f_zero      resb 1
    f_alt       resb 1
    f_part      resb 1                  ;'H' or 'L'
    follow      resb 1
    f_quote     resb 1
    status      resb 1

section .rodata
    optstring   db "Lc:", 0
; the default format, for device files with a line more
    full_format db "  File: ", 2, 10
    db "  Size: %-10s", 9, "Blocks: %-10b IO Block: %-6o %F", 10
    db "Device: %Hd,%Ld", 9, "Inode: %-11i Links: ", 1
    db "Access: (%04a/%A)  Uid: (%5u/%8U)   Gid: (%5g/%8G)", 10
    db "Access: %x", 10, "Modify: %y", 10, "Change: %z", 10, " Birth: %w", 0
    links       db "%h", 0
    dev_links   db "%-5h Device type: %Hr,%Lr", 0
    unknown     db "UNKNOWN", 0
    t_regular   db "regular file", 0
    t_empty     db "regular empty file", 0
    t_directory db "directory", 0
    t_link      db "symbolic link", 0
    t_char      db "character special file", 0
    t_block     db "block special file", 0
    t_fifo      db "fifo", 0
    t_socket    db "socket", 0
    t_weird     db "weird file", 0
    letters     db "rwxrwxrwx"

    align 8
types:                                  ;by the upper four bits of the mode
    dq t_weird, t_fifo, t_char, t_weird, t_directory, t_weird, t_block, t_weird
    dq t_regular, t_weird, t_link, t_weird, t_socket, t_weird, t_weird, t_weird
    type_chars  db "?pc?d?b?-?l?s???"

    %macro directive 2
    db %1
    dq %2
    %endmacro
directives:
    directive 'a', permissions
    directive 'A', mode_text
    directive 'b', blocks
    directive 'B', block_size
    directive 'd', device
    directive 'D', device_hex
    directive 'f', mode_hex
    directive 'F', type
    directive 'g', gid
    directive 'G', group
    directive 'h', nlink
    directive 'i', inode
    directive 'n', file_name
    directive 'N', quoted_name
    directive 'o', io_size
    directive 'r', rdevice
    directive 'R', rdevice_hex
    directive 's', size
    directive 't', rmajor
    directive 'T', rminor
    directive 'u', uid
    directive 'U', user
    directive 'w', birth
    directive 'W', birth_secs
    directive 'x', access
    directive 'X', access_secs
    directive 'y', modified
    directive 'Y', modified_secs
    directive 'z', changed
    directive 'Z', changed_secs
    db 0

section .text
global _start

_start:
    args_init
    mov     byte [f_quote], 1
.options:
    mov     rdi, optstring
    call    getopt_any
    test    al, al
    jz      .parsed
    cmp     al, 'L'
    je      .follow
    cmp     al, 'c'
    jne     .usage
    mov     rax, [opt_arg]
    mov     [format], rax
    jmp     .options
.follow:
    mov     byte [follow], 1
    jmp     .options
.parsed:
    call    next_arg
    test    rax, rax
    jz      .usage
.file:
    mov     [name], rax
    mov     eax, SYS_STATX
    mov     edi, AT_FDCWD
    mov     rsi, [name]
    mov     edx, AT_SYMLINK_NOFOLLOW
    cmp     byte [follow], 0
    je      .stat
    xor     edx, edx
.stat:
    mov     r10d, STATX_ALL
    mov     r8, info
    syscall
    test    rax, rax
    js      .failed
    mov     rbx, [format]
    test    rbx, rbx
    jnz     .print
    mov     rbx, full_format
.print:
    call    show
    mov     al, 10
    call    out_byte
    jmp     .next
.failed:
    mov     rdi, [name]
    call    warn_errno
    mov     byte [status], 1
.next:
    call    next_arg
    test    rax, rax
    jnz     .file
    movzx   edi, byte [status]
    jmp     finish_rdi
.usage:
    usage   1, "stat [-L] [-c FORMAT] FILE..."

; show: print the format rbx for the file in [info]
show:
    push    rbx
.char:
    mov     al, [rbx]
    inc     rbx
    test    al, al
    jz      .out
    cmp     al, 1
    je      .links
    cmp     al, 2
    je      .name
    cmp     al, '%'
    je      .directive
.plain:
    call    out_byte
    jmp     .char
.out:
    pop     rbx
    ret
.name:                                  ;in the default format
    mov     qword [width], 0
    mov     qword [text_len], 0
    mov     byte [f_quote], 0
    call    quoted_name
    mov     byte [f_quote], 1
    push    rbx
    call    print_text
    pop     rbx
    jmp     .char
.links:                                 ;the same
    push    rbx
    mov     rbx, links
    mov     eax, [info + STX_MODE]
    and     eax, 0xB000                 ;character or block device
    cmp     eax, 0x2000
    jne     .show
    mov     rbx, dev_links
.show:
    call    show
    pop     rbx
    mov     al, 10
    jmp     .plain

.directive:
    mov     dword [f_left], 0           ;and the other three
    mov     qword [width], 0
    or      qword [precision], -1
    mov     qword [text_len], 0
.flag:
    mov     al, [rbx]
    mov     rcx, f_left
    cmp     al, '-'
    je      .set
    mov     rcx, f_zero
    cmp     al, '0'
    je      .set
    mov     rcx, f_alt
    cmp     al, '#'
    jne     .width
.set:
    mov     byte [rcx], 1
    inc     rbx
    jmp     .flag
.width:
    call    .number
    mov     [width], rax
    cmp     byte [rbx], '.'
    jne     .part
    inc     rbx
    call    .number
    mov     [precision], rax
.part:
    mov     al, [rbx]
    test    al, al
    jz      .percent
    inc     rbx
    cmp     al, '%'
    je      .plain
    cmp     al, 'H'
    je      .half
    cmp     al, 'L'
    jne     .search
.half:
    mov     [f_part], al
    mov     al, [rbx]
    test    al, al
    jz      .percent
    inc     rbx
.search:
    mov     rcx, directives
.next:
    cmp     byte [rcx], 0
    je      .unknown
    cmp     al, [rcx]
    je      .found
    add     rcx, 9
    jmp     .next
.found:
    push    rbx
    call    [rcx + 1]
    call    print_text
    pop     rbx
    jmp     .char
.unknown:
    mov     al, '?'
    jmp     .plain
.percent:
    mov     al, '%'
    jmp     .plain
.number:
    xor     eax, eax
.digit:
    movzx   ecx, byte [rbx]
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .numbered
    inc     rbx
    lea     eax, [rax + rax*4]
    lea     eax, [rcx + rax*2]
    cmp     eax, 100000
    jbe     .digit
    mov     eax, 100000
    jmp     .digit
.numbered:
    ret

; print_text: print [text] with the width asked for
print_text:
    mov     rbx, [width]
    sub     rbx, [text_len]
    cmp     byte [f_left], 0
    jne     .text
    mov     al, ' '
    cmp     byte [f_zero], 0
    je      .before
    mov     al, '0'
.before:
    call    .pad
.text:
    mov     rsi, text
    mov     rdx, [text_len]
    call    out_buf
    mov     al, ' '
.pad:
    test    rbx, rbx
    jle     .out
    push    rax
    call    out_byte
    pop     rax
    dec     rbx
    jmp     .pad
.out:
    ret

; add_byte, add_text, add_string: append al, rdx bytes at rsi, or the string
; rsi to [text]
add_byte:
    mov     rcx, [text_len]
    cmp     rcx, TEXT_CAP
    jae     .out
    mov     [text + rcx], al
    inc     qword [text_len]
.out:
    ret
add_string:
    mov     al, [rsi]
    inc     rsi
    test    al, al
    jz      add_byte.out
    call    add_byte
    jmp     add_string
add_text:
    test    rdx, rdx
    jz      add_byte.out
    mov     al, [rsi]
    inc     rsi
    dec     rdx
    call    add_byte
    jmp     add_text

; add_hex, add_octal, add_number: append the number rax
add_hex:
    mov     ecx, 16
    jmp     add_base
add_octal:
    mov     ecx, 8
    jmp     add_base
add_number:
    mov     ecx, 10
add_base:
    xor     edx, edx
    div     rcx
    push    rdx
    test    rax, rax
    jz      .digit
    call    add_base
.digit:
    pop     rax
    add     al, '0'
    cmp     al, '9'
    jbe     .put
    add     al, 'a' - '9' - 1
.put:
    push    rcx
    call    add_byte
    pop     rcx
    ret

; add_two: append rax with two digits
add_two:
    cmp     eax, 10
    jae     add_number
    push    rax
    mov     al, '0'
    call    add_byte
    pop     rax
    jmp     add_number

permissions:
    movzx   eax, word [info + STX_MODE]
    and     eax, 0o7777
    cmp     byte [f_alt], 0
    je      add_octal
    push    rax
    mov     al, '0'
    call    add_byte
    pop     rax
    jmp     add_octal
mode_hex:
    movzx   eax, word [info + STX_MODE]
    jmp     add_hex
mode_text:
    push    r12
    movzx   ebx, word [info + STX_MODE]
    mov     eax, ebx
    shr     eax, 12
    mov     al, [type_chars + rax]
    call    add_byte
    xor     r12d, r12d
.bit:
    mov     ecx, 8
    sub     ecx, r12d
    mov     al, [letters + r12]
    bt      ebx, ecx
    jc      .set
    mov     al, '-'
.set:
    mov     dl, 's'
    mov     ecx, 11
    cmp     r12d, 2
    je      .special
    mov     ecx, 10
    cmp     r12d, 5
    je      .special
    cmp     r12d, 8
    jne     .put
    mov     dl, 't'
    mov     ecx, 9
.special:
    bt      ebx, ecx
    jnc     .put
    cmp     al, 'x'
    mov     al, dl
    je      .put
    sub     al, 32                      ;in upper case without the x
.put:
    call    add_byte
    inc     r12d
    cmp     r12d, 9
    jb      .bit
    pop     r12
    ret
type:
    movzx   eax, word [info + STX_MODE]
    shr     eax, 12
    mov     rsi, [types + rax*8]
    cmp     eax, 8
    jne     add_string
    cmp     qword [info + STX_SIZE], 0
    jne     add_string
    mov     rsi, t_empty
    jmp     add_string
blocks:
    mov     rax, [info + STX_BLOCKS]
    jmp     add_number
block_size:
    mov     eax, 512
    jmp     add_number
io_size:
    mov     eax, [info + STX_BLKSIZE]
    jmp     add_number
size:
    mov     rax, [info + STX_SIZE]
    jmp     add_number
inode:
    mov     rax, [info + STX_INO]
    jmp     add_number
nlink:
    mov     eax, [info + STX_NLINK]
    jmp     add_number
uid:
    mov     eax, [info + STX_UID]
    jmp     add_number
gid:
    mov     eax, [info + STX_GID]
    jmp     add_number
user:
    mov     edi, [info + STX_UID]
    call    uid_name
    jmp     account
group:
    mov     edi, [info + STX_GID]
    call    gid_name
account:
    jnc     add_text
    mov     rsi, unknown
    jmp     add_string
device:
    mov     rsi, info + STX_DEV
    jmp     whole_device
rdevice:
    mov     rsi, info + STX_RDEV
whole_device:
    mov     al, [f_part]
    cmp     al, 'H'
    je      .major
    cmp     al, 'L'
    je      .minor
    call    join
    jmp     add_number
.major:
    mov     eax, [rsi]
    jmp     add_number
.minor:
    mov     eax, [rsi + 4]
    jmp     add_number
device_hex:
    mov     rsi, info + STX_DEV
    call    join
    jmp     add_hex
rdevice_hex:
    mov     rsi, info + STX_RDEV
    call    join
    jmp     add_hex
rmajor:
    mov     eax, [info + STX_RDEV]
    jmp     add_hex
rminor:
    mov     eax, [info + STX_RDEV + 4]
    jmp     add_hex

; join: rsi = major and minor -> rax = the device number of both
join:
    mov     ecx, [rsi + 4]
    movzx   eax, cl
    xor     cl, cl
    shl     rcx, 12
    or      rax, rcx
    mov     ecx, [rsi]
    mov     edx, ecx
    and     edx, 0xFFF
    shl     edx, 8
    or      rax, rdx
    and     ecx, 0xFFFFF000
    shl     rcx, 32
    or      rax, rcx
    ret

file_name:
    mov     rsi, [name]
    jmp     add_string
quoted_name:
    mov     rsi, [name]
    call    quoted
    movzx   eax, word [info + STX_MODE]
    shr     eax, 12
    cmp     eax, 10
    jne     .out
    sub     rsp, 4104
    mov     eax, SYS_READLINK_ID
    mov     rdi, [name]
    mov     rsi, rsp
    mov     edx, 4096
    syscall
    test    rax, rax
    js      .freed
    mov     byte [rsp + rax], 0
    mov     rsi, .arrow
    call    add_string
    mov     rsi, rsp
    call    quoted
.freed:
    add     rsp, 4104
.out:
    ret
.arrow:
    db " -> ", 0

quoted:
    cmp     byte [f_quote], 0
    je      add_string
    mov     al, "'"
    call    add_byte
    call    add_string
    mov     al, "'"
    jmp     add_byte

birth:
    test    dword [info + STX_MASK], STATX_BTIME
    mov     rsi, info + STX_BTIME
    jnz     time_text
    mov     al, '-'
    jmp     add_byte
access:
    mov     rsi, info + STX_ATIME
    jmp     time_text
modified:
    mov     rsi, info + STX_MTIME
    jmp     time_text
changed:
    mov     rsi, info + STX_CTIME
; time_text: append the time at rsi like 2020-01-02 03:04:05.000000000 +0000
time_text:
    push    r12
    push    r13
    push    rsi
    mov     rax, [rsi]
    cqo
    mov     ecx, 86400
    idiv    rcx
    test    rdx, rdx
    jns     .floor
    dec     rax
    add     rdx, rcx
.floor:
    mov     r12, rdx                    ;second of the day
; the date, with years that start in March so that the leap day comes last
    add     rax, 719468
    cqo
    mov     ecx, 146097                 ;days in 400 years
    idiv    rcx
    test    rdx, rdx
    jns     .era
    dec     rax
    add     rdx, rcx
.era:
    imul    r13, rax, 400
    mov     r8, rdx                     ;day in them; the year is this, less
    mov     eax, edx                    ;the leap days so far, over 365
    xor     edx, edx
    mov     ecx, 1460
    div     ecx
    mov     r9d, r8d
    sub     r9d, eax
    mov     eax, r8d
    xor     edx, edx
    mov     ecx, 36524
    div     ecx
    add     r9d, eax
    mov     eax, r8d
    xor     edx, edx
    mov     ecx, 146096
    div     ecx
    sub     r9d, eax
    mov     eax, r9d
    xor     edx, edx
    mov     ecx, 365
    div     ecx
    add     r13, rax
    imul    ecx, eax, 365
    sub     r8d, ecx
    mov     ecx, eax
    shr     ecx, 2
    sub     r8d, ecx
    xor     edx, edx
    mov     ecx, 100
    div     ecx
    add     r8d, eax                    ;day of the year
    lea     eax, [r8 + r8*4 + 2]
    xor     edx, edx
    mov     ecx, 153
    div     ecx
    mov     r9d, eax                    ;month, 0 for March
    imul    eax, 153
    add     eax, 2
    xor     edx, edx
    mov     ecx, 5
    div     ecx
    sub     r8d, eax
    inc     r8d
    add     r9d, 3
    cmp     r9d, 12
    jbe     .year
    sub     r9d, 12
    inc     r13
.year:
    mov     rax, r13
    call    add_number
    mov     al, '-'
    call    add_byte
    mov     eax, r9d
    call    add_two
    mov     al, '-'
    call    add_byte
    mov     eax, r8d
    call    add_two
    mov     al, ' '
    call    add_byte
    mov     eax, r12d
    xor     edx, edx
    mov     ecx, 3600
    div     ecx
    mov     r12d, edx
    call    add_two
    mov     al, ':'
    call    add_byte
    mov     eax, r12d
    xor     edx, edx
    mov     ecx, 60
    div     ecx
    mov     r12d, edx
    call    add_two
    mov     al, ':'
    call    add_byte
    mov     eax, r12d
    call    add_two
    pop     rsi
    mov     ecx, [rsi + 8]
    mov     [nanos], ecx
    mov     ecx, 9
    call    add_fraction
    mov     rsi, .utc
    call    add_string
    pop     r13
    pop     r12
    ret
.utc:
    db " +0000", 0

birth_secs:
    mov     rsi, info + STX_BTIME
    jmp     time_secs
access_secs:
    mov     rsi, info + STX_ATIME
    jmp     time_secs
modified_secs:
    mov     rsi, info + STX_MTIME
    jmp     time_secs
changed_secs:
    mov     rsi, info + STX_CTIME
; time_secs: append the time at rsi in seconds, with a fraction if asked for
time_secs:
    mov     rax, [rsi]
    mov     ecx, [rsi + 8]
    mov     [nanos], ecx
    test    rax, rax                    ;-1.25 is kept as -2 and 0.75
    jns     .split
    test    ecx, ecx
    jz      .split
    cmp     qword [precision], 0
    jle     .split
    inc     rax
    neg     ecx
    add     ecx, 1000000000
    mov     [nanos], ecx
    test    rax, rax
    jnz     .split
    push    rsi
    mov     al, '-'
    call    add_byte
    xor     eax, eax
    pop     rsi
.split:
    test    rax, rax
    jns     .positive
    push    rax
    mov     al, '-'
    call    add_byte
    pop     rax
    neg     rax
.positive:
    call    add_number
    mov     rcx, [precision]
    test    rcx, rcx
    jle     add_byte.out
    cmp     ecx, 9
    jbe     add_fraction
    mov     ecx, 9
; add_fraction: append the first ecx digits of the nanoseconds in [nanos]
add_fraction:
    push    rbx
    push    rcx
    mov     al, '.'
    call    add_byte
    mov     ebx, [nanos]
.digit:
    mov     eax, ebx
    xor     edx, edx
    mov     ecx, 100000000
    div     ecx
    imul    ebx, edx, 10
    add     al, '0'
    call    add_byte
    dec     dword [rsp]
    jnz     .digit
    pop     rcx
    pop     rbx
    ret
