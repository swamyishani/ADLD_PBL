; =============================================================================
; selfmod.asm - Self-modifying code demo (x86-64 Linux, NASM, no libc)
;
; Four stages, each patching the program's own instruction bytes at runtime
; and printing the bytes before and after so the change is visible:
;
;   [1] Opcode flip       ADD -> SUB by changing ONE byte of the opcode
;   [2] Immediate patch   rewrite the imm32 inside "mov eax, imm32"
;   [3] NOP <-> JMP       the Linux "static key" trick: a 5-byte NOP becomes
;                         a jmp to tracing code, then is switched back
;   [4] Self-modifying loop   "add ebx, imm8" doubles its own step each pass
;
; Build:
;   nasm -f elf64 selfmod.asm -o selfmod.o
;   ld -N --no-warn-rwx-segments selfmod.o -o selfmod  (older ld: omit 2nd flag)
;   ./selfmod
;
; Why it works: "ld -N" (omagic) makes the text segment writable, so the
; loader maps the code RWX (a normal link maps .text read+execute only).
; On x86 the hardware keeps the instruction cache coherent
; with stores into code (it detects the hit and flushes the pipeline). On ARM
; or RISC-V you would need explicit maintenance (dc cvau / ic ivau / isb, or
; fence.i) before executing a modified instruction.
;
; Things to try:
;   * Link without -N: the first patch now segfaults (W^X in action).
;   * Run under gdb and use  x/4xb &op_site  before and after each patch.
;   * In stage 4, run 8 passes instead of 7: imm8 = 0x80 is sign-extended to
;     -128, so the "sum" suddenly drops. Encoding details matter.
; =============================================================================

bits 64
default rel

global _start

section .text progbits alloc exec write align=16

; ---- helper macros ---------------------------------------------------------

; PRINT "text", 10   - write a literal string (comma-separated db items)
%macro PRINT 1+
    section .data
%%str:  db %1
%%len   equ $ - %%str
    section .text
    lea     rsi, [%%str]
    mov     edx, %%len
    call    write_out
%endmacro

; SHOW label, n      - print n bytes starting at label as hex, then newline
%macro SHOW 2
    lea     rsi, [%1]
    mov     ecx, %2
    call    print_bytes
    PRINT   10
%endmacro

; ---- main ------------------------------------------------------------------

_start:
    PRINT   "=== Self-modifying code demo (x86-64 Linux) ===", 10, 10

    ; ------------------------------------------------------------------
    ; [1] Opcode flip: 48 01 D8 (add rax,rbx)  ->  48 29 D8 (sub rax,rbx)
    ; ------------------------------------------------------------------
    PRINT   "[1] Opcode flip: ADD -> SUB (one byte changes)", 10
    PRINT   "    before:  "
    SHOW    op_site, 4
    mov     rax, 100
    mov     rbx, 30
    call    op_site
    mov     r13, rax
    PRINT   "    100 op 30 = "
    mov     rax, r13
    call    print_u64
    PRINT   10

    mov     byte [op_site + 1], 0x29        ; 0x01 (ADD) -> 0x29 (SUB)

    PRINT   "    after:   "
    SHOW    op_site, 4
    mov     rax, 100
    mov     rbx, 30
    call    op_site
    mov     r13, rax
    PRINT   "    100 op 30 = "
    mov     rax, r13
    call    print_u64
    PRINT   10, 10

    ; ------------------------------------------------------------------
    ; [2] Immediate patch: B8 11 11 11 11 -> B8 EA 07 00 00
    ; ------------------------------------------------------------------
    PRINT   "[2] Immediate patch: mov eax, imm32", 10
    PRINT   "    before:  "
    SHOW    imm_site, 6
    call    imm_site
    mov     r13d, eax
    PRINT   "    returns  "
    mov     eax, r13d
    call    print_u64
    PRINT   10

    mov     dword [imm_site + 1], 2026      ; overwrite the 4 immediate bytes

    PRINT   "    after:   "
    SHOW    imm_site, 6
    call    imm_site
    mov     r13d, eax
    PRINT   "    returns  "
    mov     eax, r13d
    call    print_u64
    PRINT   10, 10

    ; ------------------------------------------------------------------
    ; [3] NOP <-> JMP: enable and disable tracing by patching a 5-byte NOP
    ; ------------------------------------------------------------------
    PRINT   "[3] NOP <-> JMP patching (the kernel's 'static key' trick)", 10
    PRINT   "    tracing OFF: "
    SHOW    key_site, 5
    call    work
    PRINT   "    work() ran silently", 10

    mov     byte [key_site], 0xE9                       ; jmp rel32
    mov     dword [key_site + 1], trace_stub - key_site - 5
    PRINT   "    tracing ON:  "
    SHOW    key_site, 5
    call    work
    PRINT   "    work() ran after the trace line", 10

    mov     dword [key_site], 0x00441F0F                ; 0F 1F 44 00 ..
    mov     byte  [key_site + 4], 0x00                  ; .. 00 = 5-byte NOP
    PRINT   "    tracing OFF: "
    SHOW    key_site, 5
    call    work
    PRINT   "    work() ran silently again", 10, 10

    ; ------------------------------------------------------------------
    ; [4] Self-modifying loop: the imm8 of "add ebx, imm8" doubles each pass
    ; ------------------------------------------------------------------
    PRINT   "[4] Self-modifying loop: the ADD step doubles every pass", 10
    PRINT   "    instruction before: "
    SHOW    step_site, 3
    PRINT   "    running sums:       "
    xor     ebx, ebx
    mov     r12d, 7
