// Independently authored fixed synthetic circuit-state mixing kernel.
// AAPCS64: x0=data, x1=cell count, x2=rounds, x3=seed; x0=checksum.
// Only x0-x6 and NZCV are clobbered. No stack or host callbacks.
.text
.globl _tc_workload
.p2align 2
_tc_workload:
    cbz x1, 5f
    cbz x2, 5f
1:
    mov x4, x0
    mov x5, x1
2:
    ldr x6, [x4]
    eor x6, x6, x3
    adds x6, x6, #1
    b.cs 3f
    eor x6, x6, x6, lsr #17
    b 4f
3:
    mvn x6, x6
4:
    mul x6, x6, x3
    str x6, [x4]
    eor x3, x3, x6
    add x4, x4, #8
    subs x5, x5, #1
    b.ne 2b
    subs x2, x2, #1
    b.ne 1b
5:
    mov x0, x3
    ret
