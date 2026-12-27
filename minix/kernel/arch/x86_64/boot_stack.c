/* Compile the same bounded explicit native frame builder as libc,
 * without the process-local minix_get_user_sp() entry points. */
#define MINIX_BOOT_STACK_ONLY 1
#include "../../../lib/libc/sys/stack_utils.c"
