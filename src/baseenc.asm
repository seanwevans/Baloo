; src/baseenc.asm -- baseenc(1): encode or decode data in a choice of encodings.
; Usage: baseenc ENCODING [-di] [-w COLS] [FILE]
; ENCODING is one of --base64, --base64url, --base32, --base32hex, --base16 and
; --base2msbf. The other options and the code are in include/baseenc.inc.

    %include "include/sysdefs.inc"

    %define PROG "baseenc"
    %define BE_CHOOSE

    %include "include/baseenc.inc"
