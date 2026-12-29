/* SPDX-License-Identifier: BSD-2-Clause
 * Exact buffer range for a native ordinary directory listing. The caller
 * still performs the existing common endpoint, operation, grant and
 * access checks before a copy may occur; this helper does not grant access.
 */
#ifndef NATIVE_DIRECTORY_IO_H
#define NATIVE_DIRECTORY_IO_H
#include <stddef.h>
#include <stdint.h>
static inline int
amd64_directory_io_range(uintptr_t base, size_t length, uintptr_t start,
    size_t grant_len, uintptr_t offset, size_t bytes)
{
    return base!=0 && length!=0 && start==base && grant_len==length &&
        offset<=grant_len && bytes<=grant_len-offset;
}
#endif
