/* VM-owned physical ranges for balloon, hotplug RAM and persistent memory.
 * MINIX BSD license. No IPC entry point, no user-supplied physical mapping.
 */
#define _SYSTEM 1
#include <minix/service.h>
#include "glo.h"
#include "proto.h"

struct owner_record {
	struct vm_page_device dev;
	struct vm_page_range range;
	uint64_t transaction;
	int writeback;
	int fenced;
	int submitted;
};
static struct owner_record owners[VM_PAGE_OWNER_MAX];
static uint64_t serial;
static uint64_t balloon_bytes;
struct device_binding {
	struct vm_page_device dev;
	int active;
};
static struct device_binding bindings[VM_PAGE_OWNER_DEVICES];
struct aperture {
	uint32_t bdf;
	enum vm_page_kind kind;
	uint64_t base, bytes, block;
};
static struct aperture apertures[VM_PAGE_OWNER_APERTURES];

static int
device_basic_valid(const struct vm_page_device *dev)
{
	int n;
	if (!dev || !dev->incarnation || dev->bdf > 0xffffU ||
	    dev->kind < VM_PAGE_BALLOON || dev->kind > VM_PAGE_PMEM ||
	    dev->endpoint == VM_PROC_NR ||
	    vm_isokendpt(dev->endpoint, &n) != OK ||
	    (vmproc[n].vm_flags & VMF_EXITING))
		return EINVAL;
	if (!acl_is_system(&vmproc[n])) return EPERM;
	return num_vm_instances == 1 ? OK : EBUSY;
}

static int
same_device(const struct vm_page_device *a, const struct vm_page_device *b)
{
	return a->endpoint == b->endpoint && a->bdf == b->bdf &&
	    a->incarnation == b->incarnation && a->kind == b->kind;
}

static int
device_valid(const struct vm_page_device *dev)
{
	int r = device_basic_valid(dev);
	if (r != OK) return r;
	for (unsigned i = 0; i < VM_PAGE_OWNER_DEVICES; i++)
		if (bindings[i].active && same_device(dev, &bindings[i].dev))
			return OK;
	return EPERM;
}

int
vm_page_bind_device(const struct vm_page_device *dev)
{
	struct device_binding *slot = NULL;
	int r = device_basic_valid(dev);
	if (r != OK) return r;
	/* Reservations never migrate to a new endpoint or incarnation. */
	for (unsigned i = 0; i < VM_PAGE_OWNER_MAX; i++)
		if (owners[i].range.handle && owners[i].dev.bdf == dev->bdf)
			return EBUSY;
	for (unsigned i = 0; i < VM_PAGE_OWNER_DEVICES; i++) {
		struct device_binding *b = &bindings[i];
		if (!b->dev.incarnation) {
			if (!slot) slot = b;
		} else if (b->dev.bdf == dev->bdf) {
			if (b->active || dev->incarnation <= b->dev.incarnation)
				return EBUSY;
			slot = b;
			break;
		}
	}
	if (!slot) return ENOSPC;
	for (unsigned i = 0; i < VM_PAGE_OWNER_APERTURES; i++)
		if (apertures[i].bytes && apertures[i].bdf == dev->bdf &&
		    apertures[i].kind != dev->kind) return EINVAL;
	slot->dev = *dev;
	slot->active = 1;
	return OK;
}

int
vm_page_unbind_device(const struct vm_page_device *dev)
{
	int r = device_valid(dev);
	if (r != OK) return r;
	for (unsigned i = 0; i < VM_PAGE_OWNER_MAX; i++)
		if (owners[i].range.handle && owners[i].dev.bdf == dev->bdf)
			return EBUSY;
	for (unsigned i = 0; i < VM_PAGE_OWNER_DEVICES; i++)
		if (bindings[i].active && same_device(dev, &bindings[i].dev)) {
			bindings[i].active = 0;
			return OK;
		}
	return EPERM;
}

