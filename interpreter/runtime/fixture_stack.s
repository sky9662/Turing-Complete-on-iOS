.text
.p2align 2
.globl _fixture_stack_size
_fixture_stack_size:
    mov w1, #0x1ff000
    b _pthread_attr_setstacksize
