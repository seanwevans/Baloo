; src/stat.asm -- stat(1): show what is known about files or file systems.
; Usage: stat [-fLt] [-c FORMAT] [--printf=FORMAT] FILE...
;   -f  about the file system of FILE
;   -L  follow symbolic links
;   -t  everything on one line, for programs
;   -c  print FORMAT for each file, in which these stand for:
;       %n name          %N name, and what a link points to
;       %s size          %b blocks          %B size of these   %o best I/O size
;       %f mode in hex   %a permissions     %A the same as text
;       %F type          %i inode           %h links           %m mount point
;       %u %U owner      %g %G group        as number and as name
;       %d %D device     as number and in hex, %Hd %Ld its major and minor
;       %r %R %t %T      for a device file: which, in hex, major, minor in hex
;       %w %x %y %z      times of creation, access, modification and change
;       %W %X %Y %Z      the same in seconds since 1970
;       %C security context                 %% a percent sign
;       and with -f:
;       %n name          %i ID in hex       %l longest name
;       %b %f %a blocks: all, free, and free for all users
;       %c %d inodes: all and free          %s %S block size, best and real
;       %t %T type       in hex and as name
;   and between the % and the letter, like in printf: - 0 # and a width; and
;   .N for the digits of a fraction of the seconds
;   --printf  like -c, but without a newline after it, and with \n, \t, \", \\,
;       \a, \b, \e, \f, \r, \v, \OOO and \xHH as in C
;   --cached=MODE  "never" asks a file server anew, "always" avoids that
;
; FILE can be "-" for standard input, except with -f. Times are local.

    %include "include/sysdefs.inc"

    %define PROG "stat"

    %include "include/util.inc"
    %include "include/permute.inc"
    %include "include/slurp.inc"
    %include "include/accounts.inc"
    %include "include/timezone.inc"
    %include "include/longopts.inc"

    %define SYS_READLINK_ID 89
    %define SYS_STATX 332
    %define AT_SYMLINK_NOFOLLOW 0x100
    %define STATX_ALL 0xFFF
    %define STATX_BTIME 0x800
    %define AT_EMPTY_PATH 0x1000
    %define FORCE_SYNC 0x2000
    %define DONT_SYNC 0x4000
    %define SYS_FCHDIR 81
    %define SYS_GETXATTR 191
    %define SYS_LGETXATTR 192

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

; struct statfs, which replaces the other in [info]
    %define SFS_TYPE 0
    %define SFS_BSIZE 8
    %define SFS_BLOCKS 16
    %define SFS_BFREE 24
    %define SFS_BAVAIL 32
    %define SFS_FILES 40
    %define SFS_FFREE 48
    %define SFS_FSID 56
    %define SFS_NAMELEN 64
    %define SFS_FRSIZE 72

    %define TEXT_CAP 8192

section .bss
    info        resb 256
    format      resq 1
    table       resq 1                  ;what the letters stand for
    sync_flags  resd 1
    here        resd 1                  ;the working directory
    file_system resb 1
    terse       resb 1
    escapes     resb 1                  ;--printf
    link_info   resb 144
    parent_info resb 144
    link_target resb 4097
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
    optstring   db "Lc:ft", 1, ":", 2, ":", 0
    long_names  db "dereference", 0, "L", "format", 0, "c", "file-system", 0
    db "f", "terse", 0, "t", "printf", 0, 1, "cached", 0, 2, 0
    terse_format db "%n %s %b %f %u %g %D %i %h %t %T %X %Y %Z %W %o", 0
    fs_terse    db "%n %i %l %t %s %S %b %f %a %c %d", 0
    fs_format   db '  File: "%n"', 10
    db "    ID: %-8i Namelen: %-7l Type: %T", 10
    db "Block size: %-10s Fundamental block size: %S", 10
    db "Blocks: Total: %-10b Free: %-10f Available: %a", 10
    db "Inodes: Total: %-10c Free: %d", 0
    escape_chars db 'a', 7, 'b', 8, 'e', 27, 'f', 12, 'n', 10, 'r', 13, 't', 9
    db 'v', 11, '\', '\', '"', '"', 0
    m_escape    db "stat: warning: unknown escape in the format", 10, 0
    m_context   db "stat: no security context for '", 0
    selinux     db "security.selinux", 0
    parent      db "..", 0
    dot         db ".", 0
    empty       db 0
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
    directive 'C', context
    directive 'd', device
    directive 'D', device_hex
    directive 'f', mode_hex
    directive 'F', type
    directive 'g', gid
    directive 'G', group
    directive 'h', nlink
    directive 'i', inode
    directive 'm', mount_point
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
fs_directives:
    directive 'a', fs_available
    directive 'b', fs_blocks
    directive 'c', fs_inodes
    directive 'd', fs_free_inodes
    directive 'f', fs_free
    directive 'i', fs_id
    directive 'l', fs_name_length
    directive 'n', file_name
    directive 's', fs_best_size
    directive 'S', fs_size
    directive 't', fs_type_hex
    directive 'T', fs_type
    db 0

