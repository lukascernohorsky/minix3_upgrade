#ifndef _MINIX_IPC_PATH_H
#define _MINIX_IPC_PATH_H

#include <sys/types.h>
#include <minix/type.h>
#include <minix/ipc_wire.h>

#define M_PATH_STRING_MAX 40

/* The historical i386 representation stores both the address and
 * the inline path. Native LP64 preserves the full inline capacity and
 * full pointer width by storing the representation selected by len
 * (which already includes the terminating NUL). */
typedef struct {
#if MINIX_IPC_COMPACT_NATIVE
	size_t len;
	int flags;
	mode_t mode;
	union {
		vir_bytes name;
		char buf[M_PATH_STRING_MAX];
	};
#else
	vir_bytes name;
	size_t len;
	int flags;
	mode_t mode;
	char buf[M_PATH_STRING_MAX];
#endif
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
#if !MINIX_IPC_COMPACT_NATIVE
	path->name = (vir_bytes)name;
#endif
	if (minix_ipc_path_is_inline(len)) {
		for (i = 0; i < len; i++)
			path->buf[i] = name[i];
	}
#if MINIX_IPC_COMPACT_NATIVE
	else {
		path->name = (vir_bytes)name;
	}
#endif
}
#endif /* _MINIX_IPC_PATH_H */
