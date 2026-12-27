#ifndef _IPC_CONST_H
#define _IPC_CONST_H

/* Existing architecture-specific trap and register declarations remain
 * available to historical kernel and assembly consumers. */
#if defined(__x86_64__) && defined(__LP64__)
/* Native saved RBX carries the secondary receive status. */
#define IPC_STATUS_REG bx
/* SysV RDI holds the message pointer at the native interrupt gate. */
#define KERVEC_INTR 0xf0
#define IPCVEC_INTR 0xf1
#else
#include <machine/ipcconst.h>
#endif
#include <minix/ipc_wire.h>
#endif /* IPC_CONST_H */
