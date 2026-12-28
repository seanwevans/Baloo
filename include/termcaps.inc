; include/termcaps.inc -- the names of the standard terminal capabilities, in the
; order in which a compiled terminfo entry has them. An empty name ends each list.

section .rodata
cap_bools:                              ;the flags
    db "bw", 0, "am", 0, "xsb", 0, "xhp", 0, "xenl", 0, "eo", 0, "gn", 0
    db "hc", 0, "km", 0, "hs", 0, "in", 0, "da", 0, "db", 0, "mir", 0
    db "msgr", 0, "os", 0, "eslok", 0, "xt", 0, "hz", 0, "ul", 0, "xon", 0
    db "nxon", 0, "mc5i", 0, "chts", 0, "nrrmc", 0, "npc", 0, "ndscr", 0
    db "ccc", 0, "bce", 0, "hls", 0, "xhpa", 0, "crxm", 0, "daisy", 0
    db "xvpa", 0, "sam", 0, "cpix", 0, "lpix", 0, "OTbs", 0, "OTns", 0
    db "OTnc", 0, "OTMT", 0, "OTNL", 0, "OTpt", 0, "OTxr", 0, 0
cap_numbers:                            ;the numbers
    db "cols", 0, "it", 0, "lines", 0, "lm", 0, "xmc", 0, "pb", 0, "vt", 0
    db "wsl", 0, "nlab", 0, "lh", 0, "lw", 0, "ma", 0, "wnum", 0
    db "colors", 0, "pairs", 0, "ncv", 0, "bufsz", 0, "spinv", 0
    db "spinh", 0, "maddr", 0, "mjump", 0, "mcs", 0, "mls", 0, "npins", 0
    db "orc", 0, "orl", 0, "orhi", 0, "orvi", 0, "cps", 0, "widcs", 0
    db "btns", 0, "bitwin", 0, "bitype", 0, "OTug", 0, "OTdC", 0, "OTdN", 0
    db "OTdB", 0, "OTdT", 0, "OTkn", 0, 0
