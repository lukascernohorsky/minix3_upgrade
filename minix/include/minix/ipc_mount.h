#ifndef _MINIX_IPC_MOUNT_H
#define _MINIX_IPC_MOUNT_H

#include <sys/types.h>
#include <sys/stdint.h>
#include <minix/type.h>
#include <minix/ipc_wire.h>

/* Preserve native lengths and addresses; the widened AMD64 envelope
 * provides room for all fields without narrowing or a sentinel. */
typedef struct {
	int flags;
	size_t devlen;
	size_t pathlen;
	size_t typelen;
	size_t labellen;
	vir_bytes dev;
	vir_bytes path;
	vir_bytes type;
	vir_bytes label;
	uint8_t padding[20];
} mess_lc_vfs_mount;
_ASSERT_MSG_SIZE(mess_lc_vfs_mount);
#endif /* _MINIX_IPC_MOUNT_H */
