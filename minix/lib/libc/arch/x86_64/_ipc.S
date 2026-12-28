#include <minix/ipcconst.h>
/* Native SysV arguments remain in RDI and RSI, operation in RAX.
 * The interrupt preserves RDX (receive status pointer). RBX is the
 * secondary result and must be preserved across the libc call. */
.text
.macro ipc name, op
.globl \name
.type \name,@function
\name:
    pushq %rbx
    movl $\op,%eax
.if \op == SENDA
    /* C: (table, count); common kernel ABI: (count, table). */
    xchgq %rdi,%rsi
.endif
    int $IPCVEC_INTR
.if \op == RECEIVE
    testq %rdx,%rdx
    jz 1f
    movl %ebx,(%rdx)
1:
.endif
.if \op == MINIX_KERNINFO
    movq %rbx,(%rdi)
.endif
    popq %rbx
    ret
.size \name,.-\name
.endm
ipc _ipc_send_intr, SEND
ipc _ipc_receive_intr, RECEIVE
ipc _ipc_sendrec_intr, SENDREC
ipc _ipc_notify_intr, NOTIFY
ipc _ipc_sendnb_intr, SENDNB
ipc _ipc_senda_intr, SENDA
ipc ipc_minix_kerninfo, MINIX_KERNINFO
.section .note.GNU-stack,"",@progbits