static int
range_valid(uint64_t base, uint64_t bytes)
{
	return base && bytes && !(base % VM_PAGE_SIZE) &&
	    !(bytes % VM_PAGE_SIZE) && bytes <= VM_PAGE_OWNER_EXTERNAL_MAX &&
	    base < UINT64_C(0x100000000) &&
	    bytes <= UINT64_C(0x100000000) - base;
}

int
vm_page_authorize_aperture(uint32_t bdf, enum vm_page_kind kind,
    uint64_t base, uint64_t bytes, uint64_t block)
{
	struct aperture *slot = NULL;
	int r;
	if (bdf > 0xffffU || (kind != VM_PAGE_MEMORY && kind != VM_PAGE_PMEM) ||
	    !range_valid(base, bytes) || !block || block > bytes ||
	    block % VM_PAGE_SIZE ||
	    (uint32_t)base % (uint32_t)block ||
	    (uint32_t)bytes % (uint32_t)block ||
	    (kind == VM_PAGE_PMEM && block != VM_PAGE_SIZE) ||
	    (kind == VM_PAGE_MEMORY && block > VM_PAGE_OWNER_MEMORY_BATCH))
		return EINVAL;
	if (num_vm_instances != 1) return EBUSY;
	for (unsigned i = 0; i < VM_PAGE_OWNER_APERTURES; i++) {
		struct aperture *a = &apertures[i];
		if (!a->bytes) {
			if (!slot) slot = a;
		} else if ((base < a->base + a->bytes && a->base < base + bytes) ||
		    (a->bdf == bdf && a->kind != kind))
			return EBUSY;
	}
	if (!slot) return ENOSPC;
	for (unsigned i = 0; i < VM_PAGE_OWNER_DEVICES; i++)
		if (bindings[i].dev.incarnation && bindings[i].dev.bdf == bdf &&
		    bindings[i].dev.kind != kind) return EINVAL;
	if (vm_phys_direct_alias(base, bytes)) return EBUSY;
	/* Negative RAM checks in the bitmap are in addition to the
	 * platform's positive proof, not a replacement for it. */
	r = vm_phys_external_hold(base, bytes, kind == VM_PAGE_MEMORY);
	if (r != OK) return r;
	*slot = (struct aperture){bdf, kind, base, bytes, block};
	return OK;
}

static int
range_authorized(const struct vm_page_device *dev, uint64_t base,
    uint64_t bytes)
{
	for (unsigned i = 0; i < VM_PAGE_OWNER_APERTURES; i++) {
		const struct aperture *a = &apertures[i];
		if (a->bytes && a->bdf == dev->bdf && a->kind == dev->kind &&
		    base >= a->base && base - a->base < a->bytes &&
		    bytes <= a->bytes - (base - a->base) &&
		    !((uint32_t)base % (uint32_t)a->block) &&
		    !((uint32_t)bytes % (uint32_t)a->block))
			return 1;
	}
	return 0;
}

static uint64_t
next_id(void)
{
	/* A wrapped handle must never authorize a stale caller. */
	if (serial == UINT64_MAX) return 0;
	return ++serial;
}

static struct owner_record *
lookup(const struct vm_page_device *dev, uint64_t handle)
{
	if (!handle) return NULL;
	for (unsigned i = 0; i < VM_PAGE_OWNER_MAX; i++)
		if (owners[i].range.handle == handle &&
		    same_device(dev, &owners[i].dev))
			return &owners[i];
	return NULL;
}

static int
new_slot(const struct vm_page_device *dev, struct owner_record **out)
{
	struct owner_record *slot = NULL;
	int r = device_valid(dev);
	if (r != OK) return r;
	for (unsigned i = 0; i < VM_PAGE_OWNER_MAX; i++) {
		struct owner_record *p = &owners[i];
		if (!p->range.handle) {
			if (!slot) slot = p;
		} else if (p->dev.bdf == dev->bdf &&
		    (!same_device(dev, &p->dev) ||
		     p->range.state == VM_PAGE_QUARANTINED))
			/* No competing device generation, even after owner death. */
			return EBUSY;
	}
	if (!slot) return ENOSPC;
	if (serial == UINT64_MAX) return EOVERFLOW;
	*out = slot;
	return OK;
}

