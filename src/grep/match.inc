; ---------------------------------------------------------------------------
; Matching a compiled pattern: the longest of the leftmost matches, as POSIX
; asks for.
;
; The nodes are turned into the states of a machine, and all the states it can
; be in are followed at the same time, so the work is at most the length of
; the line times the size of the pattern. That cannot be done with back
; references; for them, every way the pattern could fit is tried.
; ---------------------------------------------------------------------------

; states_build: make the states for the chain of nodes rdi, regex [regexcount]
states_build:
    push    rbx
    mov     rbx, rdi
    cmp     qword [statecount], 0
    jne     .ready
    mov     qword [statecount], 1       ;0 means none
    xor     ecx, ecx
.fold:
    mov     eax, ecx
    cmp     byte [opt_i], 0
    je      .folded
    call    upper_al
.folded:
    mov     [fold + rcx], al
    inc     ecx
    cmp     ecx, 256
    jb      .fold
.ready:
    mov     byte [states_full], 0
    mov     edi, N_MATCH
    xor     esi, esi
    xor     edx, edx
    xor     ecx, ecx
    call    state_new
    mov     rdi, rbx
    mov     rsi, rax
    call    build
    mov     rbx, rax
    cmp     byte [states_full], 0
    jne     .out
    mov     rcx, [regexcount]
    mov     [rx_entry + rcx * 4], ebx
    mov     edi, 256
    call    small_alloc
    mov     rcx, [regexcount]
    mov     [rx_first + rcx * 8], rax
    inc     qword [step]
    mov     rdi, rbx
    mov     rsi, rax
    call    mark_first
.out:
    pop     rbx
    ret

; small_alloc: rax = rdi bytes, without a mapping for each
small_alloc:
    push    rbx
    mov     rbx, rdi
    cmp     [small_left], rdi
    jae     .take
    mov     edi, 1 << 20
    call    xalloc
    mov     [small_ptr], rax
    mov     qword [small_left], 1 << 20
.take:
    mov     rax, [small_ptr]
    add     [small_ptr], rbx
    sub     [small_left], rbx
    pop     rbx
    ret

; state_new: rax = a state of type rdi, with rsi, next rdx and other rcx
state_new:
    mov     rax, [statecount]
    cmp     rax, MAXSTATES
    jae     .full
    inc     qword [statecount]
    mov     r8, rax
    shl     r8, 5                       ;SF_SIZE
    add     r8, states
    mov     [r8 + SF_TYPE], rdi
    mov     [r8 + SF_A], rsi
    mov     [r8 + SF_NEXT], rdx
    mov     [r8 + SF_OTHER], rcx
    ret
.full:
    mov     byte [states_full], 1
    xor     eax, eax
    ret

; build: rax = the state where the chain of nodes rdi begins when state rsi
; comes after it
build:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
.node:
    mov     rax, rsi
    test    rdi, rdi
    jz      .out
    cmp     byte [states_full], 0
    jne     .out
    imul    rbx, rdi, ND_SIZE
    add     rbx, nodes
    mov     rdi, [rbx + ND_NEXT]
    mov     rax, [rbx + ND_TYPE]
    cmp     rax, N_GSTART               ;what a group matched is not needed
    je      .node
    cmp     rax, N_GEND
    je      .node
    cmp     rax, N_BACKREF
    je      .cannot
    push    rax
    call    build                       ;the rest of the chain
    mov     r12, rax
    pop     rax
    cmp     rax, N_ALT
    je      .alt
    cmp     rax, N_REP
    je      .rep
    mov     rdi, rax
    mov     rsi, [rbx + ND_A]
    mov     rdx, r12
    xor     ecx, ecx
    call    state_new
    jmp     .out
.cannot:
    mov     byte [states_full], 1
    jmp     .out

.alt:
    mov     r13, [rbx + ND_A]
    mov     r14, [rbx + ND_B]
    dec     r14
    mov     rax, r13
    add     rax, r14
    mov     rdi, [altlist + rax * 8]
    mov     rsi, r12
    call    build
    mov     r15, rax
