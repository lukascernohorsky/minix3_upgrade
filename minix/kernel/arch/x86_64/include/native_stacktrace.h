#ifndef MINIX_AMD64_NATIVE_STACKTRACE_H
#define MINIX_AMD64_NATIVE_STACKTRACE_H

#include <stdint.h>
#include <stddef.h>

#define AMD64_TRACE_LIMIT 32

/* End addresses are exclusive. Readers may fail; the walker never
 * dereferences a frame itself or follows an out-of-range link. */
enum amd64_trace_result {
    AMD64_TRACE_END,
    AMD64_TRACE_BOUNDS,
    AMD64_TRACE_UNAVAILABLE,
    AMD64_TRACE_LIMIT_REACHED
};

typedef int (*amd64_trace_read)(void *, uintptr_t, uintptr_t[2]);
typedef void (*amd64_trace_emit)(void *, uintptr_t);

enum amd64_trace_result amd64_trace_frames(uintptr_t, uintptr_t, uintptr_t,
    uintptr_t, uintptr_t, amd64_trace_read, amd64_trace_emit, void *);

int amd64_native_stack_bounds(uintptr_t, uintptr_t *, uintptr_t *);
int amd64_native_boot_stack_bounds(uintptr_t, uintptr_t *, uintptr_t *);

#endif