static void
record(struct owner_record *slot, const struct vm_page_device *dev,
    uint64_t handle, uint64_t base, uint64_t bytes, enum vm_page_state state,
    struct vm_page_range *out)
{
	slot->dev = *dev;
	slot->range = (struct vm_page_range){handle, base, bytes, state};
	slot->transaction = 0;
	slot->writeback = 0;
	slot->fenced = 0;
	slot->submitted = 0;
	*out = slot->range;
}

static void
quarantine_record(struct owner_record *p)
{
	if (p->range.state == VM_PAGE_ONLINE &&
	    vm_phys_external_offline(p->range.base, p->range.bytes, 1) != OK)
		panic("VM: cannot freeze orphaned device RAM");
	p->range.state = VM_PAGE_QUARANTINED;
	p->transaction = 0;
	p->writeback = 0;
	p->fenced = 0;
	p->submitted = 0;
}

static void
quarantine_device(const struct vm_page_device *dev)
{
	for (unsigned i = 0; i < VM_PAGE_OWNER_DEVICES; i++)
		if (bindings[i].active && same_device(dev, &bindings[i].dev))
			bindings[i].active = 0;
	for (unsigned i = 0; i < VM_PAGE_OWNER_MAX; i++)
		if (owners[i].range.handle && same_device(dev, &owners[i].dev))
			quarantine_record(&owners[i]);
}

int
vm_page_balloon_reserve(const struct vm_page_device *dev, uint64_t bytes,
    struct vm_page_range *out)
{
	struct owner_record *slot;
	phys_clicks clicks;
	uint64_t base, handle;
	unsigned pages;
	int r;
	if (!dev || dev->kind != VM_PAGE_BALLOON || !out || !bytes ||
	    bytes % VM_PAGE_SIZE || bytes > VM_PAGE_OWNER_BALLOON_BATCH ||
	    CLICK_SIZE != VM_PAGE_SIZE || VM_PAGE_SIZE != 4096)
		return EINVAL;
	if (bytes > VM_PAGE_OWNER_BALLOON_MAX - balloon_bytes)
		return ENOSPC;
	if ((r = new_slot(dev, &slot)) != OK) return r;
	handle = next_id();
	pages = (unsigned)(bytes / VM_PAGE_SIZE);
	clicks = alloc_mem(pages, PAF_CONTIG);
	if (clicks == NO_MEM) return ENOMEM;
	base = (uint64_t)clicks * VM_PAGE_SIZE;
	/* Never lend RAM that is already directly mapped, even a lazy
	 * mapping with no populated PTEs, or RAM supplied by hotplug. */
	if (vm_phys_direct_alias(base, bytes) ||
	    (r = vm_phys_balloon_hold(clicks, pages)) != OK) {
		free_mem(clicks, pages);
		return EBUSY;
	}
	balloon_bytes += bytes;
	/* Only the private broker sees the PFNs. Clear after the
	 * independent range fence, before the one-shot submit permit. */
	record(slot, dev, handle, base, bytes, VM_PAGE_HELD, out);
	return OK;
}

