#ifndef MINIX_VM_PT64_CORE_H
#define MINIX_VM_PT64_CORE_H
#include <stdint.h>
#include <stddef.h>

/* AMD64 VM four-level, 4 KiB page-table construction core.
 * The caller owns the allocator, root and all table pages. The tree
 * MUST be inactive and externally serialized: this module does not
 * switch CR3, invalidate TLBs, or synchronize active CPUs. A later
 * Caller must establish EFER.NXE and normal four-level paging before activation.
 * VM backend must enforce that lifecycle before using these operations.
 * No 32-bit physical/virtual address narrowing, huge pages or LA57.
 */
#define VM_PT64_PAGE_SIZE UINT64_C(4096)
#define VM_PT64_ENTRIES 512u
#define VM_PT64_PTE_P UINT64_C(0x001)
#define VM_PT64_PTE_W UINT64_C(0x002)
#define VM_PT64_PTE_U UINT64_C(0x004)
#define VM_PT64_PTE_PWT UINT64_C(0x008)
#define VM_PT64_PTE_PCD UINT64_C(0x010)
#define VM_PT64_PTE_A UINT64_C(0x020)
#define VM_PT64_PTE_D UINT64_C(0x040)
#define VM_PT64_PTE_G UINT64_C(0x100)
#define VM_PT64_PTE_NX (UINT64_C(1) << 63)

enum vm_pt64_prot {
    VM_PT64_WRITE = 1u,
    VM_PT64_EXEC = 2u,
    VM_PT64_USER = 4u,
    VM_PT64_GLOBAL = 8u,
    VM_PT64_NOCACHE = 16u,
    VM_PT64_WRITETHROUGH = 32u
};
enum vm_pt64_status {
    VM_PT64_OK = 0,
    VM_PT64_INVALID,
    VM_PT64_NOMEM,
    VM_PT64_EXISTS,
    VM_PT64_MISSING,
    VM_PT64_CORRUPT,
    VM_PT64_PROTECTION
};

struct vm_pt64_page {
    uint64_t phys;
    uint64_t *words;
};
/* alloc returns zero only for a newly owned, unique page; resolve accepts
 * only the allocator's owned TABLE frames (not mapped payload frames).
 * release relinquishes a detached owned table. Allocator failure leaves
 * its output and ownership unchanged. No callback may mutate the tree. The allocator must never return a payload frame.
 */
struct vm_pt64_ops {
    int (*alloc)(void *, struct vm_pt64_page *);
    uint64_t *(*resolve)(void *, uint64_t);
    void (*release)(void *, const struct vm_pt64_page *);
};
struct vm_pt64 {
    struct vm_pt64_page root;
    struct vm_pt64_ops ops;
    void *opaque;
    uint64_t frame_mask;
    uint64_t reserved_base, reserved_end;
};
struct vm_pt64_mapping {
    uint64_t phys;
    unsigned prot;
};
_Static_assert(VM_PT64_ENTRIES * sizeof(uint64_t) == VM_PT64_PAGE_SIZE,
    "one AMD64 table per page");

/* Bind an already owned, empty root; invalid initialization changes no
 * state. Physical width is from CPUID (13..52; no encryption bits). */
enum vm_pt64_status vm_pt64_init(struct vm_pt64 *, struct vm_pt64_page,
    unsigned phys_bits, const struct vm_pt64_ops *, void *);
/* Addresses are canonical/aligned; explicit W^X and no user global page.
 * User leaves are lower-half only. Owned table frames cannot be payload
 * mappings; the caller must authorize/retain the non-table data frames.
 * Map never replaces; protect never changes a frame; unmap drops empty
 * intermediate tables only after detaching them. On failure the tree
 * and caller's output are unchanged. A successful map does not allocate
 * or release the mapped data frame itself. */
enum vm_pt64_status vm_pt64_map(struct vm_pt64 *, uint64_t va,
    uint64_t phys, unsigned prot);
enum vm_pt64_status vm_pt64_lookup(const struct vm_pt64 *, uint64_t va,
    struct vm_pt64_mapping *);