cap_strings:                            ;the strings
    db "cbt", 0, "bel", 0, "cr", 0, "csr", 0, "tbc", 0, "clear", 0, "el", 0
    db "ed", 0, "hpa", 0, "cmdch", 0, "cup", 0, "cud1", 0, "home", 0
    db "civis", 0, "cub1", 0, "mrcup", 0, "cnorm", 0, "cuf1", 0, "ll", 0
    db "cuu1", 0, "cvvis", 0, "dch1", 0, "dl1", 0, "dsl", 0, "hd", 0
    db "smacs", 0, "blink", 0, "bold", 0, "smcup", 0, "smdc", 0, "dim", 0
    db "smir", 0, "invis", 0, "prot", 0, "rev", 0, "smso", 0, "smul", 0
    db "ech", 0, "rmacs", 0, "sgr0", 0, "rmcup", 0, "rmdc", 0, "rmir", 0
    db "rmso", 0, "rmul", 0, "flash", 0, "ff", 0, "fsl", 0, "is1", 0
    db "is2", 0, "is3", 0, "if", 0, "ich1", 0, "il1", 0, "ip", 0, "kbs", 0
    db "ktbc", 0, "kclr", 0, "kctab", 0, "kdch1", 0, "kdl1", 0, "kcud1", 0
    db "krmir", 0, "kel", 0, "ked", 0, "kf0", 0, "kf1", 0, "kf10", 0
    db "kf2", 0, "kf3", 0, "kf4", 0, "kf5", 0, "kf6", 0, "kf7", 0, "kf8", 0
    db "kf9", 0, "khome", 0, "kich1", 0, "kil1", 0, "kcub1", 0, "kll", 0
    db "knp", 0, "kpp", 0, "kcuf1", 0, "kind", 0, "kri", 0, "khts", 0
    db "kcuu1", 0, "rmkx", 0, "smkx", 0, "lf0", 0, "lf1", 0, "lf10", 0
    db "lf2", 0, "lf3", 0, "lf4", 0, "lf5", 0, "lf6", 0, "lf7", 0, "lf8", 0
    db "lf9", 0, "rmm", 0, "smm", 0, "nel", 0, "pad", 0, "dch", 0, "dl", 0
    db "cud", 0, "ich", 0, "indn", 0, "il", 0, "cub", 0, "cuf", 0, "rin", 0
    db "cuu", 0, "pfkey", 0, "pfloc", 0, "pfx", 0, "mc0", 0, "mc4", 0
    db "mc5", 0, "rep", 0, "rs1", 0, "rs2", 0, "rs3", 0, "rf", 0, "rc", 0
    db "vpa", 0, "sc", 0, "ind", 0, "ri", 0, "sgr", 0, "hts", 0, "wind", 0
    db "ht", 0, "tsl", 0, "uc", 0, "hu", 0, "iprog", 0, "ka1", 0, "ka3", 0
    db "kb2", 0, "kc1", 0, "kc3", 0, "mc5p", 0, "rmp", 0, "acsc", 0
    db "pln", 0, "kcbt", 0, "smxon", 0, "rmxon", 0, "smam", 0, "rmam", 0
    db "xonc", 0, "xoffc", 0, "enacs", 0, "smln", 0, "rmln", 0, "kbeg", 0
    db "kcan", 0, "kclo", 0, "kcmd", 0, "kcpy", 0, "kcrt", 0, "kend", 0
    db "kent", 0, "kext", 0, "kfnd", 0, "khlp", 0, "kmrk", 0, "kmsg", 0
    db "kmov", 0, "knxt", 0, "kopn", 0, "kopt", 0, "kprv", 0, "kprt", 0
    db "krdo", 0, "kref", 0, "krfr", 0, "krpl", 0, "krst", 0, "kres", 0
    db "ksav", 0, "kspd", 0, "kund", 0, "kBEG", 0, "kCAN", 0, "kCMD", 0
    db "kCPY", 0, "kCRT", 0, "kDC", 0, "kDL", 0, "kslt", 0, "kEND", 0
    db "kEOL", 0, "kEXT", 0, "kFND", 0, "kHLP", 0, "kHOM", 0, "kIC", 0
    db "kLFT", 0, "kMSG", 0, "kMOV", 0, "kNXT", 0, "kOPT", 0, "kPRV", 0
    db "kPRT", 0, "kRDO", 0, "kRPL", 0, "kRIT", 0, "kRES", 0, "kSAV", 0
    db "kSPD", 0, "kUND", 0, "rfi", 0, "kf11", 0, "kf12", 0, "kf13", 0
    db "kf14", 0, "kf15", 0, "kf16", 0, "kf17", 0, "kf18", 0, "kf19", 0
    db "kf20", 0, "kf21", 0, "kf22", 0, "kf23", 0, "kf24", 0, "kf25", 0
    db "kf26", 0, "kf27", 0, "kf28", 0, "kf29", 0, "kf30", 0, "kf31", 0
    db "kf32", 0, "kf33", 0, "kf34", 0, "kf35", 0, "kf36", 0, "kf37", 0
    db "kf38", 0, "kf39", 0, "kf40", 0, "kf41", 0, "kf42", 0, "kf43", 0
    db "kf44", 0, "kf45", 0, "kf46", 0, "kf47", 0, "kf48", 0, "kf49", 0
    db "kf50", 0, "kf51", 0, "kf52", 0, "kf53", 0, "kf54", 0, "kf55", 0
    db "kf56", 0, "kf57", 0, "kf58", 0, "kf59", 0, "kf60", 0, "kf61", 0
    db "kf62", 0, "kf63", 0, "el1", 0, "mgc", 0, "smgl", 0, "smgr", 0
    db "fln", 0, "sclk", 0, "dclk", 0, "rmclk", 0, "cwin", 0, "wingo", 0
    db "hup", 0, "dial", 0, "qdial", 0, "tone", 0, "pulse", 0, "hook", 0
    db "pause", 0, "wait", 0, "u0", 0, "u1", 0, "u2", 0, "u3", 0, "u4", 0
    db "u5", 0, "u6", 0, "u7", 0, "u8", 0, "u9", 0, "op", 0, "oc", 0
    db "initc", 0, "initp", 0, "scp", 0, "setf", 0, "setb", 0, "cpi", 0
    db "lpi", 0, "chr", 0, "cvr", 0, "defc", 0, "swidm", 0, "sdrfq", 0
    db "sitm", 0, "slm", 0, "smicm", 0, "snlq", 0, "snrmq", 0, "sshm", 0
    db "ssubm", 0, "ssupm", 0, "sum", 0, "rwidm", 0, "ritm", 0, "rlm", 0
    db "rmicm", 0, "rshm", 0, "rsubm", 0, "rsupm", 0, "rum", 0, "mhpa", 0
    db "mcud1", 0, "mcub1", 0, "mcuf1", 0, "mvpa", 0, "mcuu1", 0
    db "porder", 0, "mcud", 0, "mcub", 0, "mcuf", 0, "mcuu", 0, "scs", 0
    db "smgb", 0, "smgbp", 0, "smglp", 0, "smgrp", 0, "smgt", 0, "smgtp", 0
    db "sbim", 0, "scsd", 0, "rbim", 0, "rcsd", 0, "subcs", 0, "supcs", 0
    db "docr", 0, "zerom", 0, "csnm", 0, "kmous", 0, "minfo", 0, "reqmp", 0
    db "getm", 0, "setaf", 0, "setab", 0, "pfxl", 0, "devt", 0, "csin", 0
    db "s0ds", 0, "s1ds", 0, "s2ds", 0, "s3ds", 0, "smglr", 0, "smgtb", 0
    db "birep", 0, "binel", 0, "bicr", 0, "colornm", 0, "defbi", 0
    db "endbi", 0, "setcolor", 0, "slines", 0, "dispc", 0, "smpch", 0
    db "rmpch", 0, "smsc", 0, "rmsc", 0, "pctrm", 0, "scesc", 0, "scesa", 0
    db "ehhlm", 0, "elhlm", 0, "elohlm", 0, "erhlm", 0, "ethlm", 0
    db "evhlm", 0, "sgr1", 0, "slength", 0, "OTi2", 0, "OTrs", 0, "OTnl", 0
    db "OTbc", 0, "OTko", 0, "OTma", 0, "OTG2", 0, "OTG3", 0, "OTG1", 0
    db "OTG4", 0, "OTGR", 0, "OTGL", 0, "OTGU", 0, "OTGD", 0, "OTGH", 0
    db "OTGV", 0, "OTGC", 0, "meml", 0, "memu", 0, "box1", 0, 0

section .text