.branch:
    test    r14, r14
    jz      .built
    dec     r14
    mov     rax, r13
    add     rax, r14
    mov     rdi, [altlist + rax * 8]
    mov     rsi, r12
    call    build
    mov     edi, N_SPLIT
    mov     rdx, rax
    mov     rcx, r15
    call    state_new
    mov     r15, rax
    jmp     .branch

.rep:
    mov     r13, [rbx + ND_B]           ;at least
    mov     r14, [rbx + ND_C]           ;at most
    mov     r15, r12
    cmp     r14, -1
    jne     .bounded
    mov     edi, N_SPLIT
    xor     edx, edx
    mov     rcx, r12
    call    state_new
    mov     r15, rax
    mov     rdi, [rbx + ND_A]
    mov     rsi, rax
    call    build
    mov     rcx, r15
    shl     rcx, 5
    mov     [states + rcx + SF_NEXT], rax
    jmp     .copies
.bounded:
    sub     r14, r13
    jb      .cannot
.optional:
    test    r14, r14
    jz      .copies
    cmp     byte [states_full], 0
    jne     .out
    mov     rdi, [rbx + ND_A]
    mov     rsi, r15
    call    build
    mov     edi, N_SPLIT
    mov     rdx, rax
    mov     rcx, r12
    call    state_new
    mov     r15, rax
    dec     r14
    jmp     .optional
.copies:
    test    r13, r13
    jz      .built
    cmp     byte [states_full], 0
    jne     .out
    mov     rdi, [rbx + ND_A]
    mov     rsi, r15
    call    build
    mov     r15, rax
    dec     r13
    jmp     .copies
.built:
    mov     rax, r15
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; mark_first: set those of the 256 bytes at rsi that a match can begin with
; when it begins in state rdi; all of them when it can be empty
mark_first:
    mov     rax, [step]
    cmp     [st_gen + rdi * 8], rax
    je      .out
    mov     [st_gen + rdi * 8], rax
    shl     rdi, 5
    add     rdi, states
    mov     rax, [rdi + SF_TYPE]
    cmp     rax, N_SPLIT
    je      .split
    cmp     rax, N_BOL
    je      .next
    cmp     rax, N_EOL
    je      .next
    cmp     rax, N_CHAR
    je      .char
    cmp     rax, N_CLASS
    je      .class
    mov     rdi, rsi
    mov     eax, 0x01010101
    mov     ecx, 64
    rep     stosd
.out:
    ret
.next:
    mov     rdi, [rdi + SF_NEXT]
    jmp     mark_first
.split:
    push    rdi
    push    rsi
    mov     rdi, [rdi + SF_NEXT]
    call    mark_first
    pop     rsi
    pop     rdi
    mov     rdi, [rdi + SF_OTHER]
    jmp     mark_first
.char:
    mov     rax, [rdi + SF_A]
    xor     ecx, ecx
.compare:
    cmp     [fold + rcx], al
    jne     .differs
    mov     byte [rsi + rcx], 1
.differs:
    inc     ecx
    cmp     ecx, 256
    jb      .compare
    ret
.class:
    mov     rdi, [rdi + SF_A]
    shl     rdi, 5
    add     rdi, classes
    xor     ecx, ecx
.member:
    bt      [rdi], ecx
    jnc     .outside
    mov     byte [rsi + rcx], 1
.outside:
    inc     ecx
    cmp     ecx, 256
    jb      .member
    ret

; states_exec: like regex_exec, from state r8 and with the first bytes r9
states_exec:
    push    rbx
    push    rbp
    push    r12
    push    r13
    push    r14
    push    r15
    push    r8
    push    r9
    mov     qword [have_best], 0
    xor     ebx, ebx                    ;position
    xor     ebp, ebp                    ;states in the list
    mov     r12, lists                  ;the list
    mov     r13, lists + MAXSTATES * 16 ;the one for the next position
    inc     qword [step]
.position:
    cmp     qword [have_best], 0
    jne     .started                    ;later ones are of no use
    test    rbp, rbp
    jnz     .start
    mov     rcx, [m_text]
    mov     rdx, [rsp]
    mov     rax, [m_len]
.skip:                                  ;to where one can begin
    cmp     rbx, rax
    jae     .start
    movzx   esi, byte [rcx + rbx]
    cmp     byte [rdx + rsi], 0
    jne     .start
    inc     rbx
    jmp     .skip