loop4:
step_site:
    add     ebx, strict byte 1                  ; 83 C3 imm8  (imm8 at +2)
    mov     eax, ebx
    call    print_u64
    PRINT   " "
    shl     byte [step_site + 2], 1             ; 1 -> 2 -> 4 -> ... -> 128
    dec     r12d
    jnz     loop4
    PRINT   10
    PRINT   "    instruction after:  "
    SHOW    step_site, 3

    PRINT   10, "Done. Every change above was made by the program to itself.", 10

    mov     eax, 60                             ; exit(0)
    xor     edi, edi
    syscall

; ---- functions that get patched --------------------------------------------

op_site:                                        ; stage 1
    add     rax, rbx                            ; 48 01 D8
    ret

imm_site:                                       ; stage 2
    mov     eax, 0x11111111                     ; B8 11 11 11 11
    ret

work:                                           ; stage 3
key_site:
    db      0x0F, 0x1F, 0x44, 0x00, 0x00        ; 5-byte NOP ("tracing off")
work_body:
    mov     eax, 42
    ret

trace_stub:                                     ; reached only when patched in
    PRINT   "    [trace] work() entered", 10
    jmp     work_body

; ---- runtime helpers -------------------------------------------------------

; write_out: rsi = buffer, edx = length
write_out:
    mov     eax, 1                              ; sys_write
    mov     edi, 1                              ; stdout
    syscall
    ret

; print_u64: print rax in decimal (no newline)
print_u64:
    lea     r8, [numbuf + 24]
    mov     rsi, r8
    mov     ecx, 10
.digit:
    xor     edx, edx
    div     rcx
    add     dl, '0'
    dec     rsi
    mov     [rsi], dl
    test    rax, rax
    jnz     .digit
    mov     rdx, r8
    sub     rdx, rsi
    call    write_out
    ret

; print_bytes: rsi = address, ecx = count; prints "HH HH HH " (no newline)
print_bytes:
    lea     r9, [hexdigits]
    lea     rdi, [hexbuf]
    mov     r8, rdi
.next:
    movzx   eax, byte [rsi]
    mov     edx, eax
    shr     edx, 4
    mov     dl, [r9 + rdx]
    mov     [rdi], dl
    and     eax, 0x0F
    mov     al, [r9 + rax]
    mov     [rdi + 1], al
    mov     byte [rdi + 2], ' '
    add     rdi, 3
    inc     rsi
    dec     ecx
    jnz     .next
    mov     rsi, r8
    mov     rdx, rdi
    sub     rdx, r8
    call    write_out
    ret

section .data
hexdigits:  db "0123456789ABCDEF"

section .bss
numbuf:     resb 32
hexbuf:     resb 64