; numbers of file systems and the names that GNU stat has for them
fs_types:
    dd 0xEF53
    db "ext2/ext3", 0
    dd 0x58465342
    db "xfs", 0
    dd 0x9123683E
    db "btrfs", 0
    dd 0x1021994
    db "tmpfs", 0
    dd 0x858458F6
    db "ramfs", 0
    dd 0x794C7630
    db "overlayfs", 0
    dd 0x9FA0
    db "proc", 0
    dd 0x62656572
    db "sysfs", 0
    dd 0x1CD1
    db "devpts", 0
    dd 0x1373
    db "devfs", 0
    dd 0x27E0EB
    db "cgroupfs", 0
    dd 0x63677270
    db "cgroup2fs", 0
    dd 0x64626720
    db "debugfs", 0
    dd 0x74726163
    db "tracefs", 0
    dd 0x73636673
    db "securityfs", 0
    dd 0xF97CFF8C
    db "selinux", 0
    dd 0x62656570
    db "configfs", 0
    dd 0x6165676C
    db "pstorefs", 0
    dd 0xCAFE4A11
    db "bpf_fs", 0
    dd 0xDE5E81E4
    db "efivarfs", 0
    dd 0x50495045
    db "pipefs", 0
    dd 0x534F434B
    db "sockfs", 0
    dd 0x958458F6
    db "hugetlbfs", 0
    dd 0x19800202
    db "mqueue", 0
    dd 0x65735546
    db "fuseblk", 0
    dd 0x65735543
    db "fusectl", 0
    dd 0x6E736673
    db "nsfs", 0
    dd 0x9041934
    db "anon-inode_FS", 0
    dd 0x42494E4D
    db "binfmt_misc", 0
    dd 0x187
    db "autofs", 0
    dd 0x4D44
    db "msdos", 0
    dd 0x2011BAB0
    db "exfat", 0
    dd 0x5346544E
    db "ntfs", 0
    dd 0x9660
    db "isofs", 0
    dd 0x15013346
    db "udf", 0
    dd 0x73717368
    db "squashfs", 0
    dd 0x28CD3D45
    db "cramfs", 0
    dd 0xE0F5E1E2
    db "erofs", 0
    dd 0xF2F52010
    db "f2fs", 0
    dd 0x2FC12FC1
    db "zfs", 0
    dd 0x52654973
    db "reiserfs", 0
    dd 0x3153464A
    db "jfs", 0
    dd 0x3434
    db "nilfs", 0
    dd 0x72B6
    db "jffs2", 0
    dd 0x24051905
    db "ubifs", 0
    dd 0x6969
    db "nfs", 0
    dd 0xFF534D42
    db "cifs", 0
    dd 0xFE534D42
    db "smb2", 0
    dd 0x517B
    db "smb", 0
    dd 0x1021997
    db "v9fs", 0
    dd 0xC36400
    db "ceph", 0
    dd 0x47504653
    db "gpfs", 0
    dd 0xBD00BD0
    db "lustre", 0
    dd 0x1161970
    db "gfs/gfs2", 0
    dd 0x7461636F
    db "ocfs2", 0
    dd 0x4244
    db "hfs", 0
    dd 0x482B
    db "hfs+", 0
    dd 0x137F
    db "minix", 0
    dd 0x138F
    db "minix (30 char.)", 0
    dd 0x2468
    db "minix v2", 0
    dd 0x2478
    db "minix v2 (30 char.)", 0
    dd 0x4D5A
    db "minix3", 0
    dd 0x11954
    db "ufs", 0
    dd 0xF15F
    db "ecryptfs", 0
    dd 0x61756673
    db "aufs", 0
    dd 0x6B414653
    db "k-afs", 0
    dd 0x5346414F
    db "afs", 0
    dd 0x73757245
    db "coda", 0
    dd 0x786F4256
    db "vboxsf", 0
    dd 0x7C7C6673
    db "prl_fs", 0
    dd 0xBACBACBC
    db "vmhgfs", 0
    dd 0xA501FCF5
    db "vxfs", 0
    dd 0xCA451A4E
    db "bcachefs", 0
    dd 0x5A4F4653
    db "zonefs", 0
    dd 0x453DCD28
    db "cramfs-wend", 0
    dd 0xEF51
    db "ext2", 0
    dd 0x137D
    db "ext", 0
    dd 0x1BADFACE
    db "bfs", 0
    dd 0x7275
    db "romfs", 0
    dd 0x9FA1
    db "openprom", 0
    dd 0x9FA2
    db "usbdevfs", 0
    dd 0

