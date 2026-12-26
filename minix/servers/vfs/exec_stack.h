#ifndef _VFS_EXEC_STACK_H
#define _VFS_EXEC_STACK_H

#include <minix/addr_types.h>
#include <limits.h>
#include <stddef.h>

/* argv[0] is an address in the future process, never a local pointer.
 * Convert an already-measured frame offset only after checking its range.
 * The old first argument address minus the prepended byte count is the
 * new argument address in that process. Neither address is dereferenced. */
static inline int
vfs_exec_arg0_position(vir_bytes base, vir_bytes arg0, size_t frame_bytes,
    size_t arg_len, int *offset, vir_bytes *new_arg0)
{
	vir_bytes difference;

	if (frame_bytes < 2 * sizeof(char *) || frame_bytes > ARG_MAX ||
	    arg_len == 0 || arg_len > ARG_MAX || arg0 < base ||
	    arg0 < arg_len)
		return 0;
	difference = arg0 - base;
	if (difference < 2 * sizeof(char *) || difference >= frame_bytes ||
	    difference > INT_MAX)
		return 0;
	*offset = (int)difference;
	*new_arg0 = arg0 - arg_len;
	return 1;
}

#endif
