/* Function prototypes. */

struct vmproc;
struct stat;
struct memory;
struct vir_region;
struct phys_region;

#include <minix/ipc.h>
#include <minix/endpoint.h>
#include <minix/safecopies.h>
#include <minix/vm.h>
#include <minix/timers.h>
#include <stdio.h>

#include "pt.h"
#include "vm.h"

/* acl.c */
void acl_init(void);
int acl_check(struct vmproc *vmp, int call);
int acl_is_system(const struct vmproc *vmp);
void acl_set(struct vmproc *vmp, bitchunk_t *mask, int sys_proc);
void acl_fork(struct vmproc *vmp);
void acl_clear(struct vmproc *vmp);

/* alloc.c */
void *reservedqueue_new(int, int, int, int);
int reservedqueue_alloc(void *, phys_bytes *, void **);
void reservedqueue_add(void *, void *, phys_bytes);
void alloc_cycle(void);
void mem_sanitycheck(const char *file, int line);
#if defined(__x86_64__)
phys_clicks alloc_vm_self(int pages);
int vm_native_heap_brk(vir_bytes addr);
int vm_native_service_heap_brk(struct vmproc *, vir_bytes);
int vm_native_exec_anon_owner(struct vmproc *);
int vm_native_user_anon_owner(struct vmproc *);
int vm_native_rs_image(struct vmproc *);
#endif
phys_clicks alloc_mem(phys_clicks clicks, u32_t flags);
void memstats(int *nodes, int *pages, int *largest);
void printmemstats(void);
void usedpages_reset(void);
int usedpages_add_f(phys_bytes phys, phys_bytes len, const char *file, int
	line);
void free_mem(phys_clicks base, phys_clicks clicks);
void mem_add_total_pages(int pages);
#define usedpages_add(a, l) usedpages_add_f(a, l, __FILE__, __LINE__)

void mem_init(struct memory *chunks);

/* Internal physical-page ownership registry and allocator backend. */
#include "phys_owner.h"
int vm_phys_device_overlap(uint64_t, uint64_t);
int vm_phys_balloon_hold(phys_clicks, unsigned);
int vm_phys_balloon_release(uint64_t, uint64_t);
int vm_phys_external_hold(uint64_t, uint64_t, int);
int vm_phys_external_online(uint64_t, uint64_t);
int vm_phys_external_offline(uint64_t, uint64_t, int);
int vm_phys_direct_alias(uint64_t, uint64_t);

/* Internal DMA lease allocator: no public VM IPC ABI. */
#include "dma_lease.h"
enum dma_lease_rc vm_dma_lease_acquire(endpoint_t owner, uint32_t bdf,
	uint32_t bytes, struct dma_lease *result);
enum dma_lease_rc vm_dma_lease_quarantine(endpoint_t owner, uint32_t bdf,
	uint32_t token);
void vm_dma_owner_lost(endpoint_t owner);
int vm_dma_has_owner(endpoint_t owner);
int vm_dma_has_any(void);

/* utility.c */
void get_mem_chunks(struct memory *mem_chunks);
int vm_isokendpt(endpoint_t ep, int *proc);
int get_stack_ptr(int proc_nr, vir_bytes *sp);
int do_info(message *);
int swap_proc_slot(struct vmproc *src_vmp, struct vmproc *dst_vmp);
int swap_proc_dyn_data(struct vmproc *src_vmp, struct vmproc *dst_vmp,
    int sys_upd_flags);
int map_proc_dyn_data(struct vmproc *src_vmp, struct vmproc *dst_vmp);
void adjust_proc_refs(void);
int do_getrusage(message *m);

/* exit.c */
void clear_proc(struct vmproc *vmp);
int do_exit(message *msg);
int do_willexit(message *msg);
int do_procctl(message *msg, int transid);
void free_proc(struct vmproc *vmp);

/* fork.c */
int do_fork(message *msg);

/* break.c */
int do_brk(message *msg);
int real_brk(struct vmproc *vmp, vir_bytes v);

/* map_mem.c */
int map_memory(endpoint_t sour, endpoint_t dest, vir_bytes virt_s,
	vir_bytes virt_d, vir_bytes length, int flag);
int unmap_memory(endpoint_t sour, endpoint_t dest, vir_bytes virt_s,
	vir_bytes virt_d, vir_bytes length, int flag);

