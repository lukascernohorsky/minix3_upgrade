/* Host fixture linking the actual VM ownership registry, allocator and
 * physical map admission path. Kernel IPC and VM region creation are
 * fixtures; the free bitmap, AVL scan and transactions are production. */
#define _SYSTEM 1
#include <minix/service.h>
#include "glo.h"
#include "proto.h"

#define P 4096U
#define RAM_FIRST 256U
#define RAM_COUNT 1024U
#define HOT UINT64_C(0x800000)
#define PMEM UINT64_C(0xa00000)
#define PHYSICAL_SIZE (16U * 1024 * 1024)

struct vmproc vmproc[VMP_NR];
ixfer_kinfo_t kernel_boot_info;
int num_vm_instances = 1;
int total_pages;
mem_type_t mem_type_directphys;
static struct memory initial[NR_MEMS];
static unsigned char physical[PHYSICAL_SIZE];
static struct vir_region alias;
static struct vir_region mapped;
static unsigned clears, copies, maps;
static int fail_clear, fail_copy, expect_panic;

static __dead void
finish(int status)
{
#if defined(__i386__)
	__asm__ volatile ("int $0x80" :: "a"(1), "b"(status) : "memory");
#else
	__asm__ volatile ("syscall" :: "a"(60), "D"((long)status) : "rcx", "r11", "memory");
#endif
	__builtin_unreachable();
}

static void
say(const char *s, unsigned n)
{
#if defined(__i386__)
	__asm__ volatile ("int $0x80" :: "a"(4), "b"(2), "c"(s), "d"(n) : "memory");
#else
	__asm__ volatile ("syscall" :: "a"(1), "D"(2L), "S"(s), "d"((long)n) : "rcx", "r11", "memory");
#endif
}
static __dead void
failure(unsigned line)
{
	char buf[16];
	unsigned i = sizeof(buf);
	buf[--i] = '\n';
	do { buf[--i] = '0' + line % 10; line /= 10; } while (line);
	say("fixture failed at line ", 23);
	say(buf + i, sizeof(buf) - i);
	finish(1);
}
#define CHECK(e) do { if (!(e)) failure(__LINE__); } while (0)

