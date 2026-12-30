#ifndef _MINIX_NATIVE_VM_RS_PRIV_H
#define _MINIX_NATIVE_VM_RS_PRIV_H

#include <stdint.h>

/* Versioned native IPC request for the existing VM_RS_SET_PRIV operation.
 * The current complete call mask fits inside both native IPC envelopes.
 * The request contains no remote virtual address and grants no copy access.
 * The VM must still authenticate the RS sender and apply its existing ACL
 * and endpoint checks; these helpers only describe the wire encoding. */
#define MINIX_NATIVE_VM_RS_PRIV_VERSION 1u
#define MINIX_NATIVE_VM_RS_MASK_WORDS 2u

typedef struct {
    uint32_t version;
    int32_t target;
    uint32_t system_process;
    uint32_t mask_present;
    uint32_t mask[MINIX_NATIVE_VM_RS_MASK_WORDS];
    uint8_t reserved[32];
} mess_native_vm_rs_priv;

static inline int
minix_native_vm_rs_priv_pack(mess_native_vm_rs_priv *wire, int32_t target,
    const uint32_t *mask, unsigned system_process)
{
    if (!wire || system_process>1u || (system_process && !mask))
        return 0;
    /* Initialize every member explicitly for the in-tree Clang 3.6. */
    *wire=(mess_native_vm_rs_priv){
        .version=MINIX_NATIVE_VM_RS_PRIV_VERSION,
        .target=target,
        .system_process=system_process,
        .mask_present=mask!=0,
        .mask={0},
        .reserved={0}
    };
    if (mask) {
        for (unsigned i=0;i<MINIX_NATIVE_VM_RS_MASK_WORDS;i++)
            wire->mask[i]=mask[i];
    }
    return 1;
}

static inline int
minix_native_vm_rs_priv_valid(const mess_native_vm_rs_priv *wire)
{
    if (!wire || wire->version!=MINIX_NATIVE_VM_RS_PRIV_VERSION ||
        wire->system_process>1u || wire->mask_present>1u ||
        (wire->system_process && !wire->mask_present))
        return 0;
    if (!wire->mask_present) {
        for (unsigned i=0;i<MINIX_NATIVE_VM_RS_MASK_WORDS;i++)
            if (wire->mask[i]) return 0;
    }
    for (unsigned i=0;i<sizeof(wire->reserved);i++)
        if (wire->reserved[i]) return 0;
    return 1;
}

#endif
