#ifndef MINIX_VM_AMD64_BOOT_IMAGE_H
#define MINIX_VM_AMD64_BOOT_IMAGE_H
#include "pt64_vm_range.h"
#include <libexec.h>
#include <minix/com.h>

/* Eager native boot-image construction for an externally serialized,
 * inactive tree. These payload allocator callbacks are independent of
 * the page-table allocator. A successful alloc owns a new unique frame
 * and its temporary supervisor RW/NX mapping (not a user mapping). end_write
 * must remove that temporary mapping before any leaf is made executable.
 * On failure it returns an error and retains the writable alias/frame;
 * the caller must quarantine it. Never release or map that frame.
 * release relinquishes a frame only after its leaf has been detached.
 * Neither allocator may return an owned page of the other allocator;
 * callbacks may not modify the target tree or its inputs/workspace.
 * read supplies exact file bytes from the same immutable boot module.
 */
struct pt64_vm_boot_ops {
    int (*alloc)(void *, phys_bytes *, unsigned char **);
    int (*end_write)(void *, phys_bytes, unsigned char *);
    void (*release)(void *, phys_bytes);
    int (*read)(void *, off_t, unsigned char *, size_t);
};
struct pt64_vm_boot_page {
    vir_bytes va;
    phys_bytes phys;
    unsigned prot;
};
struct pt64_vm_boot_image {
    vir_bytes pc, load_base, stack_low, stack_high;
    size_t page_count;
};
/* Caller-owned disjoint scratch arrays; bounded eager initial image, not
 * a demand-paging policy. Existing supervisor mappings are preserved.
 * On success records describe owned mapped frames including zeroed stack.
 * The image result is unchanged on failure; scratch has no meaning.
 * The trusted allocator contract guarantees rollback; if the mapping
 * invariant is broken EFAULT requires discarding the whole inactive tree.
 * No CR3 binding, actual process publication, or active memory changes.
 */
#define PT64_VM_BOOT_MAX_PAGES 16384u
int pt64_vm_load_boot_image(pt_t *, const struct exec_info *,
    const struct pt64_vm_boot_ops *, void *,
    struct libexec_native_image_plan *, struct pt64_vm_boot_page *, size_t,
    struct pt64_vm_boot_image *);
struct pt64_vm_boot_service {
    struct pt64_vm_boot_image image;
    vir_bytes sp, ps_strings;
};
/* A boot-only private RW/NX reserve following actual ELF data. The
 * kernel receives these real pages through the ordinary boot snapshot.
 * Logical brk may move inside the reserve, but never maps an active root. */
struct pt64_vm_boot_heap {
    vir_bytes floor, limit;
};
/* Static service start frame with the same ABI as libc execve. Caller
 * supplies disjoint, aligned scratch and trusted NULL-terminated vectors.
 * Stack bytes are copied into owned frames before their RW/NX leaves
 * exist. No publication or process activation; unchanged result on error. */
int pt64_vm_load_boot_service(pt_t *, const struct exec_info *,
    const struct pt64_vm_boot_ops *, void *,
    struct libexec_native_image_plan *, struct pt64_vm_boot_page *, size_t,
    char * const *, char * const *, char *, size_t,
    struct pt64_vm_boot_service *);
/* Static exec: copied user frame checked before allocating any pages.
 * No changes to the old process and no writable+executable mappings. */
int pt64_vm_load_exec_image(pt_t *, const struct exec_info *,
    const struct pt64_vm_boot_ops *, void *, struct libexec_native_image_plan *,
    struct pt64_vm_boot_page *, size_t, const char *, size_t, vir_bytes,
    struct pt64_vm_boot_service *);
int pt64_vm_load_exec_image_heap(pt_t *, const struct exec_info *,
    const struct pt64_vm_boot_ops *, void *, struct libexec_native_image_plan *,
    struct pt64_vm_boot_page *, size_t, const char *, size_t, vir_bytes,
    struct pt64_vm_boot_service *, size_t, struct pt64_vm_boot_heap *);
/* Load a trusted kernel boot_image using bounded physical-source reads.
 * This is the production adapter for the native inactive VM loader, not
 * a root-binding or process-activation interface. The supplied physical
 * reader copies only the immutable boot module, and the payload allocator
 * must retain the existing temporary-alias ownership contract. Header and
 * stack scratch are independent, aligned caller-owned storage. */
