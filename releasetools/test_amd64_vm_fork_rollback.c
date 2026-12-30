/* Actual VM do_fork bookkeeping with ordinary allocation-failure boundaries.
 * No live process, memory mapping, kernel call, or authorization is modeled
 * as successful by this fixture. */
#define _MAIN 1
#include <minix/com.h>
#include <minix/syslib.h>
#include <minix/sysutil.h>
#include <errno.h>
#include "glo.h"
#include "proto.h"
#include <stdio.h>
#include <string.h>

#define PARENT_SLOT 20
#define CHILD_SLOT 21
static struct vmproc *parent, *child;
static struct boot_image boot;
static int scenario, root_calls, map_calls, free_calls, native_calls;

#define EXPECT(expr) do { if (!(expr)) { \
    printf("VM fork rollback failed at line %d\n", __LINE__); \
    __builtin_trap(); \
} } while (0)

void panic(const char *fmt, ...)
{ (void)fmt; puts("Unexpected VM fork panic"); __builtin_trap(); }
void __assert13(const char *file, int line, const char *func, const char *expr)
{ (void)file; (void)line; (void)func; (void)expr; __builtin_trap(); }

int vm_isokendpt(endpoint_t ep, int *proc)
{
    EXPECT(parent->vm_endpoint == ep);
    *proc = parent->vm_slot;
    return OK;
}

static void check_staged(void)
{
    EXPECT(child->vm_endpoint == NONE && child->vm_flags == VMF_INUSE);
    EXPECT(child->vm_slot == CHILD_SLOT && child->vm_boot == NULL);
    EXPECT(!child->vm_total && !child->vm_total_max);
    EXPECT(!child->vm_minor_page_fault && !child->vm_major_page_fault);
    EXPECT(!child->vm_regions_avl.root);
}
int pt_new(pt_t *pt)
{
    ++root_calls;
    EXPECT(pt == &child->vm_pt && pt->state == PT64_VM_EMPTY);
    check_staged();
    if (scenario == 0) return ENOMEM;
    pt->state = PT64_VM_INACTIVE; /* model solely of unpublished reservation */
    return OK;
}
int map_proc_copy(struct vmproc *dst, struct vmproc *src)
{
    ++map_calls;
    EXPECT(dst == child && src == parent && scenario == 1);
    EXPECT(dst->vm_pt.state == PT64_VM_INACTIVE);
    check_staged();
    return ENOMEM; /* actual copy routine already rolls back regions */
}
void pt_free(pt_t *pt)
{
    ++free_calls;
    EXPECT(pt == &child->vm_pt && pt->state == PT64_VM_INACTIVE);
    memset(pt, 0, sizeof(*pt));
}
int pt_commit_boot_fork(struct vmproc *p, struct vmproc *c)
{
    ++native_calls;
    EXPECT((scenario == 2 || scenario == 4) && p == parent && c == child);
    EXPECT(p->vm_pt.state == PT64_VM_SEALED && c->vm_pt.state == PT64_VM_EMPTY);
    check_staged();
    return ENOMEM;
}
/* A failed ordinary preparation must not reach any kernel publication. */
void acl_fork(struct vmproc *vmp) { (void)vmp; __builtin_trap(); }
int sys_fork(endpoint_t ep, endpoint_t slot, endpoint_t *new_ep,
    u32_t flags, vir_bytes *addr)
{ (void)ep; (void)slot; (void)new_ep; (void)flags; (void)addr; __builtin_trap(); }
int pt_bind(pt_t *pt, struct vmproc *vmp)
{ (void)pt; (void)vmp; __builtin_trap(); }
int handle_memory_once(struct vmproc *vmp, vir_bytes va, vir_bytes len, int w)
{ (void)vmp; (void)va; (void)len; (void)w; __builtin_trap(); }

static void exercise(int which)
{
    struct vmproc saved, source;
    message m = {0};
    scenario = which;
    parent = &vmproc[which >= 5 ? RS_PROC_NR : (which == 2 ? INIT_PROC_NR : PARENT_SLOT)];
    child = &vmproc[CHILD_SLOT];
    memset(parent, 0, sizeof(*parent));
    parent->vm_slot = (int)(parent - vmproc);
    parent->vm_endpoint = parent->vm_slot;
    parent->vm_flags = VMF_INUSE;
    parent->vm_pt.state = (which == 2 || which == 4 || which == 5) ? PT64_VM_SEALED :
        (which == 6 ? PT64_VM_KERNEL_OWNED : PT64_VM_INACTIVE);
    parent->vm_boot = which == 4 ? NULL : &boot;
    parent->vm_total = 8192;
    parent->vm_total_max = 16384;
    parent->vm_minor_page_fault = 15;
    parent->vm_major_page_fault = 9;
    child->vm_slot = CHILD_SLOT;
    child->vm_pt.state = which == 3 ? PT64_VM_INACTIVE : PT64_VM_EMPTY;
    saved = *child;
    source = *parent;
    m.VMF_ENDPOINT = parent->vm_endpoint;
    m.VMF_SLOTNO = CHILD_SLOT;
    m.VMF_CHILD_ENDPOINT = NONE;
    EXPECT(do_fork(&m) == (which >= 5 ? ENOTSUP : ENOMEM));
    EXPECT(m.VMF_CHILD_ENDPOINT == NONE);
    EXPECT(!memcmp(child, &saved, sizeof(saved)));
    EXPECT(!memcmp(parent, &source, sizeof(source)));
}

int main(void)
{
    int i, j;
    for (i=0;i<8;i++)
        for (j=0;j<7;j++)
            exercise(j);
    EXPECT(root_calls==16 && map_calls==8 && free_calls==8 && native_calls==16);
    puts("PASS: actual VM fork restores unpublished slot after allocation failures (56 cases including the existing RS refusal and sealed user parent)");
    return 0;
}
