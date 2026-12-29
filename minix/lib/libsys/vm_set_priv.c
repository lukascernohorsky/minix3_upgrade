#include "syslib.h"

#include <unistd.h>
#include <string.h>
#include <errno.h>
#include <minix/bitmap.h>

int
vm_set_priv(endpoint_t ep, void *buf, int sys_proc)
{
	message m;

	memset(&m, 0, sizeof(m));
#if MINIX_IPC_CONFIG_NATIVE_AMD64
	_Static_assert(sizeof(bitchunk_t)==sizeof(uint32_t), "VM mask word width");
	_Static_assert(VM_CALL_MASK_SIZE==MINIX_NATIVE_VM_RS_MASK_WORDS, "VM mask wire size");
	if (!minix_native_vm_rs_priv_pack(&m.m_native_vm_rs_priv, ep,
	    buf, (unsigned)sys_proc)) return EINVAL;
#else
	m.VM_RS_NR = ep;
	m.VM_RS_BUF = (long) buf;
	m.VM_RS_SYS = sys_proc;
#endif

	return _taskcall(VM_PROC_NR, VM_RS_SET_PRIV, &m);
}
