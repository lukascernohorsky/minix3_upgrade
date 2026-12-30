/* SPDX-License-Identifier: BSD-2-Clause
 * Test-harness-only bounded sampling of repeated diagnostic signatures.
 * Keep the first occurrence and powers of two, plus explicit overflow.
 * This never changes any kernel or server result, permission or gate.
 */
#ifndef RUNCOM_DIAG_H
#define RUNCOM_DIAG_H
#include <stdint.h>

enum { RUNCOM_DIAG_CAPACITY = 128 };
struct runcom_diag_entry {
    const char *kind;  /* stable, internal diagnostic label */
    int32_t endpoint, op, status;
    uint32_t count;
};
struct runcom_diag_state {
    struct runcom_diag_entry entries[RUNCOM_DIAG_CAPACITY];
    unsigned used;
    uint32_t overflow;
};
struct runcom_diag_sample {
    uint32_t count;
    int emit, overflow;
};
/* The freestanding test kernel has no strcmp provider. Compare only
 * stable internal labels, without adding a libc implementation. */
static inline int
runcom_diag_label_equal(const char *a, const char *b)
{
    while (*a && *a==*b) { ++a; ++b; }
    return *a==*b;
}

static inline struct runcom_diag_sample
runcom_diag_tick(uint32_t *count, int overflow)
{
    if (*count == UINT32_MAX)
        return (struct runcom_diag_sample){*count, 0, overflow};
    ++*count;
    return (struct runcom_diag_sample){*count,
        ((*count & (*count - 1)) == 0), overflow};
}

static inline struct runcom_diag_sample
runcom_diag_observe(struct runcom_diag_state *state, const char *kind,
    int32_t endpoint, int32_t op, int32_t status)
{
    for (unsigned i=0; i<state->used; ++i) {
        struct runcom_diag_entry *e=&state->entries[i];
        if (e->endpoint==endpoint && e->op==op && e->status==status &&
            runcom_diag_label_equal(e->kind,kind))
            return runcom_diag_tick(&e->count,0);
    }
    if (state->used == RUNCOM_DIAG_CAPACITY)
        return runcom_diag_tick(&state->overflow,1);
    struct runcom_diag_entry *e=&state->entries[state->used++];
    *e=(struct runcom_diag_entry){kind,endpoint,op,status,0};
    return runcom_diag_tick(&e->count,0);
}
/* A pending ordinary filesystem call is associated with its full process
 * endpoint, not merely a reusable process slot. Nothing here participates
 * in syscall dispatch, validation, or the result returned to the caller. */
struct runcom_fs_pending {
    int32_t endpoint, op;
    int valid;
};
static inline void
runcom_fs_requested(struct runcom_fs_pending *p, int32_t endpoint,
    int32_t op, int selected)
{
    *p=(struct runcom_fs_pending){endpoint,op,selected!=0};
}
static inline int
runcom_fs_replied(struct runcom_fs_pending *p, int32_t endpoint, int32_t *op)
{
    if (!p->valid || p->endpoint!=endpoint) return 0;
    *op=p->op;
    p->valid=0;
    return 1;
}
static inline int
runcom_getty_endpoint_match(int entered, int32_t recorded, int32_t observed)
{
    return entered && recorded==observed;
}
#endif