enum vm_pt64_status vm_pt64_protect(struct vm_pt64 *, uint64_t va, unsigned prot);
enum vm_pt64_status vm_pt64_unmap(struct vm_pt64 *, uint64_t va,
    struct vm_pt64_mapping *);

/* Scratch storage for an inactive, serialized mapping transaction. A
 * caller owns and supplies disjoint arrays (not table/payload frames):
 * at least four undo records and three table-page records per leaf.
 * Neither array has meaningful contents after return. No allocator call
 * may return one of the payload frames in the entire requested range.
 */
struct vm_pt64_undo {
    uint64_t *slot;
    uint64_t before;
};
struct vm_pt64_workspace {
    struct vm_pt64_undo *undo;
    size_t undo_capacity;
    struct vm_pt64_page *allocated;
    size_t allocated_capacity;
};
#define VM_PT64_UNDO_PER_PAGE 4u
#define VM_PT64_ALLOC_PER_PAGE 3u

/* Contiguous range operations. Pages must be nonzero, aligned, and
 * remain in the same canonical half. Map is insert-only unless replace
 * is one, in which case existing leaves are replaced and missing leaves
 * are inserted. On failure every pre-existing table word and owned-page
 * allocation is restored. Replaced data frames remain caller-owned.
 * For same-frame replacement A/D are retained; otherwise they reset.
 * Insufficient caller workspace returns VM_PT64_NOMEM before mutation.
 */
enum vm_pt64_status vm_pt64_map_range(struct vm_pt64 *, uint64_t va,
    uint64_t phys, size_t pages, unsigned prot, int replace,
    const struct vm_pt64_workspace *);
/* Protect and unmap validate the complete range before changing anything.
 * No table allocation is needed; unmap prunes empty table pages. When
 * allow_missing is one, already absent pages are left absent. Neither
 * operation releases the mapped payload frames. */
enum vm_pt64_status vm_pt64_protect_range(struct vm_pt64 *, uint64_t va,
    size_t pages, unsigned prot);
enum vm_pt64_status vm_pt64_unmap_range(struct vm_pt64 *, uint64_t va,
    size_t pages, int allow_missing);
/* All pages must be present and have all specified logical permissions. */
enum vm_pt64_status vm_pt64_check_range(const struct vm_pt64 *, uint64_t va,
    size_t pages, unsigned required);
/* Prepare or verify table paths only, no leaf mapping; inactive roots only. */
enum vm_pt64_status vm_pt64_reserve_tables(struct vm_pt64 *, uint64_t, uint64_t,
    int, const struct vm_pt64_workspace *);
/* Release only a fully empty, validated inactive hierarchy; keep root. */
enum vm_pt64_status vm_pt64_release_empty_tables(struct vm_pt64 *,
    struct vm_pt64_page *, size_t, size_t);
struct vm_pt64_user_page {
    uint64_t va, phys;
    unsigned prot;
};
/* Count every present user leaf in an inactive owned root. Scratch is
 * caller-owned; the count is published only on complete success. */
enum vm_pt64_status vm_pt64_count_user_pages(const struct vm_pt64 *,
    struct vm_pt64_page *, size_t, size_t, size_t, size_t *);
/* Export sorted private user leaves after complete read-only validation.
 * Output is valid only on success; callers retain payload ownership. */
enum vm_pt64_status vm_pt64_snapshot_user(const struct vm_pt64 *,
    struct vm_pt64_page *, size_t, size_t, struct vm_pt64_user_page *,
    size_t, size_t *);
/* Atomically insert a sorted sparse user manifest into an inactive,
 * disjoint table reservation. Caller retains/authorizes every payload
 * reference. No active address-space operation or refcount transfer. */
enum vm_pt64_status vm_pt64_insert_user_pages(struct vm_pt64 *,
    const struct vm_pt64_user_page *, size_t, const struct vm_pt64_workspace *);
/* As for insertion, with replacement of existing leaves at listed VAs.
 * Unlisted leaves and payload-frame ownership remain unchanged. */
enum vm_pt64_status vm_pt64_replace_user_pages(struct vm_pt64 *,
    const struct vm_pt64_user_page *, size_t, const struct vm_pt64_workspace *);
#endif