int
vm_page_register_external(const struct vm_page_device *dev, uint64_t base,
    uint64_t bytes, struct vm_page_range *out)
{
	struct owner_record *slot;
	int r;
	if (!dev || !out ||
	    (dev->kind != VM_PAGE_MEMORY && dev->kind != VM_PAGE_PMEM) ||
	    !range_valid(base, bytes) ||
	    (dev->kind == VM_PAGE_MEMORY && bytes > VM_PAGE_OWNER_MEMORY_BATCH))
		return EINVAL;
	if ((r = new_slot(dev, &slot)) != OK) return r;
	if (!range_authorized(dev, base, bytes)) return EPERM;
	for (unsigned i = 0; i < VM_PAGE_OWNER_MAX; i++) {
		const struct vm_page_range *old = &owners[i].range;
		if (old->handle && base < old->base + old->bytes &&
		    old->base < base + bytes)
			return EBUSY;
	}
	if (vm_phys_direct_alias(base, bytes)) return EBUSY;
	record(slot, dev, next_id(), base, bytes,
	    dev->kind == VM_PAGE_MEMORY ? VM_PAGE_OFFLINE :
	    VM_PAGE_PMEM_CLEAN, out);
	return OK;
}

int
vm_page_query(const struct vm_page_device *dev, uint64_t handle,
    struct vm_page_range *out)
{
	struct owner_record *p;
	int r = device_valid(dev);
	if (r != OK) return r;
	if (!out) return EINVAL;
	if (!(p = lookup(dev, handle))) return ESRCH;
	*out = p->range;
	return OK;
}

static int
release_balloon(struct owner_record *p)
{
	int r = vm_phys_balloon_release(p->range.base, p->range.bytes);
	if (r != OK) {
		quarantine_device(&p->dev);
		return r;
	}
	balloon_bytes -= p->range.bytes;
	*p = (struct owner_record){0};
	return OK;
}

int
vm_page_cancel_held(const struct vm_page_device *dev, uint64_t handle)
{
	struct owner_record *p;
	int r = device_valid(dev);
	if (r != OK) return r;
	if (!(p = lookup(dev, handle))) return ESRCH;
	/* Only before submission, or after a positively verified NACK. */
	if (p->range.state != VM_PAGE_HELD) return EBUSY;
	return release_balloon(p);
}

int
vm_page_begin(const struct vm_page_device *dev, uint64_t handle,
    enum vm_page_operation op, uint64_t *transaction)
{
	struct owner_record *p;
	enum vm_page_state state;
	uint64_t tx;
	int r = device_valid(dev);
	if (r != OK) return r;
	if (!transaction) return EINVAL;
	if (!(p = lookup(dev, handle))) return ESRCH;
	if (p->transaction) return EBUSY;
	if (!(tx = next_id())) return EOVERFLOW;
	switch (op) {
	case VM_PAGE_INFLATE:
		if (p->range.state != VM_PAGE_HELD) return EBUSY;
		state = VM_PAGE_INFLATING;
		break;
	case VM_PAGE_DEFLATE:
		if (p->range.state != VM_PAGE_BALLOONED) return EBUSY;
		state = VM_PAGE_DEFLATING;
		break;
	case VM_PAGE_PLUG:
		if (p->range.state != VM_PAGE_OFFLINE) return EBUSY;
		state = VM_PAGE_PLUGGING;
		break;
	case VM_PAGE_UNPLUG:
		if (p->range.state != VM_PAGE_ONLINE) return EBUSY;
		/* All-or-nothing withdrawal before the request can be sent.
		 * Any live allocation, even pinned kernel/VM memory, refuses
		 * removal. No migration or forced unmapping at this stage. */
		r = vm_phys_external_offline(p->range.base, p->range.bytes, 0);
		if (r != OK) return r;
		state = VM_PAGE_UNPLUGGING;
		break;
	case VM_PAGE_FLUSH:
		if (p->range.state != VM_PAGE_PMEM_DIRTY &&
		    p->range.state != VM_PAGE_PMEM_CLEAN) return EBUSY;
		state = VM_PAGE_PMEM_FLUSHING;
		break;
	default:
		return EINVAL;
	}
	p->range.state = state;
	p->transaction = tx;
	p->writeback = 0;
	p->fenced = 0;
	p->submitted = 0;
	*transaction = tx;
	return OK;
}