.start:
    cmp     byte [opt_x], 0
    je      .anywhere
    mov     rax, rbx
    or      rax, [m_notbol]
    jnz     .started
.anywhere:
    cmp     byte [opt_w], 0
    je      .enter
    mov     rax, rbx
    or      rax, [m_notbol]
    jz      .enter
    mov     rax, [m_text]
    movzx   eax, byte [rax + rbx - 1]
    call    is_word_char
    test    al, al
    jz      .enter
    test    rbp, rbp
    jnz     .started
    inc     rbx
    cmp     rbx, [m_len]
    jbe     .position
    jmp     .end
.enter:
    mov     rdi, [rsp + 8]
    mov     rsi, rbx
    call    state_enter
.started:
    test    rbp, rbp
    jz      .end
    cmp     rbx, [m_len]
    jae     .end
    inc     qword [step]
    mov     r15, r12                    ;read this list...
    mov     r14, rbp
    shl     r14, 4
    add     r14, r12
    mov     r12, r13                    ;...and write the other
    mov     r13, r15
    xor     ebp, ebp
    mov     rax, [m_text]
    movzx   eax, byte [rax + rbx]
    inc     rbx
    push    rax
.state:
    cmp     r15, r14
    jae     .stepped
    mov     rdx, [r15]
    mov     rsi, [r15 + 8]
    add     r15, 16
    cmp     qword [have_best], 0
    je      .wanted
    cmp     rsi, [m_start]
    ja      .state
.wanted:
    shl     rdx, 5
    add     rdx, states
    mov     rcx, [rdx + SF_TYPE]
    mov     rax, [rsp]
    cmp     ecx, N_CHAR
    je      .char
    cmp     ecx, N_ANY
    je      .goes
    cmp     ecx, N_CLASS
    jne     .state
    mov     rcx, [rdx + SF_A]
    shl     rcx, 5
    bt      [classes + rcx], eax
    jc      .goes
    jmp     .state
.char:
    movzx   eax, byte [fold + rax]
    cmp     rax, [rdx + SF_A]
    jne     .state
.goes:
    mov     rdi, [rdx + SF_NEXT]
    call    state_enter
    jmp     .state
.stepped:
    pop     rax
    jmp     .position
.end:
    mov     rax, [m_start]
    mov     [rx_mso], rax
    mov     rax, [best_end]
    mov     [rx_meo], rax
    mov     rax, [have_best]
    add     rsp, 16
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbp
    pop     rbx
    ret

; state_enter: add state rdi, and those that follow without a byte, to the
; list r12 with length rbp, for a match that began at rsi. rbx is the position
; now.
state_enter:
    mov     rax, [step]
    cmp     [st_gen + rdi * 8], rax
    je      .again
    mov     [st_gen + rdi * 8], rax
    mov     [st_slot + rdi * 4], ebp
    mov     rax, rbp
    shl     rax, 4
    add     rax, r12
    mov     [rax], rdi
    mov     [rax + 8], rsi
    inc     rbp
    jmp     .follow
.again:                                 ;only a match that began earlier counts
    mov     eax, [st_slot + rdi * 4]
    shl     rax, 4
    add     rax, r12
    cmp     [rax + 8], rsi
    jbe     .out
    mov     [rax + 8], rsi
.follow:
    shl     rdi, 5
    add     rdi, states
    mov     rax, [rdi + SF_TYPE]
    cmp     eax, N_SPLIT
    je      .split
    cmp     eax, N_MATCH
    je      .match
    cmp     eax, N_BOL
    je      .bol
    cmp     eax, N_EOL
    jne     .out
    cmp     rbx, [m_len]
    jne     .out
.next:
    mov     rdi, [rdi + SF_NEXT]
    jmp     state_enter
.bol:
    mov     rax, rbx
    or      rax, [m_notbol]
    jz      .next
.out:
    ret
.split:
    push    rdi
    mov     rdi, [rdi + SF_NEXT]
    call    state_enter
    pop     rdi
    mov     rdi, [rdi + SF_OTHER]
    jmp     state_enter
