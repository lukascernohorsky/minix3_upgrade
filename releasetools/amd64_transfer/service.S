/* Separate ELF input for the VM service loader test. */
.section .text.start,"ax"
.globl _start
_start:
    ud2
.data
.quad 0x1122334455667788
.bss
.balign 4096
.skip 4096
.section .note.GNU-stack,"",@progbits