int
vm_page_pmem_writeback_done(const struct vm_page_device *dev,
    uint64_t handle, uint64_t transaction)
{
	struct owner_record *p;
	int r = device_valid(dev);
	if (r != OK) return r;
	if (!(p = lookup(dev, handle))) return ESRCH;
	if (p->range.state != VM_PAGE_PMEM_FLUSHING ||
	    !transaction || p->transaction != transaction)
		return EINVAL;
	if (p->writeback) return EBUSY;
	p->writeback = 1;
	return OK;
}

int
vm_page_range_fenced(const struct vm_page_device *dev, uint64_t handle,
    uint64_t transaction)
{
	struct owner_record *p;
	int r = device_valid(dev);
	if (r != OK) return r;
	if (!(p = lookup(dev, handle))) return ESRCH;
	if ((p->range.state != VM_PAGE_INFLATING &&
	     p->range.state != VM_PAGE_UNPLUGGING) ||
	    !transaction || p->transaction != transaction)
		return EINVAL;
	if (p->fenced) return EBUSY;
	if (p->range.state == VM_PAGE_INFLATING) {
		r = sys_memset(NONE, 0, (phys_bytes)p->range.base,
		    (phys_bytes)p->range.bytes);
		if (r != OK) {
			quarantine_device(dev);
			return r;
		}
	}
	p->fenced = 1;
	return OK;
}

static int
ready(const struct owner_record *p)
{
	switch (p->range.state) {
	case VM_PAGE_INFLATING:
	case VM_PAGE_UNPLUGGING:
		return p->fenced;
	case VM_PAGE_PMEM_FLUSHING:
		return p->writeback;
	case VM_PAGE_DEFLATING:
	case VM_PAGE_PLUGGING:
		return 1;
	default:
		return 0;
	}
}

int
vm_page_claim_submit(const struct vm_page_device *dev, uint64_t handle,
    uint64_t transaction)
{
	struct owner_record *p;
	int r = device_valid(dev);
	if (r != OK) return r;
	if (!(p = lookup(dev, handle))) return ESRCH;
	if (!transaction || transaction != p->transaction) return ESRCH;
	if (!ready(p) || p->submitted) return EBUSY;
	p->submitted = 1;
	return OK;
}

/* ACK/NACK signify trusted device completion for exactly the pending
 * operation; a timeout, reset, owner claim or ambiguous result is
 * UNCERTAIN. This function is not itself a hardware completion fence. */
int
vm_page_complete(const struct vm_page_device *dev, uint64_t handle,
    uint64_t transaction, enum vm_page_completion completion)
{
	struct owner_record *p;
	int r = device_valid(dev);
	if (r != OK) return r;
	if (!(p = lookup(dev, handle))) return ESRCH;
	if (!transaction || transaction != p->transaction) return ESRCH;
	if (completion != VM_PAGE_ACK && completion != VM_PAGE_NACK &&
	    completion != VM_PAGE_UNCERTAIN) return EINVAL;
	if (completion == VM_PAGE_ACK && (!ready(p) || !p->submitted)) {
		/* A claimed completion before the required independent
		 * proof is ambiguous, not a way to bypass that proof. */
		quarantine_device(dev);
		return EIO;
	}
	p->transaction = 0;
	p->submitted = 0;
	if (completion == VM_PAGE_UNCERTAIN) {
		quarantine_device(dev);
		return OK;
	}
	switch (p->range.state) {
	case VM_PAGE_INFLATING:
		p->range.state = completion == VM_PAGE_ACK ?
		    VM_PAGE_BALLOONED : VM_PAGE_HELD;
		return OK;
	case VM_PAGE_DEFLATING:
		if (completion == VM_PAGE_ACK) return release_balloon(p);
		p->range.state = VM_PAGE_BALLOONED;
		return OK;
	case VM_PAGE_PLUGGING:
		if (completion == VM_PAGE_NACK) {
			p->range.state = VM_PAGE_OFFLINE;
			return OK;
		}
		break;	/* ACK: admit new RAM */
	case VM_PAGE_UNPLUGGING:
		if (completion == VM_PAGE_ACK) {
			p->range.state = VM_PAGE_OFFLINE;
			return OK;
		}
		break;	/* NACK: return still-plugged RAM to allocator */
	case VM_PAGE_PMEM_FLUSHING:
		p->writeback = 0;
		p->range.state = completion == VM_PAGE_ACK ?
		    VM_PAGE_PMEM_CLEAN : VM_PAGE_PMEM_DIRTY;
		return OK;
	default:
		quarantine_device(dev);
		return EINVAL;
	}
	r = vm_phys_external_online(p->range.base, p->range.bytes);
	if (r == OK)
		p->range.state = VM_PAGE_ONLINE;
	else
		quarantine_device(dev);
	return r;
}