.match:
    cmp     rbx, [m_len]
    je      .proper
    cmp     byte [opt_x], 0
    jne     .out
    cmp     byte [opt_w], 0
    je      .proper
    mov     rax, [m_text]
    movzx   eax, byte [rax + rbx]
    call    is_word_char
    test    al, al
    jnz     .out
.proper:
    cmp     qword [have_best], 0
    je      .better
    cmp     rsi, [m_start]
    ja      .out
    jb      .better
    cmp     rbx, [best_end]
    jbe     .out
.better:
    mov     qword [have_best], 1
    mov     [m_start], rsi
    mov     [best_end], rbx
    ret

; regex_exec: pattern rdi against the rdx characters at rsi, with rcx saying
; whether something comes before that text, and r8 and r9 the first state and
; the bytes that a match can begin with.
;   al = 1 on a match, with rx_mso and rx_meo bracketing it.
regex_exec:
    mov     [m_text], rsi
    mov     [m_len], rdx
    mov     [m_notbol], rcx
    test    r8, r8
    jnz     states_exec
; What is left to do after the piece in hand is carried as a continuation,
; which is how a group or a repeat knows where to go once its own contents
; have matched. That takes some hundred bytes of stack for each repetition.
    push    rbp
    mov     rbp, rsp
    push    rdi
    cmp     qword [bigstack], 0
    jne     .stack
    mov     edi, BIGSTACK
    call    xalloc
    add     rax, BIGSTACK
    mov     [bigstack], rax
.stack:
    pop     rdi
    mov     rsp, [bigstack]
    call    .tries
    mov     rsp, rbp
    pop     rbp
    ret
.tries:
    push    rbx
    push    r12
    push    r13
    mov     rbx, rdi
    xor     r12, r12
.start:
    cmp     r12, [m_len]
    ja      .nomatch
    mov     qword [conttop], 0
    mov     qword [have_best], 0
    mov     qword [best_end], -1
    mov     rcx, MAXGROUPS
.clear:
    dec     rcx
    mov     qword [cap_s + rcx * 8], -1
    mov     qword [cap_e + rcx * 8], -1
    test    rcx, rcx
    jnz     .clear
    mov     [m_start], r12
    mov     rdi, rbx
    mov     rsi, r12
    xor     rdx, rdx
    call    rx_match
    cmp     qword [have_best], 0
    jne     .found
    inc     r12
    jmp     .start
.found:
    mov     [rx_mso], r12
    mov     rax, [best_end]
    mov     [rx_meo], rax
    mov     al, 1
    pop     r13
    pop     r12
    pop     rbx
    ret
.nomatch:
    xor     al, al
    pop     r13
    pop     r12
    pop     rbx
    ret

; cont_push: record that rdi is still to be done afterwards. rax is the new
; continuation, rsi its parent.
cont_push:
    mov     rax, [conttop]
    cmp     rax, MAXCONTS
    jae     too_large
    inc     qword [conttop]
    imul    rax, rax, CT_SIZE
    add     rax, conts
    mov     qword [rax + CT_KIND], 0
    mov     [rax + CT_NODE], rdi
    mov     [rax + CT_PARENT], rsi
    ret

; cont_push_rep: record that a repeat has one more turn available.
;   rdi = the repeat, rsi = parent, rdx = turns taken, rcx = where this turn
;   began
cont_push_rep:
    mov     rax, [conttop]
    cmp     rax, MAXCONTS
    jae     too_large
    inc     qword [conttop]
    imul    rax, rax, CT_SIZE
    add     rax, conts
    mov     qword [rax + CT_KIND], 1
    mov     [rax + CT_NODE], rdi
    mov     [rax + CT_PARENT], rsi
    mov     [rax + CT_COUNT], rdx
    mov     [rax + CT_START], rcx
    ret

; rx_match: work through the chain at rdi from position rsi, with rdx left
; to do afterwards.
rx_match:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    mov     rbx, rdi
    mov     r12, rsi
    mov     r13, rdx