/* Parenthesized function names avoid expanding fortified call macros in definitions. */
void *(memset)(void *s, int c, size_t n)
{
	volatile unsigned char *p = s;
	for (size_t i = 0; i < n; ++i) p[i] = (unsigned char)c;
	return s;
}
void *(memcpy)(void *dst, const void *src, size_t n)
{
	unsigned char *d = dst;
	const unsigned char *s = src;
	for (size_t i = 0; i < n; i++) d[i] = s[i];
	return dst;
}
int printf(const char *fmt, ...) { (void)fmt; return 0; }
int cache_freepages(int pages) { (void)pages; return 0; }
int sys_memset(endpoint_t who, unsigned long pattern, phys_bytes base,
    phys_bytes bytes)
{
	CHECK(who == NONE && pattern == 0 && bytes && base < PHYSICAL_SIZE &&
	    bytes <= PHYSICAL_SIZE - base);
	clears++;
	if (fail_clear) return EIO;
	memset(physical + base, 0, bytes);
	return OK;
}
int sys_physcopy(endpoint_t src, vir_bytes sa, endpoint_t dst,
    vir_bytes da, phys_bytes bytes, int flags)
{
	CHECK(flags == 0 && bytes && bytes <= P);
	unsigned char *from, *to;
	if (src == NONE) {
		CHECK(dst == SELF && sa < PHYSICAL_SIZE && bytes <= PHYSICAL_SIZE - sa);
		from = physical + sa; to = (void *)da;
	} else {
		CHECK(src == SELF && dst == NONE && da < PHYSICAL_SIZE &&
		    bytes <= PHYSICAL_SIZE - da);
		from = (void *)sa; to = physical + da;
	}
	copies++;
	for (unsigned i = 0; i < bytes; i++) to[i] = from[i];
	return fail_copy ? EIO : OK;
}
void panic(const char *fmt, ...)
{
	(void)fmt;
	if (expect_panic) finish(0);
	failure(__LINE__);
}
void __assert13(const char *file, int line, const char *func, const char *expr);
void __assert13(const char *file, int line, const char *func, const char *expr)
{
	(void)file; (void)func; (void)expr;
	failure((unsigned)line);
}
int vm_isokendpt(endpoint_t ep, int *n)
{
	*n = _ENDPOINT_P(ep);
	if (*n < 0 || *n >= NR_PROCS ||
	    vmproc[*n].vm_endpoint != ep ||
	    !(vmproc[*n].vm_flags & VMF_INUSE)) return EINVAL;
	return OK;
}
int sys_privquery_mem(endpoint_t target, phys_bytes base, phys_bytes bytes)
{
	(void)target; (void)base; (void)bytes;
	return OK; /* Even prior PCI permission must not bypass ownership. */
}
struct vir_region *
map_page_region(struct vmproc *vmp, vir_bytes min, vir_bytes max,
    vir_bytes bytes, u32_t flags, int mapflags, mem_type_t *type)
{
	(void)vmp; (void)min; (void)max; (void)bytes;
	(void)flags; (void)mapflags; (void)type;
	maps++;
	mapped.vaddr = P;
	return &mapped;
}
void phys_setphys(struct vir_region *vr, phys_bytes base)
{
	vr->param.phys = base;
}
static int free_count(void)
{
	int n, p, l;
	memstats(&n, &p, &l);
	return p;
}
static struct vm_page_device dev(int slot, unsigned bdf, enum vm_page_kind kind)
{
	endpoint_t ep = _ENDPOINT(1, slot);
	vmproc[slot].vm_endpoint = ep;
	vmproc[slot].vm_flags = VMF_INUSE;
	region_init(&vmproc[slot].vm_regions_avl);
	bitchunk_t mask[VM_CALL_MASK_SIZE] = {0};
	acl_set(&vmproc[slot], mask, 1);
	return (struct vm_page_device){ep, bdf, 1, kind};
}
static enum vm_page_state
state(const struct vm_page_device *d, uint64_t h)
{
	struct vm_page_range q;
	CHECK(vm_page_query(d, h, &q) == OK);
	return q.state;
}
static void
transition(const struct vm_page_device *d, uint64_t h,
    enum vm_page_operation op, enum vm_page_completion result)
{
	uint64_t tx;
	CHECK(vm_page_begin(d, h, op, &tx) == OK && tx);
	if (op == VM_PAGE_INFLATE || op == VM_PAGE_UNPLUG) {
		CHECK(vm_page_claim_submit(d, h, tx) == EBUSY);
		CHECK(vm_page_range_fenced(d, h, tx+1) == EINVAL);
		CHECK(vm_page_range_fenced(d, h, tx) == OK);
		CHECK(vm_page_range_fenced(d, h, tx) == EBUSY);
	}
	CHECK(vm_page_claim_submit(d, h, tx) == OK);
	CHECK(vm_page_claim_submit(d, h, tx) == EBUSY);
	CHECK(vm_page_complete(d, h, tx, result) == OK);
	CHECK(vm_page_complete(d, h, tx, result) == ESRCH);
}
static int map_try(endpoint_t owner, uint64_t base, unsigned bytes)
{
	message m = {0};
	m.m_source = owner;
	m.m_lsys_vm_map_phys.ep = owner;
	m.m_lsys_vm_map_phys.phaddr = (phys_bytes)base;
	m.m_lsys_vm_map_phys.len = bytes;
	return do_map_phys(&m);
}
static void
test(void)
{
	acl_init();
	struct vm_page_device b = dev(50, 0x10, VM_PAGE_BALLOON);
	struct vm_page_device h = dev(51, 0x11, VM_PAGE_MEMORY);
	struct vm_page_device p = dev(52, 0x12, VM_PAGE_PMEM);
	struct vm_page_device bad = dev(53, 0x13, VM_PAGE_MEMORY);
	struct vm_page_device pb = dev(54, 0x14, VM_PAGE_PMEM);
	struct vm_page_device bb = dev(55, 0x15, VM_PAGE_BALLOON);
	struct vm_page_range x, y, z, w;
	uint64_t tx, previous;
	unsigned old_clears;
	phys_clicks a;
	unsigned char data[8] = {23, 45, 99}, result[8] = {0};
	initial[0].base = RAM_FIRST;
	initial[0].size = RAM_COUNT;
	mem_init(initial);
	CHECK(total_pages == RAM_COUNT && free_count() == RAM_COUNT);
	CHECK(!vm_page_has_any());
	CHECK(vm_page_balloon_reserve(&b, P, &x) == EPERM);
	num_vm_instances = 2;
	CHECK(vm_page_bind_device(&b) == EBUSY);
	num_vm_instances = 1;
	acl_clear(&vmproc[50]);
	CHECK(vm_page_bind_device(&b) == EPERM);
	bitchunk_t mask[VM_CALL_MASK_SIZE] = {0};
	acl_set(&vmproc[50], mask, 1);
	CHECK(vm_page_bind_device(&b) == OK && vm_page_has_owner(b.endpoint));
	CHECK(vm_page_bind_device(&b) == EBUSY);

	/* Real AVL scan includes a direct mapping with no populated PTE. */
	alias.vaddr = P;
	alias.length = RAM_COUNT * P;
	alias.flags = VR_DIRECT | VR_WRITABLE;
	alias.param.phys = RAM_FIRST * P;
	region_insert(&vmproc[50].vm_regions_avl, &alias);
	CHECK(vm_phys_direct_alias(RAM_FIRST * P + P, 1));
	CHECK(!vm_phys_direct_alias((RAM_FIRST + RAM_COUNT) * P, P));
	CHECK(vm_page_balloon_reserve(&b, P, &x) == EBUSY);
	CHECK(free_count() == RAM_COUNT && !clears);
	CHECK(region_remove(&vmproc[50].vm_regions_avl, alias.vaddr) == &alias);

	CHECK(vm_page_balloon_reserve(&b, 3 * P, &x) == OK);
	CHECK(x.state == VM_PAGE_HELD && x.bytes == 3 * P && clears == 0);
	CHECK(free_count() == RAM_COUNT - 3 && vm_phys_device_overlap(x.base, P));
	CHECK(map_try(b.endpoint, x.base, 1) == EPERM && !maps);
	CHECK(map_try(b.endpoint, x.base - 1, 2) == EPERM && !maps);
	CHECK(map_try(b.endpoint, HOT - P, 1) == OK && maps == 1);
	CHECK(vm_page_unbind_device(&b) == EBUSY);
	bad.bdf = b.bdf;
	CHECK(vm_page_bind_device(&bad) == EBUSY);
	bad.bdf = 0x13;
	CHECK(vm_page_begin(&b, x.handle, VM_PAGE_INFLATE, &tx) == OK);
	CHECK(vm_page_cancel_held(&b, x.handle) == EBUSY);
	CHECK(vm_page_complete(&b, x.handle, tx+1, VM_PAGE_ACK) == ESRCH);
	CHECK(vm_page_complete(&b, x.handle, tx, VM_PAGE_NACK) == OK);
	CHECK(state(&b, x.handle) == VM_PAGE_HELD);
	physical[x.base] = 93;
	transition(&b, x.handle, VM_PAGE_INFLATE, VM_PAGE_ACK);
	CHECK(state(&b, x.handle) == VM_PAGE_BALLOONED && !physical[x.base]);
	transition(&b, x.handle, VM_PAGE_DEFLATE, VM_PAGE_NACK);
	CHECK(free_count() == RAM_COUNT - 3);
	physical[x.base] = 123;
	transition(&b, x.handle, VM_PAGE_DEFLATE, VM_PAGE_ACK);
	CHECK(free_count() == RAM_COUNT && !physical[x.base]);
	CHECK(!vm_phys_device_overlap(x.base, x.bytes));
	previous = x.handle;
	CHECK(vm_page_balloon_reserve(&b, P, &x) == OK && x.handle != previous);
	CHECK(vm_page_query(&b, previous, &y) == ESRCH);
	CHECK(vm_page_cancel_held(&b, x.handle) == OK);
	CHECK(vm_page_unbind_device(&b) == OK);
	CHECK(vm_page_bind_device(&b) == EBUSY);
	b.incarnation++;
	CHECK(vm_page_bind_device(&b) == OK);

	/* Apertures require positive private authorization and must not
	 * overlap allocated OR free RAM, any other aperture, or aliases. */
	CHECK(vm_page_bind_device(&h) == OK);
	CHECK(vm_page_register_external(&h, HOT, 2*P, &y) == EPERM);
	a = alloc_mem(1, PAF_CONTIG);
	CHECK(a != NO_MEM);
	CHECK(vm_page_authorize_aperture(h.bdf, h.kind, (uint64_t)a*P, P, P) == EBUSY);
	free_mem(a, 1);
	CHECK(vm_page_authorize_aperture(h.bdf, h.kind, RAM_FIRST*P, P, P) == EBUSY);
	CHECK(vm_page_authorize_aperture(h.bdf, h.kind, HOT+1, P, P) == EINVAL);
	CHECK(vm_page_authorize_aperture(h.bdf, h.kind, UINT64_C(0xfffff000), 2*P, P) == EINVAL);
	alias.param.phys = HOT;
	alias.length = P;
	region_insert(&vmproc[50].vm_regions_avl, &alias);
	CHECK(vm_page_authorize_aperture(h.bdf, h.kind, HOT, 8*P, 2*P) == EBUSY);
	CHECK(region_remove(&vmproc[50].vm_regions_avl, alias.vaddr) == &alias);
	CHECK(vm_page_authorize_aperture(h.bdf, h.kind, HOT, 8*P, 2*P) == OK);
	CHECK(vm_page_authorize_aperture(p.bdf, p.kind, HOT+P, P, P) == EBUSY);
	CHECK(map_try(h.endpoint, HOT+7*P, 1) == EPERM);
	CHECK(vm_page_register_external(&h, HOT+P, 2*P, &y) == EPERM);
	CHECK(vm_page_register_external(&h, HOT, 2*P, &y) == OK);
	CHECK(vm_page_register_external(&h, HOT, 4*P, &z) == EBUSY);
	CHECK(vm_page_register_external(&h, HOT+2*P, 2*P, &z) == OK);
	CHECK(total_pages == RAM_COUNT && free_count() == RAM_COUNT);
	transition(&h, y.handle, VM_PAGE_PLUG, VM_PAGE_NACK);
	CHECK(state(&h, y.handle) == VM_PAGE_OFFLINE);
	CHECK(vm_page_begin(&h, y.handle, VM_PAGE_PLUG, &tx) == OK);
	CHECK(free_count() == RAM_COUNT);
	physical[HOT] = 88;
	CHECK(vm_page_claim_submit(&h, y.handle, tx) == OK);
	CHECK(vm_page_complete(&h, y.handle, tx, VM_PAGE_ACK) == OK);
	CHECK(!physical[HOT] && state(&h, y.handle) == VM_PAGE_ONLINE);
	CHECK(free_count() == RAM_COUNT+2 && total_pages == RAM_COUNT+2);
	/* Force allocator to use hotplug memory, then prove all-or-nothing
	 * prohibition of unplug while even one page is still in use. */
	a = alloc_mem(RAM_COUNT, PAF_CONTIG);
	CHECK(a == RAM_FIRST);
	phys_clicks page = alloc_mem(1, PAF_CONTIG);
	CHECK((uint64_t)page*P >= HOT && (uint64_t)page*P < HOT+2*P);
	CHECK(vm_page_begin(&h, y.handle, VM_PAGE_UNPLUG, &tx) == EBUSY);
	CHECK(free_count() == 1 && state(&h, y.handle) == VM_PAGE_ONLINE);
	free_mem(page, 1);
	CHECK(vm_page_begin(&h, y.handle, VM_PAGE_UNPLUG, &tx) == OK);
	CHECK(free_count() == 0 && alloc_mem(1, PAF_CONTIG) == NO_MEM);
	CHECK(vm_page_claim_submit(&h, y.handle, tx) == EBUSY);
	CHECK(vm_page_range_fenced(&h, y.handle, tx) == OK);
	CHECK(vm_page_claim_submit(&h, y.handle, tx) == OK);
	CHECK(vm_page_complete(&h, y.handle, tx, VM_PAGE_NACK) == OK);
	CHECK(free_count() == 2 && state(&h, y.handle) == VM_PAGE_ONLINE);
	transition(&h, y.handle, VM_PAGE_UNPLUG, VM_PAGE_ACK);
	CHECK(total_pages == RAM_COUNT && free_count() == 0);
	transition(&h, y.handle, VM_PAGE_PLUG, VM_PAGE_ACK);
	transition(&h, z.handle, VM_PAGE_PLUG, VM_PAGE_ACK);
	page = alloc_mem(1, 0);
	CHECK(page != NO_MEM && (uint64_t)page*P >= HOT);
	/* Loss of the endpoint freezes every owned online block even if
	 * one still has a live allocation; later teardown cannot recycle it. */
	vm_page_owner_lost(h.endpoint);
	CHECK(free_count() == 0 && total_pages == RAM_COUNT);
	free_mem(page, 1);
	CHECK(free_count() == 0 && alloc_mem(1, 0) == NO_MEM);
	free_mem(a, RAM_COUNT);
	CHECK(free_count() == RAM_COUNT);
	CHECK(vm_page_query(&h, y.handle, &w) == EPERM);
	h.incarnation++;
	CHECK(vm_page_bind_device(&h) == EBUSY);

	/* PMEM data is NEVER scrubbed or added to ordinary RAM. */
	CHECK(vm_page_bind_device(&p) == OK);
	CHECK(vm_page_authorize_aperture(p.bdf, p.kind, PMEM, 4*P, P) == OK);
	physical[PMEM] = 71;
	old_clears = clears;
	CHECK(vm_page_register_external(&p, PMEM, 2*P, &z) == OK);
	CHECK(physical[PMEM] == 71 && clears == old_clears);
	CHECK(vm_page_begin(&p, z.handle, VM_PAGE_PLUG, &tx) == EBUSY);
	CHECK(vm_page_pmem_copy(&p, z.handle, 0, result, sizeof(result), 0) == OK);
	CHECK(result[0] == 71 && copies == 1);
	CHECK(vm_page_pmem_copy(&p, z.handle, 2*P-1, data, 2, 1) == EINVAL);
	CHECK(vm_page_pmem_copy(&p, z.handle, UINT64_MAX, data, 1, 1) == EINVAL);
	CHECK(vm_page_pmem_copy(&p, z.handle, P-2, data, sizeof(data), 1) == OK);
	CHECK(state(&p, z.handle) == VM_PAGE_PMEM_DIRTY);
	fail_copy = 1;
	CHECK(vm_page_pmem_copy(&p, z.handle, 0, data, 1, 1) == EIO);
	CHECK(state(&p, z.handle) == VM_PAGE_PMEM_DIRTY);
	fail_copy = 0;
	CHECK(vm_page_begin(&p, z.handle, VM_PAGE_FLUSH, &tx) == OK);
	CHECK(vm_page_pmem_copy(&p, z.handle, 0, data, 1, 1) == EBUSY);
	CHECK(vm_page_claim_submit(&p, z.handle, tx) == EBUSY);
	CHECK(vm_page_pmem_writeback_done(&p, z.handle, tx+1) == EINVAL);
	CHECK(vm_page_pmem_writeback_done(&p, z.handle, tx) == OK);
	CHECK(vm_page_pmem_writeback_done(&p, z.handle, tx) == EBUSY);
	CHECK(vm_page_complete(&p, z.handle, tx, VM_PAGE_NACK) == OK);
	CHECK(state(&p, z.handle) == VM_PAGE_PMEM_DIRTY);
	CHECK(vm_page_begin(&p, z.handle, VM_PAGE_FLUSH, &tx) == OK);
	CHECK(vm_page_pmem_writeback_done(&p, z.handle, tx) == OK);
	CHECK(vm_page_claim_submit(&p, z.handle, tx) == OK);
	CHECK(vm_page_complete(&p, z.handle, tx, VM_PAGE_ACK) == OK);
	CHECK(state(&p, z.handle) == VM_PAGE_PMEM_CLEAN);
	CHECK(clears == old_clears && total_pages == RAM_COUNT &&
	    free_count() == RAM_COUNT && physical[PMEM+P-2] == 23);
	CHECK(vm_page_bind_device(&pb) == OK);
	CHECK(vm_page_authorize_aperture(pb.bdf, pb.kind, PMEM+8*P, P, P) == OK);
	CHECK(vm_page_register_external(&pb, PMEM+8*P, P, &w) == OK);
	CHECK(vm_page_pmem_copy(&pb, w.handle, 0, data, 1, 1) == OK);
	CHECK(vm_page_begin(&pb, w.handle, VM_PAGE_FLUSH, &tx) == OK);
	/* Device ACK alone must never assert persistence. */
	CHECK(vm_page_complete(&pb, w.handle, tx, VM_PAGE_ACK) == EIO);
	CHECK(vm_page_query(&pb, w.handle, &z) == EPERM);

	/* Bounded registry: exhaust, never overwrite a live range, then
	 * release and safely reuse slots with fresh handles. */
	CHECK(vm_page_balloon_reserve(&b, P-1, &x) == EINVAL);
	CHECK(vm_page_balloon_reserve(&b, VM_PAGE_OWNER_BALLOON_BATCH+P, &x) == EINVAL);
	uint64_t ids[VM_PAGE_OWNER_MAX];
	unsigned used = 0;
	while (used < VM_PAGE_OWNER_MAX) {
		int r = vm_page_balloon_reserve(&b, P, &x);
		if (r == ENOSPC) break;
		CHECK(r == OK);
		ids[used++] = x.handle;
	}
	CHECK(used > 240 && used < VM_PAGE_OWNER_MAX);
	CHECK(vm_page_balloon_reserve(&b, P, &x) == ENOSPC);
	CHECK(free_count() == RAM_COUNT-(int)used);
	for (unsigned i = 0; i < used; i++)
		CHECK(vm_page_cancel_held(&b, ids[i]) == OK);
	CHECK(free_count() == RAM_COUNT);
	CHECK(vm_page_balloon_reserve(&b, P, &x) == OK);
	CHECK(vm_page_query(&b, ids[0], &w) == ESRCH);
	CHECK(vm_page_cancel_held(&b, x.handle) == OK);
	/* Scrub failure after a trusted PLUG ACK retains the entire
	 * aperture instead of exposing host contents or counting pages twice. */
	CHECK(vm_page_bind_device(&bad) == OK);
	CHECK(vm_page_authorize_aperture(bad.bdf, bad.kind, HOT+16*P, 2*P, P) == OK);
	CHECK(vm_page_register_external(&bad, HOT+16*P, 2*P, &w) == OK);
	CHECK(vm_page_begin(&bad, w.handle, VM_PAGE_PLUG, &tx) == OK);
	CHECK(vm_page_claim_submit(&bad, w.handle, tx) == OK);
	fail_clear = 1;
	CHECK(vm_page_complete(&bad, w.handle, tx, VM_PAGE_ACK) == EIO);
	fail_clear = 0;
	CHECK(total_pages == RAM_COUNT && free_count() == RAM_COUNT);
	CHECK(vm_page_query(&bad, w.handle, &x) == EPERM);

	/* Ambiguous balloon transfer quarantines ALL ranges of the
	 * incarnation, and endpoint number reuse cannot recover them. */
	CHECK(vm_page_balloon_reserve(&b, P, &x) == OK);
	CHECK(vm_page_balloon_reserve(&b, P, &y) == OK);
	transition(&b, x.handle, VM_PAGE_INFLATE, VM_PAGE_ACK);
	CHECK(vm_page_begin(&b, x.handle, VM_PAGE_DEFLATE, &tx) == OK);
	CHECK(vm_page_claim_submit(&b, x.handle, tx) == OK);
	CHECK(vm_page_complete(&b, x.handle, tx, VM_PAGE_UNCERTAIN) == OK);
	CHECK(free_count() == RAM_COUNT-2 &&
	    vm_page_cancel_held(&b, y.handle) == EPERM);
	vm_page_owner_lost(b.endpoint);
	vmproc[50].vm_endpoint = _ENDPOINT(2, 50);
	b.endpoint = vmproc[50].vm_endpoint;
	b.incarnation++;
	CHECK(vm_page_bind_device(&b) == EBUSY);
	CHECK(vm_page_bind_device(&bb) == OK);
	CHECK(vm_page_balloon_reserve(&bb, P, &x) == OK);
	fail_clear = 1;
	CHECK(vm_page_cancel_held(&bb, x.handle) == EIO);
	fail_clear = 0;
	CHECK(free_count() == RAM_COUNT-3 && vm_phys_device_overlap(x.base, P));
	CHECK(vm_page_has_any());

	/* Revoking the actual VM ACL invalidates both private ownership
	 * registries, even while the endpoint remains alive. Reinstalling
	 * an ACL cannot revive the previous device incarnation. */
	struct vm_page_device life = dev(56, 0x16, VM_PAGE_BALLOON);
	struct vm_page_range life_range;
	struct dma_lease life_lease;
	CHECK(vm_page_bind_device(&life) == OK);
	CHECK(vm_page_balloon_reserve(&life, P, &life_range) == OK);
	CHECK(vm_dma_lease_acquire(life.endpoint, 0x17, P, &life_lease) == DMA_LEASE_OK);
	int retained = free_count();
	acl_clear(&vmproc[56]);
	CHECK(vm_page_has_owner(life.endpoint) && vm_dma_has_owner(life.endpoint));
	CHECK(free_count() == retained);
	CHECK(vm_dma_lease_quarantine(life.endpoint, life_lease.bdf, life_lease.token) == DMA_LEASE_ALREADY);
	acl_set(&vmproc[56], mask, 1);
	CHECK(vm_page_query(&life, life_range.handle, &w) == EPERM);
	CHECK(vm_page_bind_device(&life) == EBUSY);
	CHECK(free_count() == retained);
	acl_clear(&vmproc[56]);
	CHECK(free_count() == retained);

	/* Actual PM pre-exit handler: both registries retain pages even
	 * before final slot destruction; repetition is harmless. */
	struct vm_page_device exiting = dev(57, 0x18, VM_PAGE_BALLOON);
	struct vm_page_range exit_range;
	struct dma_lease exit_lease;
	message notice = {0};
	CHECK(vm_page_bind_device(&exiting) == OK);
	CHECK(vm_page_balloon_reserve(&exiting, P, &exit_range) == OK);
	CHECK(vm_dma_lease_acquire(exiting.endpoint, 0x19, P, &exit_lease) == DMA_LEASE_OK);
	retained = free_count();
	notice.VMWE_ENDPOINT = exiting.endpoint;
	CHECK(do_willexit(&notice) == OK);
	CHECK(vmproc[57].vm_flags & VMF_EXITING);
	CHECK(vm_dma_lease_quarantine(exiting.endpoint, exit_lease.bdf, exit_lease.token) == DMA_LEASE_ALREADY);
	CHECK(vm_page_has_owner(exiting.endpoint) && vm_page_query(&exiting, exit_range.handle, &w) != OK);
	CHECK(do_willexit(&notice) == OK);
	acl_clear(&vmproc[57]);
	CHECK(free_count() == retained);

	/* Final check: an accidental generic free is not a reclaim API. */
	expect_panic = 1;
	free_mem((phys_clicks)(x.base / P), 1);
	failure(__LINE__);
}
#ifdef HOST_UBSAN
int main(void);
int main(void) { test(); return 1; }
#else
void _start(void) __attribute__((force_align_arg_pointer));
void _start(void) { test(); finish(1); }
#endif