int
vm_page_pmem_copy(const struct vm_page_device *dev, uint64_t handle,
    uint64_t offset, void *buffer, unsigned bytes, int write)
{
	struct owner_record *p;
	phys_bytes addr;
	int r = device_valid(dev);
	if (r != OK) return r;
	if (!(p = lookup(dev, handle))) return ESRCH;
	if (dev->kind != VM_PAGE_PMEM || !buffer || !bytes ||
	    bytes > VM_PAGE_OWNER_COPY_MAX || (write != 0 && write != 1) ||
	    offset >= p->range.bytes || bytes > p->range.bytes - offset)
		return EINVAL;
	if (p->range.state != VM_PAGE_PMEM_CLEAN &&
	    p->range.state != VM_PAGE_PMEM_DIRTY) return EBUSY;
	addr = (phys_bytes)(p->range.base + offset);
	if (write) {
		/* A failed copy may have changed a prefix; still dirty. */
		p->range.state = VM_PAGE_PMEM_DIRTY;
		return sys_physcopy(SELF, (vir_bytes)buffer, NONE, addr, bytes, 0);
	}
	return sys_physcopy(NONE, addr, SELF, (vir_bytes)buffer, bytes, 0);
}

void
vm_page_owner_lost(int32_t owner)
{
	for (unsigned i = 0; i < VM_PAGE_OWNER_DEVICES; i++)
		if (bindings[i].active && bindings[i].dev.endpoint == owner)
			bindings[i].active = 0;
	for (unsigned i = 0; i < VM_PAGE_OWNER_MAX; i++) {
		struct owner_record *p = &owners[i];
		if (!p->range.handle || p->dev.endpoint != owner ||
		    p->range.state == VM_PAGE_QUARANTINED) continue;
		/* Even a formerly HELD range is conservatively retained:
		 * an exiting driver cannot prove it did not submit PFNs. */
		quarantine_record(p);
	}
}

int
vm_page_has_owner(int32_t owner)
{
	for (unsigned i = 0; i < VM_PAGE_OWNER_DEVICES; i++)
		if (bindings[i].active && bindings[i].dev.endpoint == owner)
			return 1;
	for (unsigned i = 0; i < VM_PAGE_OWNER_MAX; i++)
		if (owners[i].range.handle && owners[i].dev.endpoint == owner)
			return 1;
	return 0;
}

int
vm_page_has_any(void)
{
	/* Even a tombstone prevents unqualified VM live update from
	 * forgetting the generation floor or an aperture reservation. */
	for (unsigned i = 0; i < VM_PAGE_OWNER_DEVICES; i++)
		if (bindings[i].dev.incarnation) return 1;
	for (unsigned i = 0; i < VM_PAGE_OWNER_APERTURES; i++)
		if (apertures[i].bytes) return 1;
	for (unsigned i = 0; i < VM_PAGE_OWNER_MAX; i++)
		if (owners[i].range.handle) return 1;
	return 0;
}
