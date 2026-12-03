// Independently authored fixture; assembled only, never executed as host code.
.text
.globl long_budget_fixture
long_budget_fixture:
    mov x1, #0
    movz x2, #0x5a00
    movk x2, #0x262, lsl #16
1:
    add x1, x1, #1
    subs x2, x2, #1
    b.ne 1b
    mov x0, x1
    ret