section .text
global _start

_start:
    args_init
    mov     byte [f_quote], 1
    mov     rdi, optstring
    mov     rsi, long_names
    xor     edx, edx
    mov     ecx, 1
    call    long_args
.options:
    mov     rdi, optstring
    call    getopt_any
    test    al, al
    jz      .parsed
    mov     rcx, follow
    cmp     al, 'L'
    je      .flag
    mov     rcx, file_system
    cmp     al, 'f'
    je      .flag
    mov     rcx, terse
    cmp     al, 't'
    je      .flag
    cmp     al, 2
    je      .cached
    mov     cl, 0
    cmp     al, 'c'
    je      .format
    mov     cl, 1
    cmp     al, 1
    jne     .usage
.format:
    mov     [escapes], cl
    mov     rax, [opt_arg]
    mov     [format], rax
    jmp     .options
.flag:
    mov     byte [rcx], 1
    jmp     .options
.cached:
    mov     rdi, [opt_arg]
    xor     edx, edx
    mov     rsi, .default
    call    streq
    je      .sync
    mov     edx, DONT_SYNC
    mov     rsi, .always
    call    streq
    je      .sync
    mov     edx, FORCE_SYNC
    mov     rsi, .never
    call    streq
    jne     .usage
.sync:
    mov     [sync_flags], edx
    jmp     .options
.default:
    db "default", 0
.always:
    db "always", 0
.never:
    db "never", 0
.parsed:
    mov     rdi, [opt_envp]
    call    tz_init
    mov     qword [table], directives
    mov     rax, full_format
    mov     rcx, terse_format
    cmp     byte [file_system], 0
    je      .style
    mov     qword [table], fs_directives
    mov     rax, fs_format
    mov     rcx, fs_terse
.style:
    cmp     byte [terse], 0
    cmovne  rax, rcx
    cmp     qword [format], 0
    jne     .operands
    mov     [format], rax
.operands:
    call    next_arg
    test    rax, rax
    jz      .usage
.file:
    mov     [name], rax
    mov     rsi, rax
    mov     edi, AT_FDCWD
    mov     edx, AT_SYMLINK_NOFOLLOW
    cmp     byte [follow], 0
    je      .stat
    xor     edx, edx
.stat:
    cmp     byte [file_system], 0
    jne     .statfs
    cmp     word [rsi], '-'
    jne     .statx
    xor     edi, edi                    ;standard input
    mov     rsi, empty
    mov     edx, AT_EMPTY_PATH
.statx:
    mov     eax, SYS_STATX
    or      edx, [sync_flags]
    mov     r10d, STATX_ALL
    mov     r8, info
    syscall
    jmp     .known
.statfs:
    mov     eax, SYS_STATFS
    mov     rdi, rsi
    mov     rsi, info
    syscall
.known:
    test    rax, rax
    js      .failed
    mov     rbx, [format]
    call    show
    cmp     byte [escapes], 0
    jne     .next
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
    usage   1, "stat [-fLt] [-c FORMAT] [--printf=FORMAT] FILE..."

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
    cmp     al, '\'
    je      .escape
