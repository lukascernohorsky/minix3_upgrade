/* Native-width initial break; the static program linker defines _end. */
.data
.p2align 3
.globl _brksize
.type _brksize,@object
_brksize:
    .quad _end
.size _brksize,.-_brksize
.section .note.GNU-stack,"",@progbits