/* mmap.c */
int do_mmap(message *msg);
int do_munmap(message *msg);
int do_map_phys(message *msg);
int do_unmap_phys(message *msg);
int do_remap(message *m);
int do_get_phys(message *m);
int do_get_refcount(message *m);
int do_vfs_mmap(message *m);

/* pagefaults.c */
void do_pagefaults(message *m);
void do_memory(void);
char *pf_errstr(u32_t err);
int handle_memory_start(struct vmproc *vmp, vir_bytes mem, vir_bytes len,
	int wrflag, endpoint_t caller, endpoint_t requestor, int transid,
	int vfs_avail);
int handle_memory_once(struct vmproc *vmp, vir_bytes mem, vir_bytes len,
	int wrflag);

/* $(ARCH)/pagetable.c */
#if defined(__x86_64__)
struct pt64_vm_boot_page;
struct pt64_vm_boot_service;
int pt_bind_boot(struct vmproc *, const struct pt64_vm_boot_page *,
    const struct pt64_vm_boot_service *);
int pt_prepare_service(struct vmproc *, struct pt64_vm_boot_page *, size_t,
    struct pt64_vm_boot_service *);
#endif
struct vmproc *vm_init_boot_proc(endpoint_t);
void vm_init_boot_tables(void);
void vm_start_boot_services(void);
void pt_init(void);
void vm_freepages(vir_bytes vir, int pages);
void pt_init_mem(void);
void pt_check(struct vmproc *vmp);
int pt_new(pt_t *pt);
void pt_free(pt_t *pt);
int pt_map_in_range(struct vmproc *src_vmp, struct vmproc *dst_vmp,
	vir_bytes start, vir_bytes end);
int pt_ptmap(struct vmproc *src_vmp, struct vmproc *dst_vmp);
int pt_ptalloc_in_range(pt_t *pt, vir_bytes start, vir_bytes end, u32_t
	flags, int verify);
void pt_clearmapcache(void);
int pt_writemap(struct vmproc * vmp, pt_t *pt, vir_bytes v, phys_bytes
	physaddr, size_t bytes, u32_t flags, u32_t writemapflags);
int pt_checkrange(pt_t *pt, vir_bytes v, size_t bytes, int write);
int pt_bind(pt_t *pt, struct vmproc *who);
void *vm_mappages(phys_bytes p, int pages);
void *vm_allocpage(phys_bytes *p, int cat);
void *vm_allocpages(phys_bytes *p, int cat, int pages);
void *vm_allocpagedir(phys_bytes *p);
int pt_mapkernel(pt_t *pt);
void vm_pagelock(void *vir, int lockflag);
int vm_addrok(void *vir, int write);
int get_vm_self_pages(void);
int pt_writable(struct vmproc *vmp, vir_bytes v);
void pt_assert(pt_t *pt);

#if SANITYCHECKS
void pt_sanitycheck(pt_t *pt, const char *file, int line);
#endif

/* slaballoc.c */
void *slaballoc(int bytes);
void slabfree(void *mem, int bytes);
void slabstats(void);
void slab_sanitycheck(const char *file, int line);
#define SLABALLOC(var) (var = slaballoc(sizeof(*var)))
#define SLABFREE(ptr) do { slabfree(ptr, sizeof(*(ptr))); (ptr) = NULL; } while(0)
#if SANITYCHECKS

void slabunlock(void *mem, int bytes);
void slablock(void *mem, int bytes);
int slabsane_f(const char *file, int line, void *mem, int bytes);
#endif

/* region.c */
void map_region_init(void);
struct vir_region * map_page_region(struct vmproc *vmp, vir_bytes min,
	vir_bytes max, vir_bytes length, u32_t flags, int mapflags,
	mem_type_t *memtype);
struct vir_region * map_proc_kernel(struct vmproc *dst);
int map_region_extend(struct vmproc *vmp, struct vir_region *vr,
	vir_bytes delta);
int map_region_extend_upto_v(struct vmproc *vmp, vir_bytes vir);
int map_unmap_region(struct vmproc *vmp, struct vir_region *vr,
	vir_bytes offset, vir_bytes len);