struct pt64_vm_boot_module_ops {
    int (*alloc)(void *, phys_bytes *, unsigned char **);
    int (*end_write)(void *, phys_bytes, unsigned char *);
    void (*release)(void *, phys_bytes);
    int (*read_phys)(void *, phys_bytes, unsigned char *, size_t);
};
int pt64_vm_load_boot_module(pt_t *, const struct boot_image *,
    vir_bytes, vir_bytes, const struct pt64_vm_boot_module_ops *, void *,
    char *, size_t, struct libexec_native_image_plan *,
    struct pt64_vm_boot_page *, size_t, char *, size_t,
    struct pt64_vm_boot_service *);
int pt64_vm_load_boot_module_heap(pt_t *, const struct boot_image *,
    vir_bytes, vir_bytes, const struct pt64_vm_boot_module_ops *, void *,
    char *, size_t, struct libexec_native_image_plan *,
    struct pt64_vm_boot_page *, size_t, char *, size_t,
    struct pt64_vm_boot_service *, size_t, struct pt64_vm_boot_heap *);
/* Serialized bootstrap only. No user pointer or table alias in the request. */
#define PT64_BOOT_BIND_PAGES 1024u
/* The bounded, eagerly mapped initial user stack is not the maximum
 * copied argc/argv/envp frame. Keep the existing frame and grant limits. */
#define PT64_NATIVE_EXEC_STACK_BYTES MINIX_NATIVE_EXEC_RUNTIME_STACK
/* Ordinary static programs such as gzip need more than the original
 * 256 KiB eager reserve (about 399 KiB before allocator overhead).
 * Retain the per-image page bound and separate unmapped stack guard. */
#define PT64_NATIVE_EXEC_HEAP_BYTES (512UL*1024UL)
/* INIT uses libc timezone conversion, whose tzload frame alone exceeds
 * 64 KiB. Reserve a bounded initial RW/NX stack with an unmapped guard. */
#define PT64_NATIVE_INIT_STACK_BYTES 262144u
/* MEMORY embeds the MFS root and still needs its own heap and stack. */
#define PT64_SERVICE_BIND_PAGES 2304u
#define PT64_SERVICE_HEAP_PAGES 64u
struct pt64_boot_bind {
    struct pt64_vm_boot_service service;
    /* End of the actual enrolled service heap, page aligned. The
     * kernel validates the empty bounded extension before admission. */
    vir_bytes service_heap_limit;
    struct pt64_vm_boot_page pages[PT64_SERVICE_BIND_PAGES];
};
struct pt64_exec_bind {
    struct pt64_vm_boot_service service;
    struct pt64_vm_boot_page pages[PT64_BOOT_BIND_PAGES];
    /* Scalar identity and independently enumerated old user leaves.
     * Kernel compares the exact root, leaves and roles before replacement. */
    phys_bytes previous_root;
    uint64_t transaction;
    uint32_t previous_count;
    struct pt64_vm_boot_page previous[PT64_BOOT_BIND_PAGES];
    unsigned char previous_role[PT64_BOOT_BIND_PAGES];
};
enum pt64_exec_previous_role {
    PT64_EXEC_PREVIOUS_OWNED,
    PT64_EXEC_PREVIOUS_BORROWED
};
struct pt64_exec_retirement_receipt_request {
    uint64_t transaction;
    phys_bytes old_root,new_root;
    uint32_t resident_count,owned_count,borrowed_count,ack;
};
/* Exact, bounded resident inventory for a completed SYS_CLEAR. Lazy
 * file slots are absent here; borrowed leaves retain their own role. */
struct pt64_exit_retirement_request {
    phys_bytes root;
    uint32_t count,ack;
    struct pt64_vm_boot_page pages[PT64_BOOT_BIND_PAGES];
    unsigned char role[PT64_BOOT_BIND_PAGES];
};
struct pt64_fork_bind {
    int child_slot;
    uint32_t count;
    struct pt64_vm_boot_page pages[PT64_BOOT_BIND_PAGES];
};
#endif
