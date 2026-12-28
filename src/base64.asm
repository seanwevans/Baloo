; src/base64.asm -- base64(1): encode data as base64, or decode it.
; Usage: base64 [-di] [-w COLS] [FILE]
; The options and the code are in include/baseenc.inc.

    %include "include/sysdefs.inc"

    %define PROG "base64"
    %define BE_DEFAULT BE_BASE64

    %include "include/baseenc.inc"
