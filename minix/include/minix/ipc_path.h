#ifndef _MINIX_IPC_PATH_H
#define _MINIX_IPC_PATH_H

#include <sys/types.h>
#include <minix/type.h>
#include <minix/ipc_wire.h>

#define M_PATH_STRING_MAX 40

/* Preserve the address and all inline bytes in both native ABIs.
 * The expanded AMD64 transport has room for their native widths. */
typedef struct {
	vir_bytes name;
	size_t len;
	int flags;
	mode_t mode;
	char buf[M_PATH_STRING_MAX];
} mess_lc_vfs_path;
_ASSERT_MSG_SIZE(mess_lc_vfs_path);

static inline int
minix_ipc_path_is_inline(size_t len)
{
	return len <= M_PATH_STRING_MAX;
}

/* The caller has measured a valid source name including its NUL.
 * Preserve flags and mode set separately by the system-call wrapper. */
static inline void
minix_ipc_path_load(mess_lc_vfs_path *path, const char *name, size_t len)
{
	size_t i;

	path->len = len;
	path->name = (vir_bytes)name;
	if (minix_ipc_path_is_inline(len)) {
		for (i = 0; i < len; i++)
			path->buf[i] = name[i];
	}
}
#endif /* _MINIX_IPC_PATH_H */
