; src/base32.asm -- base32(1): encode data as base32, or decode it.
; Usage: base32 [-di] [-w COLS] [FILE]
; The options and the code are in include/baseenc.inc.

    %include "include/sysdefs.inc"

    %define PROG "base32"
    %define BE_DEFAULT BE_BASE32

    %include "include/baseenc.inc"