int map_unmap_range(struct vmproc *vmp, vir_bytes, vir_bytes);
int map_free_proc(struct vmproc *vmp);
#if defined(__x86_64__) && defined(__LP64__)
struct vm_pt64_user_page;
int map_boot_regions_add(struct vmproc *, const struct vm_pt64_user_page *, size_t);
int map_fork_regions_add(struct vmproc *, struct vmproc *,
    const struct vm_pt64_user_page *, size_t);
int map_fork_regions_transfer(struct vmproc *, const struct pt64_vm_boot_page *,
    size_t, struct pt64_vm_boot_page *, size_t *);
void map_fork_regions_discard(struct vmproc *);
int map_exec_regions_add(struct vmproc *, const struct vm_pt64_user_page *, size_t);
void map_exec_regions_reparent(struct vmproc *);
int map_exec_fork_inventory(struct vmproc *, struct vm_pt64_user_page *, size_t *, size_t);
int map_retired_exec_inventory(struct vmproc *, struct vm_pt64_user_page *, size_t *, size_t, int);
struct vm_native_borrowed_file_ref;
int map_native_borrowed_file_inventory(const struct vmproc *,
    struct vm_native_borrowed_file_ref *, size_t *, size_t);
struct vm_native_predecessor_page;
int map_native_predecessor_inventory(const struct vmproc *,
    const struct vm_pt64_user_page *, size_t,
    struct vm_native_predecessor_page *, size_t *, size_t);
int map_boot_regions_check(struct vmproc *, const struct vm_pt64_user_page *, size_t);
void map_boot_regions_clear(struct vmproc *);
int pt_record_boot_regions(struct vmproc *);
int pt_verify_boot_regions(struct vmproc *);
int pt_verify_rs_memory(struct vmproc *);
int pt_clone_boot_root(struct vmproc *, pt_t *, struct pt64_vm_boot_page *, size_t, size_t *);
void pt_discard_boot_clone(pt_t *, struct pt64_vm_boot_page *, size_t);
int pt_release_user_root(struct vmproc *);
int pt_commit_boot_fork(struct vmproc *, struct vmproc *);
int pt_stage_native_exec(struct vmproc *, cp_grant_id_t, vir_bytes *, vir_bytes *);
int pt_stage_native_rs_image(struct vmproc *, cp_grant_id_t, int, size_t *);
int pt_commit_native_exec(struct vmproc *);
int pt_abort_native_exec(struct vmproc *);
void pt_reap_native_exec(void);
int pt_verify_native_borrowed_inventory(struct vmproc *);
const struct vmproc *pt_native_retired_metadata_at(size_t slot);
#endif
/* Metadata-only census; not a live endpoint or page-table lookup. */
size_t vm_metadata_image_count(void);
const struct vmproc *vm_metadata_image_at(size_t index);
int map_proc_copy(struct vmproc *dst, struct vmproc *src);
int map_proc_copy_range(struct vmproc *dst, struct vmproc *src, struct
	vir_region *start_src_vr, struct vir_region *end_src_vr);
struct vir_region *map_lookup(struct vmproc *vmp, vir_bytes addr,
	struct phys_region **pr);
int map_pf(struct vmproc *vmp, struct vir_region *region, vir_bytes
	offset, int write, vfs_callback_t pf_callback, void *state, int len,
	int *io);
int map_pin_memory(struct vmproc *vmp);
int map_handle_memory(struct vmproc *vmp, struct vir_region *region,
	vir_bytes offset, vir_bytes len, int write, vfs_callback_t cb,
		void *state, int statelen);
void map_printmap(struct vmproc *vmp);
int map_writept(struct vmproc *vmp);
void printregionstats(struct vmproc *vmp);
void map_setparent(struct vmproc *vmp);
u32_t vrallocflags(u32_t flags);
int map_free(struct vir_region *region);
void map_discard_unbacked_file_region(struct vir_region *region);
void map_discard_file_placeholder(struct vir_region *, vir_bytes);
struct phys_region *physblock_get(struct vir_region *region, vir_bytes offset);
void physblock_set(struct vir_region *region, vir_bytes offset,
	struct phys_region *newphysr);
int map_ph_writept(struct vmproc *vmp, struct vir_region *vr,
        struct phys_region *pr);

