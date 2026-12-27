#include <minix/ipcconst.h>
.text
.globl _do_kernel_call_intr
.type _do_kernel_call_intr,@function
_do_kernel_call_intr:
    /* SysV already places message * in RDI. Result is in m_type. */
    int $KERVEC_INTR
    ret
.size _do_kernel_call_intr,.-_do_kernel_call_intr
.section .note.GNU-stack,"",@progbits
