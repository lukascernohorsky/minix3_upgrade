#ifndef _MINIX_IPC_MOUNT_H
#define _MINIX_IPC_MOUNT_H

#include <sys/types.h>
#include <sys/stdint.h>
#include <minix/type.h>
#include <minix/ipc_wire.h>

/* All four lengths describe bounded NUL-terminated VFS inputs.
 * The native LP64 representation keeps full address widths. Values
 * outside 32 bits are represented by a rejected over-limit sentinel,
 * never truncated into a valid length or the zero-device case. The
 * receiver retains its existing order of authorization and validation. */
typedef struct {
	int flags;
#if MINIX_IPC_COMPACT_NATIVE
	uint32_t devlen;
	uint32_t pathlen;
	uint32_t typelen;
	uint32_t labellen;
	uint8_t align64[4];
#else
	size_t devlen;
	size_t pathlen;
	size_t typelen;
	size_t labellen;
#endif
	vir_bytes dev;
	vir_bytes path;
	vir_bytes type;
	vir_bytes label;
#if !MINIX_IPC_COMPACT_NATIVE
	uint8_t padding[20];
#endif
} mess_lc_vfs_mount;
_ASSERT_MSG_SIZE(mess_lc_vfs_mount);

static inline size_t
minix_ipc_mount_length(size_t len)
{
#if MINIX_IPC_COMPACT_NATIVE
	if (len > UINT32_MAX)
		return UINT32_MAX;
#endif
	return len;
}
#endif /* _MINIX_IPC_MOUNT_H */
