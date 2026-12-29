#ifndef MINIX_AMD64_NATIVE_VM_ROOT_H
#define MINIX_AMD64_NATIVE_VM_ROOT_H
#include <stddef.h>
#include <stdint.h>
#include "native_cr3.h"

struct proc;
int amd64_boot_vm_self_map(struct proc *, uint64_t, uint64_t, int, int);
#define AMD64_ROOT_MAX_TABLES 65536u
#define AMD64_ROOT_MAX_SPANS 64u
/* The firmware handoff stays fixed. Service admission also accommodates
 * a fragmented service with up to 6 MiB of mapped payload and heap, one manifest entry per leaf. */
#define AMD64_ADMISSION_MAX_SPANS (AMD64_ROOT_MAX_SPANS+1536u)
#define AMD64_ROOT_MAX_LEAVES 65536u
enum amd64_root_prot {
    AMD64_ROOT_WRITE = 1u,
    AMD64_ROOT_EXEC = 2u,
    AMD64_ROOT_USER = 4u
};
/* Trusted kernel-owned reservation and its contiguous kernel-private
 * mapping. No VM-private virtual address may be used for words.
 * The caller pins all table frames and excludes CPU/table edits
 * throughout admission and subsequent lifetime. */
struct amd64_kernel_root {
    uint64_t base;
    uint64_t *words;
    size_t pages;
    unsigned physical_bits;
};
struct amd64_kernel_root_span {
    uint64_t va, phys;
    size_t bytes;
    unsigned prot;
};
/* Kernel-owned descriptor derived from the dedicated linker page, never
 * accepted from a VM request. The only permitted physical alias is this
 * page's supervisor RW/NX mapping and one user RO/NX mapping. */
struct amd64_kernel_public_page {
    uint64_t kernel_va, phys, user_va;
};
/* Initial UP service only. Verify every reachable leaf belongs exactly
 * to the complete trusted span manifest, every table is owned and
 * unique, and required supervisor/user RX and RW mappings exist.
 * On success publish inactive process root metadata, leaving both
 * inhibit flags set. Neither activates CR3 nor permits an untrusted
 * VM message to register a physical/virtual address pair. */
int amd64_kernel_admit_root(struct proc *, const struct amd64_kernel_root *,
    const struct amd64_kernel_root_span *, size_t, unsigned char *, size_t);
int amd64_kernel_admit_root_public(struct proc *, const struct amd64_kernel_root *,
    const struct amd64_kernel_root_span *, size_t,
    const struct amd64_kernel_public_page *, unsigned char *, size_t);
int amd64_kernel_validate_root_public(const struct amd64_kernel_root *,
    const struct amd64_kernel_root_span *, size_t,
    const struct amd64_kernel_public_page *, unsigned char *, size_t);
/* Replace a verified, inactive dynamic process root in one metadata
 * transaction. Caller owns both arenas, must inhibit and serialize the
 * process, and retains the old root until it can safely retire it.
 * No activation, privilege change or frame release occurs here. */
int amd64_kernel_replace_root_public(struct proc *,
    const struct amd64_kernel_root *, const struct amd64_kernel_root *,
    const struct amd64_kernel_root_span *, size_t,
    const struct amd64_kernel_public_page *, unsigned char *, size_t);
/* Trusted kernel-only snapshot of a serialized inactive root. User leaves
 * are reported in VA order, never supervisor mappings or table frames.
 * Scratch and output must be stable, disjoint kernel-owned storage. */
struct amd64_kernel_user_leaf {
    uint64_t va, phys;
    unsigned prot;
};
int amd64_kernel_snapshot_user(const struct amd64_kernel_root *,
    unsigned char *, size_t, struct amd64_kernel_user_leaf *, size_t, size_t *);
int amd64_kernel_vm_flush_request(const struct proc *, const struct proc *,
    struct amd64_native_cr3_request *);
/* Initial kernel-only boot alias access. No user/VM pointer accepted.
 * Range validation walks the actual current-root table arena and proves
 * each reserved frame has exactly one supervisor RW/NX alias. */
int amd64_kernel_boot_aliases_check(const struct amd64_kernel_root *,
    uint64_t, uint64_t, size_t, unsigned char *, size_t);
int amd64_kernel_boot_alias_readable(const struct amd64_kernel_root *,
    uint64_t, uint64_t);
int amd64_kernel_boot_supervisor(const struct amd64_kernel_root *,
    uint64_t, uint64_t, unsigned);
int amd64_kernel_boot_alias_retire(const struct amd64_kernel_root *,
    uint64_t, uint64_t);
#endif