struct vir_region* map_region_lookup_type(struct vmproc *vmp, u32_t flags);
int map_get_phys(struct vmproc *vmp, vir_bytes addr, phys_bytes *r);
int map_get_ref(struct vmproc *vmp, vir_bytes addr, u8_t *cnt);
unsigned int physregions(struct vir_region *vr);

void get_usage_info(struct vmproc *vmp, struct vm_usage_info *vui);
void get_usage_info_kernel(struct vm_usage_info *vui);
int get_region_info(struct vmproc *vmp, struct vm_region_info *vri, int
	count, vir_bytes *nextp);
int copy_abs2region(phys_bytes abs, struct vir_region *destregion,
	phys_bytes offset, phys_bytes len);
#if SANITYCHECKS
void map_sanitycheck(const char *file, int line);
#endif

/* rs.c */
int do_rs_set_priv(message *m);
int do_rs_prepare(message *m);
int do_rs_update(message *m);
int do_rs_memctl(message *m);

/* pb.c */
struct phys_block *pb_new(phys_bytes phys);
void pb_free(struct phys_block *);
struct phys_region *pb_reference(struct phys_block *newpb,
	vir_bytes offset, struct vir_region *region, mem_type_t *);
void pb_unreferenced(struct vir_region *region, struct phys_region *pr, int rm);
void pb_link(struct phys_region *newphysr, struct phys_block *newpb,
        vir_bytes offset, struct vir_region *parent);
int mem_cow(struct vir_region *region,
        struct phys_region *ph, phys_bytes new_page_cl, phys_bytes new_page,
        unsigned clearend);

/* mem_directphys.c */
void phys_setphys(struct vir_region *vr, phys_bytes startaddr);

/* mem_shared.c */
void shared_setsource(struct vir_region *vr, endpoint_t ep, struct vir_region *src);

/* mem_cache.c */
int do_mapcache(message *m);
int do_setcache(message *m);
int do_forgetcache(message *m);
int do_clearcache(message *m);

/* cache.c */
struct cached_page *find_cached_page_bydev(dev_t dev, u64_t dev_off,
	ino_t ino, u64_t ino_off, int touchlru);
struct cached_page *find_cached_page_byino(dev_t dev, ino_t ino, u64_t ino_off, int touchlru);
#if MINIX_IPC_CONFIG_NATIVE_AMD64
void vm_native_mfs_cache_unpin(struct phys_block *);
#endif
int addcache(dev_t dev, u64_t def_off, ino_t ino, u64_t ino_off, int flags,
	struct phys_block *pb);
int cache_has_file_refs(const struct cached_page *);
int replacecache(dev_t dev, u64_t dev_off, ino_t ino, u64_t ino_off, int flags,
    struct phys_block *pb);
void cache_sanitycheck_internal(void);
int cache_freepages(int pages);
void get_stats_info(struct vm_stats_info *vsi);
void cache_lru_touch(struct cached_page *hb);
void rmcache(struct cached_page *cp);
void clear_cache_bydev(dev_t dev);

/* vfs.c */
/* FDLOOKUP reserves cbarg for an internal int success/adoption flag:
 * its callback sets the flag only if the duplicated fd is adopted. */
int vfs_request(int reqno, int fd, struct vmproc *vmp, u64_t offset,
	u32_t len, vfs_callback_t reply_callback, void *cbarg, void *state,
	int statelen);
int do_vfs_reply(message *m);
int vfs_image_busy(endpoint_t);
int vfs_image_transition_begin(endpoint_t);
int vfs_image_transition_held(endpoint_t);
int vfs_image_transition_end(endpoint_t);
struct vfs_request_node;
struct vfs_request_node *vfs_close_reserve(void);
void vfs_close_reserved(struct vfs_request_node *, int fd, endpoint_t who);

/* mem_file.c */
int mappedfile_setfile(struct vir_region *region,
	int fd, u64_t offset,
	dev_t dev, ino_t ino, u16_t clearend, int shared, int prefill,
	int mayclose, int *adopted);

/* fdref.c */
struct fdref *fdref_dedup_or_new(ino_t ino, dev_t dev, int fd,
	int mayclose, int *adopted);
void fdref_ref(struct fdref *ref, struct vir_region *region);
void fdref_deref(struct vir_region *region);
void fdref_sanitycheck(void);
