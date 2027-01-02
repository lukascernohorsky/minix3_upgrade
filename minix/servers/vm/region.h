
#ifndef _REGION_H
#define _REGION_H 1

#include <minix/callnr.h>
#include <minix/com.h>
#include <minix/config.h>
#include <minix/const.h>
#include <minix/ds.h>
#include <minix/endpoint.h>
#include <minix/minlib.h>
#include <minix/type.h>
#include <minix/ipc.h>
#include <minix/sysutil.h>
#include <minix/syslib.h>
#include <minix/const.h>

#include "phys_region.h"
#include "memtype.h"
#include "vm.h"
#include "fdref.h"

struct phys_block {
#if SANITYCHECKS
	u32_t			seencount;
#endif
	phys_bytes		phys;	/* physical memory */

	/* first in list of phys_regions that reference this block */
	struct phys_region	*firstregion;	
	u32_t			refcount;	/* Mapping refs + one cache owner */
	u8_t			flags;
};

#define PBF_INCACHE		0x01
#define PBF_NATIVE_CACHE	0x02 /* independent native kernel cache pin */

/* Cache membership owns precisely one reference, separate from the
 * mapping list. Verify the count without modifying the observation. */
static inline int pb_mapping_refs_match(const struct phys_block *pb,
    u32_t mappings)
{
    u32_t cache = !!(pb->flags & PBF_INCACHE);
    return pb->refcount >= cache && pb->refcount - cache == mappings;
}

static inline int pb_cache_only(const struct phys_block *pb)
{
    return (pb->flags & PBF_INCACHE) && !pb->firstregion &&
        pb_mapping_refs_match(pb, 0);
}

static inline int pb_exclusive_mapping(const struct phys_region *pr)
{
    return pr && pr->ph && !(pr->ph->flags & PBF_INCACHE) &&
        pr->ph->firstregion == pr && !pr->next_ph_list &&
        pb_mapping_refs_match(pr->ph, 1);
}

typedef struct vir_region {
	vir_bytes	vaddr;	/* virtual address, offset from pagetable */
	vir_bytes	length;	/* length in bytes */
	struct phys_region	**physblocks;
	u16_t		flags;
	struct vmproc *parent;	/* Process that owns this vir_region. */
	mem_type_t	*def_memtype; /* Default instantiated memory type. */
	int		remaps;
	u32_t		id;     /* nonzero, never reused while VM is running */

	union {
		phys_bytes phys;	/* VR_DIRECT */
		struct {
			endpoint_t ep;
			vir_bytes vaddr;
			u32_t id;
		} shared;
		struct phys_block *pb_cache;
		struct {
			int	inited;
			struct fdref	*fdref;
			u64_t	offset;
			u16_t	clearend;
			u8_t	shared; /* read-only shared file mapping */
		} file;
	} param;

	/* AVL fields */
	struct vir_region *lower, *higher;
	int		factor;
} region_t;

/* Mapping flags: */
#define VR_WRITABLE	0x001	/* Process may write here. */
#define VR_PHYS64K	0x004	/* Physical memory must be 64k aligned. */
#define VR_LOWER16MB	0x008
#define VR_LOWER1MB	0x010
#define VR_SHARED	0x040
#define VR_UNINITIALIZED 0x080	/* Do not clear after allocation  */

/* Mapping type: */
#define VR_ANON		0x100	/* Memory to be cleared and allocated */
#define VR_DIRECT	0x200	/* Mapped, but not managed by VM */
#define VR_PREALLOC_MAP	0x400   /* Preallocated map. */
#if defined(__x86_64__) && defined(__LP64__)
#define VR_BOOT_GUARD 0x800 /* Reserved, deliberately never mapped. */
#define VR_BOOT_PINNED 0x1000 /* Metadata for a separately owned boot image. */
#define VR_BOOT_EXEC 0x2000 /* Native executable, never writable. */
#define VR_BOOT_FORK_ANON 0x4000 /* Staged anonymous clone; construction tree owns until transfer. */

/* Internal read-only metadata observation, never an owned physical frame
 * or kernel admission request. A hole retains the file identity only.
 * References are valid only within the serialized observation; do not
 * retain them across callbacks or include them in IPC. */
enum vm_native_borrowed_kind {
    VM_NATIVE_BORROWED_HOLE,
    VM_NATIVE_BORROWED_RESIDENT
};
struct vm_native_borrowed_file_ref {
    vir_bytes va;
    u64_t file_offset;
    const struct fdref *file;
    const struct phys_block *block;
    enum vm_native_borrowed_kind kind;
};
/* Scalar inventory for an ordinary predecessor. No metadata pointers survive
 * the observation; neither an entry nor a matching inventory is a receipt
 * for kernel retirement. */
enum vm_native_predecessor_kind {
    VM_NATIVE_PREDECESSOR_PINNED,
    VM_NATIVE_PREDECESSOR_ANON,
    VM_NATIVE_PREDECESSOR_PRIVATE_COW,
    VM_NATIVE_PREDECESSOR_BORROWED,
    VM_NATIVE_PREDECESSOR_FILE_HOLE
};
struct vm_native_predecessor_page {
    vir_bytes va;
    phys_bytes phys;
    u64_t dev, ino, file_offset;
    unsigned prot;
    enum vm_native_predecessor_kind kind;
};
#endif

/* map_page_region_flags */
#define MF_PREALLOC    0x01

#endif

