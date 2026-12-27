#ifndef MINIX_VM_AMD64_PT_STORAGE_H
#define MINIX_VM_AMD64_PT_STORAGE_H
#include <minix/type.h>
#include "pt64_core.h"

/* The initial kernel-owned root exposes its physical identity only.
 * Never feed it into an inactive tree editor or arena release.
 */
enum pt64_vm_state { PT64_VM_EMPTY, PT64_VM_INACTIVE, PT64_VM_SEALED,
    PT64_VM_KERNEL_OWNED };
typedef struct {
    struct vm_pt64 pt_tree;
    vir_bytes pt_virtop;
    enum pt64_vm_state state;
} pt_t;
#endif