.step:
    test    rbx, rbx
    jz      .chainend
    imul    r14, rbx, ND_SIZE
    add     r14, nodes
    mov     rax, [r14 + ND_TYPE]
    cmp     rax, N_CHAR
    je      .char
    cmp     rax, N_ANY
    je      .any
    cmp     rax, N_CLASS
    je      .class
    cmp     rax, N_BOL
    je      .bol
    cmp     rax, N_EOL
    je      .eol
    cmp     rax, N_GSTART
    je      .gstart
    cmp     rax, N_GEND
    je      .gend
    cmp     rax, N_BACKREF
    je      .backref
    cmp     rax, N_ALT
    je      .alt
    jmp     .rep

.char:
    cmp     r12, [m_len]
    jae     .out
    mov     rax, [m_text]
    movzx   eax, byte [rax + r12]
    cmp     byte [opt_i], 0
    je      .charcmp
    call    upper_al
    movzx   eax, al
.charcmp:
    cmp     rax, [r14 + ND_A]
    jne     .out
    inc     r12
    mov     rbx, [r14 + ND_NEXT]
    jmp     .step
.any:
    cmp     r12, [m_len]
    jae     .out
    inc     r12
    mov     rbx, [r14 + ND_NEXT]
    jmp     .step
.class:
    cmp     r12, [m_len]
    jae     .out
    mov     rax, [m_text]
    movzx   eax, byte [rax + r12]
    mov     rcx, [r14 + ND_A]
    imul    rcx, rcx, 32
    add     rcx, classes
    mov     rdx, rax
    shr     rdx, 3
    and     rax, 7
    movzx   esi, byte [rcx + rdx]
    mov     rcx, rax
    shr     rsi, cl
    test    rsi, 1
    jz      .out
    inc     r12
    mov     rbx, [r14 + ND_NEXT]
    jmp     .step
.bol:
    test    r12, r12
    jnz     .out
    cmp     qword [m_notbol], 0
    jne     .out
    mov     rbx, [r14 + ND_NEXT]
    jmp     .step
.eol:
    cmp     r12, [m_len]
    jne     .out
    mov     rbx, [r14 + ND_NEXT]
    jmp     .step
.gstart:
    mov     r15, [r14 + ND_A]
    cmp     r15, MAXGROUPS              ;nothing refers to these
    jae     .nogroup
    mov     rax, [cap_s + r15 * 8]
    push    rax
    mov     [cap_s + r15 * 8], r12
    mov     rdi, [r14 + ND_NEXT]
    mov     rsi, r12
    mov     rdx, r13
    call    rx_match
    pop     rax
    mov     [cap_s + r15 * 8], rax
    jmp     .out
.gend:
    mov     r15, [r14 + ND_A]
    cmp     r15, MAXGROUPS              ;nothing refers to these
    jae     .nogroup
    mov     rax, [cap_e + r15 * 8]
    push    rax
    mov     [cap_e + r15 * 8], r12
    mov     rdi, [r14 + ND_NEXT]
    mov     rsi, r12
    mov     rdx, r13
    call    rx_match
    pop     rax
    mov     [cap_e + r15 * 8], rax
    jmp     .out
.nogroup:
    mov     rbx, [r14 + ND_NEXT]
    jmp     .step
.backref:
    mov     r15, [r14 + ND_A]
    mov     rax, [cap_s + r15 * 8]
    cmp     rax, 0
    jl      .out
    mov     rcx, [cap_e + r15 * 8]
    cmp     rcx, 0
    jl      .out
    sub     rcx, rax                    ;how long the earlier text was
    mov     rdx, r12
    add     rdx, rcx
    cmp     rdx, [m_len]
    ja      .out
    mov     rsi, [m_text]
    xor     rdx, rdx
.refbyte:
    cmp     rdx, rcx
    jae     .refok
    push    rax
    mov     rdi, rax
    add     rdi, rdx
    movzx   eax, byte [rsi + rdi]
    cmp     byte [opt_i], 0
    je      .refleft
    call    upper_al
.refleft:
    mov     rdi, rax
    mov     rax, r12
    add     rax, rdx
    movzx   eax, byte [rsi + rax]
    cmp     byte [opt_i], 0
    je      .refcmp
    call    upper_al
.refcmp:
    cmp     al, dil
    pop     rax
    jne     .out
    inc     rdx
    jmp     .refbyte
.refok:
    add     r12, rcx
    mov     rbx, [r14 + ND_NEXT]
    jmp     .step
