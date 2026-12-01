// Independent source-integration fixture: code pointer remains in x0,
// data/length/rounds/seed occupy x1-x4. Includes guest stack and local calls.
.text
.globl _tc_dispatch_fixture
.p2align 2
_tc_dispatch_fixture:
0:
    adr x9, 0b
    cmp x0, x9
    b.ne 9f
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    cbz x2, 5f
    cbz x3, 5f
1:
    mov x5, x1
    mov x6, x2
2:
    ldr x7, [x5]
    bl 6f
    str x7, [x5]
    eor x4, x4, x7
    add x5, x5, #8
    subs x6, x6, #1
    b.ne 2b
    subs x3, x3, #1
    b.ne 1b
5:
    mov x0, x4
    ldp x29, x30, [sp], #16
    ret
6:
    eor x7, x7, x4
    adds x7, x7, #1
    b.cs 7f
    eor x7, x7, x7, lsr #17
    b 8f
7:
    mvn x7, x7
8:
    mul x7, x7, x4
    ret
9:
    movn x0, #0
    ret

.globl _tc_native_region_dispatch
_tc_native_region_dispatch:
    br x0
