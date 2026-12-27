#ifndef MINIX_VM_AMD64_PT_STORAGE_H
#define MINIX_VM_AMD64_PT_STORAGE_H
#include <minix/type.h>
#include "pt64_core.h"

/* Inactive native four-level root; no implicit legacy table alias.
 * The missing native backend must implement lifecycle and activation.
 */
typedef struct {
    struct vm_pt64 pt_tree;
    vir_bytes pt_virtop;
} pt_t;
#endif
