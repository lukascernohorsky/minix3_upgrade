#ifndef MINIX_AMD64_NATIVE_BOOT_VM_H
#define MINIX_AMD64_NATIVE_BOOT_VM_H
#include "native_vm_root.h"
#include "pt64_vm_boot_image.h"
#include "pt64_vm_arena.h"

#define AMD64_BOOT_VM_TABLE_LIMIT 4096u
#define AMD64_BOOT_VM_STACK_BYTES (64u*1024u)
enum amd64_boot_vm_state { AMD64_BOOT_VM_NEW, AMD64_BOOT_VM_RESERVED,
    AMD64_BOOT_VM_READY, AMD64_BOOT_VM_FAILED };
/* Trusted entry supplies stable, disjoint kernel-owned workspace outside
 * the reservation, module aliases, and live bootstrap table pages. */
struct amd64_boot_vm_workspace {
    struct pt64_vm_arena arena;
    struct libexec_native_image_plan plan;
    struct pt64_vm_boot_page pages[PT64_VM_BOOT_MAX_PAGES];
    struct amd64_kernel_root_span manifest[AMD64_ROOT_MAX_SPANS];
    unsigned char table_used[AMD64_BOOT_VM_TABLE_LIMIT];
    unsigned char seen[AMD64_ROOT_MAX_TABLES];
    _Alignas(16) char header[4096], stack[4096];
};
struct amd64_boot_vm {
    struct amd64_kernel_root current;
    uint64_t base;
    unsigned char *alias;
    size_t table_pages, payload_pages;
    phys_bytes module_phys;
    size_t module_bytes;
    const unsigned char *module_alias;
    const struct amd64_kernel_root_span *supervisor;
    size_t supervisor_count;
    struct amd64_boot_vm_workspace *work;
    enum amd64_boot_vm_state state;
    size_t next_payload;
    phys_bytes writable;
    struct amd64_kernel_public_page public_page;
};
/* Kernel-only entry contract, not supplied by a VM message. Current root
 * and its kernel-private table alias must be live, all inputs trusted
 * and serialized. Once reserved, failure retains the complete extent;
 * never return partially retired aliases/pages to the free map. */
/* Serialized early UP only, IF clear. Restore with enter=0 before walks. */
void amd64_native_kcall(void);
void amd64_native_ipc(void);
struct stackframe_s;
struct proc *amd64_boot_pick(void);
struct stackframe_s *amd64_boot_resume(void);
_Noreturn void amd64_boot_enter(void);
struct stackframe_s *amd64_boot_dispatch_kcall(struct stackframe_s *, int);
struct amd64_native_fault_frame;
struct stackframe_s *amd64_boot_dispatch_pagefault(const struct amd64_native_fault_frame *);
int amd64_boot_complete_pagefault(struct proc *, int);
int amd64_boot_fault_allows_private_map(struct proc *, uint64_t, int);
int amd64_boot_fault_allows_cache_map(struct proc *, uint64_t);
int amd64_boot_fault_allows_cache_cow(struct proc *, uint64_t);
int amd64_boot_cache_cow_transfer(struct proc *, uint64_t, void *, int);
void amd64_boot_forget_pagefault(struct proc *);
int amd64_boot_service_page(uint64_t);
int amd64_boot_vm_phys_memset(struct proc *, phys_bytes, int, phys_bytes);
int amd64_boot_vm_self_owned_page(struct proc *, vir_bytes);
void amd64_randomness_sample(struct k_randomness *, int, uint64_t);
int amd64_boot_bind_service(struct proc *, const struct pt64_boot_bind *);
void amd64_boot_fork_reset(void);
int amd64_boot_fork_authorized(struct proc *, int);
int amd64_boot_fork_record(struct proc *, vir_bytes, struct proc *, vir_bytes);
int amd64_boot_commit_fork(struct proc *, const struct pt64_fork_bind *,
    endpoint_t *, vir_bytes *);
int amd64_boot_service_ready(struct proc *);
void amd64_boot_exec_reset(void);
int amd64_boot_exec_authorized(struct proc *, int);
int amd64_boot_exec_detach(struct proc *, vir_bytes, phys_bytes);
int amd64_boot_commit_exec(struct proc *, const struct pt64_exec_bind *);
int amd64_boot_exec_ready(struct proc *, vir_bytes, vir_bytes, vir_bytes);
void amd64_boot_exec_finish(struct proc *);
int amd64_boot_exec_receipt(endpoint_t, const struct pt64_exec_retirement_receipt_request *);
int amd64_boot_exit_receipt(endpoint_t, const struct pt64_exit_retirement_request *);
int amd64_boot_service_anon_map(struct proc *, uint64_t, uint64_t, int, int);
int amd64_boot_user_anon_map(struct proc *, uint64_t, uint64_t, int, int);
int amd64_boot_user_cache_map(struct proc *, uint64_t, uint64_t, int);
int amd64_boot_mfs_cache_pin(struct proc *, uint64_t, uint64_t);
int amd64_boot_mfs_cache_unpin(struct proc *, uint64_t);
int amd64_boot_mfs_cache_map(struct proc *, uint64_t, uint64_t, int);
int amd64_boot_mfs_cache_reattach(struct proc *, uint64_t, uint64_t, int);
int amd64_boot_user_cache_cow(struct proc *, uint64_t, uint64_t, uint64_t);
int amd64_boot_switch_service(struct proc *, int);
int amd64_boot_switch_copy(struct proc *, int);
int amd64_boot_kernel_active(void);
int amd64_boot_root_ready(struct proc *);
int amd64_boot_copy_ready(struct proc *);
int amd64_pit_calibrate_tsc(uint64_t *);
void amd64_native_charge_cycles(struct proc *, uint64_t);
void amd64_native_save_context(struct proc *);
int amd64_native_fpu_valid(const union fpu_state_u *);
int amd64_boot_context_copy(struct proc *, struct proc *, vir_bytes, void *, size_t, int);
int amd64_boot_context_mapping(struct proc *, vir_bytes, int);
void amd64_native_restore_context(struct proc *);
struct stackframe_s *amd64_boot_dispatch_irq0(struct stackframe_s *);
struct stackframe_s *amd64_boot_dispatch_irq(struct stackframe_s *, int);
void amd64_boot_requeue_preempted(struct proc *);
int amd64_kernel_boot_switch_vm(int enter);
int amd64_kernel_boot_vm_configure(struct amd64_boot_vm *);
struct kinfo;
int amd64_kernel_boot_load_vm(struct amd64_boot_vm *, struct kinfo *,
    const struct boot_image *, struct proc *);
#endif
