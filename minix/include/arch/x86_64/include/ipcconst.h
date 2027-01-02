#ifndef _MINIX_AMD64_IPCCONST_H_
#define _MINIX_AMD64_IPCCONST_H_

/* Native interrupt gates, matching the AMD64 IDT and libc entry stubs.
 * SysV RDI holds the message pointer; saved RBX carries receive status.
 * There are no native user-mapped alternate trap vectors yet.
 * Keep these constants usable by assembler as well as C. */
#define KERVEC_INTR 0xf0
#define IPCVEC_INTR 0xf1
#define IPC_STATUS_REG bx

#endif