.plain:
    call    out_byte
    jmp     .char
.out:
    pop     rbx
    ret
.escape:
    cmp     byte [escapes], 0
    je      .plain
    mov     al, [rbx]
    test    al, al
    jz      .lone
    inc     rbx
    mov     rcx, escape_chars
.known:
    cmp     byte [rcx], 0
    je      .numeric
    add     rcx, 2
    cmp     al, [rcx - 2]
    jne     .known
    mov     al, [rcx - 1]
    jmp     .plain
.numeric:
    mov     r8d, 8
    mov     r9d, 3                      ;digits
    dec     rbx
    cmp     al, 'x'
    jne     .value
    mov     r8d, 16
    mov     r9d, 2
    inc     rbx
.value:
    xor     eax, eax
    mov     r10, rbx
.next_digit:
    movzx   ecx, byte [rbx]
    sub     ecx, '0'
    cmp     ecx, 9
    jbe     .in_base
    or      ecx, 0x20
    sub     ecx, 'a' - '0' - 10
    cmp     ecx, 10
    jb      .valued
.in_base:
    cmp     ecx, r8d
    jae     .valued
    imul    eax, r8d
    add     eax, ecx
    inc     rbx
    dec     r9d
    jnz     .next_digit
.valued:
    cmp     rbx, r10
    jne     .plain
    mov     rsi, m_escape
    call    err_str
    mov     al, 'x'
    cmp     r8d, 16
    je      .plain
    mov     al, [rbx]
    inc     rbx
    jmp     .plain
.lone:
    mov     al, '\'
    jmp     .plain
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
    je      .set
    cmp     al, "'"                     ;these change nothing here
    je      .ignored
    cmp     al, '+'
    je      .ignored
    cmp     al, ' '
    jne     .width
.ignored:
    inc     rbx
    jmp     .flag
.set:
    mov     byte [rcx], 1
    jmp     .ignored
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
    mov     rcx, [table]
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
    push    rsi
    mov     rdi, [rsi]
    call    local_time
    mov     rax, [cv_year]
    call    add_number
    mov     al, '-'
    call    add_byte
    mov     rax, [cv_mon]
    call    add_two
    mov     al, '-'
    call    add_byte
    mov     rax, [cv_day]
    call    add_two
    mov     al, ' '
    call    add_byte
    mov     rax, [cv_hour]
    call    add_two
    mov     al, ':'
    call    add_byte
    mov     rax, [cv_min]
    call    add_two
    mov     al, ':'
    call    add_byte
    mov     rax, [cv_sec]
    call    add_two
    pop     rsi
    mov     ecx, [rsi + 8]
    mov     [nanos], ecx
    mov     ecx, 9
    call    add_fraction
    mov     al, ' '
    call    add_byte
    mov     r12, [cur_off]
    mov     al, '+'
    test    r12, r12
    jns     .sign
    neg     r12
    mov     al, '-'
.sign:
    call    add_byte
    mov     eax, r12d
    xor     edx, edx
    mov     ecx, 3600
    div     ecx
    mov     r12d, edx
    call    add_two
    mov     eax, r12d
    xor     edx, edx
    mov     ecx, 60
    div     ecx
    call    add_two
    pop     r12
    ret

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

; ---------------------------------------------------------------------------
; The mount point is the last directory on the way up that is on the same
; device. That moves the working directory for a moment.
; ---------------------------------------------------------------------------
mount_point:
    push    r12
    mov     rax, [name]
    cmp     word [rax], '-'             ;standard input has no name
    je      .unknown
    mov     eax, SYS_OPEN
    mov     rdi, dot
    mov     esi, 0x210000               ;O_DIRECTORY | O_PATH
    xor     edx, edx
    syscall
    test    rax, rax
    js      .unknown
    mov     [here], eax
    movzx   eax, word [info + STX_MODE]
    and     eax, 0xF000
    mov     r12, [name]
    cmp     eax, 0x4000
    je      .enter
    mov     rsi, r12                    ;the directory of the file
    mov     rdi, link_target
    xor     edx, edx
.byte:
    lodsb
    stosb
    cmp     al, '/'
    cmove   rdx, rdi
    cmp     rdi, link_target + 4096
    jae     .failed
    test    al, al
    jnz     .byte
    mov     r12, dot
    test    rdx, rdx
    jz      .enter
    mov     byte [rdx], 0
    mov     r12, link_target
