#ifndef MINIX_VM_AMD64_PT_STORAGE_H
#define MINIX_VM_AMD64_PT_STORAGE_H
#include <minix/type.h>
#include "pt64_core.h"

/* Inactive native four-level root; no implicit legacy table alias.
 * The missing native backend must implement lifecycle and activation.
 */
enum pt64_vm_state { PT64_VM_EMPTY, PT64_VM_INACTIVE, PT64_VM_SEALED };
typedef struct {
    struct vm_pt64 pt_tree;
    vir_bytes pt_virtop;
    enum pt64_vm_state state;
} pt_t;
#endif