.alt:
    mov     rax, [conttop]
    push    rax
    mov     rdi, [r14 + ND_NEXT]
    mov     rsi, r13
    call    cont_push
    mov     r15, rax
    mov     rcx, [r14 + ND_A]
    push    rcx
    xor     rcx, rcx
    push    rcx
.altbranch:
    mov     rcx, [rsp]
    cmp     rcx, [r14 + ND_B]
    jae     .altdone
    mov     rdx, [rsp + 8]
    add     rdx, rcx
    mov     rdi, [altlist + rdx * 8]
    mov     rsi, r12
    mov     rdx, r15
    call    rx_match
    inc     qword [rsp]
    jmp     .altbranch
.altdone:
    add     rsp, 16
    pop     rax
    mov     [conttop], rax
    jmp     .out
.rep:
    mov     rdi, rbx
    mov     rsi, r12
    mov     rdx, r13
    xor     rcx, rcx
    call    rep_enter
    jmp     .out
.chainend:
    mov     rdi, r13
    mov     rsi, r12
    call    follow_cont
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; rep_enter: a repeat at rdi from rsi, with rdx to do afterwards and rcx
; turns already taken.
rep_enter:
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    mov     rbx, rdi
    mov     r12, rsi
    mov     r13, rdx
    mov     r15, rcx
    imul    r14, rbx, ND_SIZE
    add     r14, nodes
    mov     rax, [r14 + ND_C]
    cmp     rax, -1
    je      .again
    cmp     r15, rax
    jae     .enough
.again:
    mov     rax, [conttop]
    push    rax
    mov     rdi, rbx
    mov     rsi, r13
    lea     rdx, [r15 + 1]
    mov     rcx, r12
    call    cont_push_rep
    mov     rdx, rax
    mov     rdi, [r14 + ND_A]
    mov     rsi, r12
    call    rx_match
    pop     rax
    mov     [conttop], rax
.enough:
    cmp     r15, [r14 + ND_B]
    jb      .out
    mov     rdi, [r14 + ND_NEXT]
    mov     rsi, r12
    mov     rdx, r13
    call    rx_match
.out:
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    ret

; follow_cont: nothing is left of the piece in hand, so pick up whatever was
; put aside.
follow_cont:
    push    rbx
    push    r12
    push    r13
    mov     rbx, rdi
    mov     r12, rsi
    test    rbx, rbx
    jz      .whole
    cmp     qword [rbx + CT_KIND], 0
    jne     .repeat
    mov     rdi, [rbx + CT_NODE]
    mov     rsi, r12
    mov     rdx, [rbx + CT_PARENT]
    call    rx_match
    jmp     .out
.repeat:
    mov     rax, [rbx + CT_START]
    cmp     rax, r12
    jne     .keepgoing
; the body matched nothing, so going round again would never end
    mov     r13, [rbx + CT_NODE]
    imul    rax, r13, ND_SIZE
    add     rax, nodes
    mov     rcx, [rbx + CT_COUNT]
    cmp     rcx, [rax + ND_B]
    jb      .out
    mov     rdi, [rax + ND_NEXT]
    mov     rsi, r12
    mov     rdx, [rbx + CT_PARENT]
    call    rx_match
    jmp     .out
.keepgoing:
    mov     rdi, [rbx + CT_NODE]
    mov     rsi, r12
    mov     rdx, [rbx + CT_PARENT]
    mov     rcx, [rbx + CT_COUNT]
    call    rep_enter
    jmp     .out
.whole:
; the whole pattern fitted; keep it when it reaches further than any before
    cmp     qword [have_best], 0
    je      .better
    cmp     r12, [best_end]
    jbe     .out
.better:
    mov     [best_end], r12
    mov     qword [have_best], 1
    mov     rcx, MAXGROUPS
.save:
    dec     rcx
    mov     rax, [cap_s + rcx * 8]
    mov     [best_s + rcx * 8], rax
    mov     rax, [cap_e + rcx * 8]
    mov     [best_e + rcx * 8], rax
    test    rcx, rcx
    jnz     .save
.out:
    pop     r13
    pop     r12
    pop     rbx
    ret
