// Statically signed adapter code, never allocated or executed as host JIT.
// Each wrapper preserves native entry state before resolving TCIEnter.
.text
.macro TCI_STUB name, operation
.globl _tci_\name
.p2align 2
_tci_\name:
1:
    sub sp, sp, #800
    stp x0, x1, [sp, #0]
    stp x2, x3, [sp, #16]
    stp x4, x5, [sp, #32]
    stp x6, x7, [sp, #48]
    stp x8, x9, [sp, #64]
    stp x10, x11, [sp, #80]
    stp x12, x13, [sp, #96]
    stp x14, x15, [sp, #112]
    stp x16, x17, [sp, #128]
    stp x18, x19, [sp, #144]
    stp x20, x21, [sp, #160]
    stp x22, x23, [sp, #176]
    stp x24, x25, [sp, #192]
    stp x26, x27, [sp, #208]
    stp x28, x29, [sp, #224]
    str x30, [sp, #240]
    mrs x16, nzcv
    str x16, [sp, #248]
    stp q0, q1, [sp, #256]
    stp q2, q3, [sp, #288]
    stp q4, q5, [sp, #320]
    stp q6, q7, [sp, #352]
    stp q8, q9, [sp, #384]
    stp q10, q11, [sp, #416]
    stp q12, q13, [sp, #448]
    stp q14, q15, [sp, #480]
    stp q16, q17, [sp, #512]
    stp q18, q19, [sp, #544]
    stp q20, q21, [sp, #576]
    stp q22, q23, [sp, #608]
    stp q24, q25, [sp, #640]
    stp q26, q27, [sp, #672]
    stp q28, q29, [sp, #704]
    stp q30, q31, [sp, #736]
    mrs x16, fpcr
    str x16, [sp, #768]
    mrs x16, fpsr
    str x16, [sp, #776]
    add x16, sp, #800
    str x16, [sp, #784]
    mov x0, #-2
    adr x1, 4f
.globl _tci_\name\()_resolve
_tci_\name\()_resolve:
    .word 0x94000000 // BL is bound to the validated dlsym stub at file rewrite.
    cbz x0, 3f
    mov x16, x0
    mov x0, sp
    mov w1, #\operation
    adr x2, 1b
    blr x16
    cbnz w0, 3f
    ldr x16, [sp, #768]
    msr fpcr, x16
    ldr x16, [sp, #776]
    msr fpsr, x16
    ldr x16, [sp, #248]
    msr nzcv, x16
    ldp q0, q1, [sp, #256]
    ldp q2, q3, [sp, #288]
    ldp q4, q5, [sp, #320]
    ldp q6, q7, [sp, #352]
    ldp q8, q9, [sp, #384]
    ldp q10, q11, [sp, #416]
    ldp q12, q13, [sp, #448]
    ldp q14, q15, [sp, #480]
    ldp q16, q17, [sp, #512]
    ldp q18, q19, [sp, #544]
    ldp q20, q21, [sp, #576]
    ldp q22, q23, [sp, #608]
    ldp q24, q25, [sp, #640]
    ldp q26, q27, [sp, #672]
    ldp q28, q29, [sp, #704]
    ldp q30, q31, [sp, #736]
    ldp x0, x1, [sp, #0]
    ldp x2, x3, [sp, #16]
    ldp x4, x5, [sp, #32]
    ldp x6, x7, [sp, #48]
    ldp x8, x9, [sp, #64]
    ldp x10, x11, [sp, #80]
    ldp x12, x13, [sp, #96]
    ldp x14, x15, [sp, #112]
    ldp x16, x17, [sp, #128]
    ldp x18, x19, [sp, #144]
    ldp x20, x21, [sp, #160]
    ldp x22, x23, [sp, #176]
    ldp x24, x25, [sp, #192]
    ldp x26, x27, [sp, #208]
    ldp x28, x29, [sp, #224]
    ldr x30, [sp, #240]
    add sp, sp, #800
    .if \operation == 5
.globl _tci_bootstrap_displaced
_tci_bootstrap_displaced:
    .word 0xd503201f // Validated, non-PC-relative first main instruction.
.globl _tci_bootstrap_continue
_tci_bootstrap_continue:
    .word 0x14000000 // Static branch to main + 4, bound by the file converter.
    .else
    ret
    .endif
3:
    mov w0, #70
.globl _tci_\name\()_exit
_tci_\name\()_exit:
    .word 0x94000000 // BL is bound to the validated _exit stub.
    brk #0 // _exit must not return; never return partial guest state.
4:
    .asciz "TCIEnter"
.p2align 2
.endm
TCI_STUB allocate, 0
TCI_STUB persistent, 1
TCI_STUB transition, 2
TCI_STUB invoke, 3
TCI_STUB free, 4
TCI_STUB bootstrap, 5