.enter:
    mov     eax, SYS_CHDIR
    mov     rdi, r12
    syscall
    test    rax, rax
    js      .failed
    mov     rdi, dot
    mov     rsi, link_info
    call    .look
    js      .failed
.up:
    mov     rdi, parent
    mov     rsi, parent_info
    call    .look
    js      .failed
    mov     rax, [link_info]
    cmp     rax, [parent_info]
    jne     .found
    mov     rax, [link_info + 8]        ;the root is its own parent
    cmp     rax, [parent_info + 8]
    je      .found
    mov     eax, SYS_CHDIR
    mov     rdi, parent
    syscall
    test    rax, rax
    js      .failed
    mov     rsi, parent_info
    mov     rdi, link_info
    mov     ecx, 144
    rep     movsb
    jmp     .up
.found:
    mov     eax, SYS_GETCWD
    mov     rdi, link_target
    mov     esi, 4096
    syscall
    test    rax, rax
    js      .failed
    call    .back
    pop     r12
    mov     rsi, link_target
    jmp     add_string
.failed:
    call    .back
.unknown:
    pop     r12
    mov     byte [status], 1
    mov     al, '?'
    jmp     add_byte
.look:
    mov     eax, SYS_STAT
    syscall
    test    rax, rax
    ret
.back:
    mov     eax, SYS_FCHDIR
    mov     edi, [here]
    syscall
    test    rax, rax
    js      .lost
    mov     eax, SYS_CLOSE
    mov     edi, [here]
    syscall
    ret
.lost:
    die     1, "cannot return to the working directory"

context:
    mov     eax, SYS_LGETXATTR
    mov     ecx, SYS_GETXATTR
    cmp     byte [follow], 0
    cmovne  eax, ecx
    mov     rdi, [name]
    mov     rsi, selinux
    mov     rdx, link_target
    mov     r10d, 4096
    syscall
    test    rax, rax
    js      .none
    mov     rdx, rax
    mov     rsi, link_target
    mov     byte [rsi + rdx], 0
    jmp     add_string
.none:
    mov     rsi, m_context
    call    err_str
    mov     rsi, [name]
    call    err_str
    mov     rsi, util_quote_nl
    call    err_str
    mov     byte [status], 1
    mov     al, '?'
    jmp     add_byte

; ---------------------------------------------------------------------------
; File systems
; ---------------------------------------------------------------------------
fs_available:
    mov     rax, [info + SFS_BAVAIL]
    jmp     add_number
fs_blocks:
    mov     rax, [info + SFS_BLOCKS]
    jmp     add_number
fs_inodes:
    mov     rax, [info + SFS_FILES]
    jmp     add_number
fs_free_inodes:
    mov     rax, [info + SFS_FFREE]
    jmp     add_number
fs_free:
    mov     rax, [info + SFS_BFREE]
    jmp     add_number
fs_id:
    mov     rax, [info + SFS_FSID]
    rol     rax, 32                     ;the first word is the high half
    jmp     add_hex
fs_name_length:
    mov     rax, [info + SFS_NAMELEN]
    jmp     add_number
fs_best_size:
    mov     rax, [info + SFS_BSIZE]
    jmp     add_number
fs_size:
    mov     rax, [info + SFS_FRSIZE]
    test    rax, rax                    ;old file systems do not say
    jz      fs_best_size
    jmp     add_number
fs_type_hex:
    mov     eax, [info + SFS_TYPE]
    jmp     add_hex
fs_type:
    mov     eax, [info + SFS_TYPE]
    mov     rsi, fs_types
.next:
    mov     ecx, [rsi]
    add     rsi, 4
    test    ecx, ecx
    jz      .unknown
    cmp     ecx, eax
    je      add_string
.skip:
    cmp     byte [rsi], 0
    lea     rsi, [rsi + 1]
    jne     .skip
    jmp     .next
.unknown:
    mov     rsi, .prefix
    call    add_string
    mov     eax, [info + SFS_TYPE]
    call    add_hex
    mov     al, ')'
    jmp     add_byte
.prefix:
    db "UNKNOWN (0x", 0
