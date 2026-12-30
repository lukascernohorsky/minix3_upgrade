#ifndef VM_PHYS_OWNER_H
#define VM_PHYS_OWNER_H

#include <stdint.h>

/*
 * VM-private API. No IPC call or physical-map permission is exposed.
 * An eventual trusted platform/PCI broker must supply device identities,
 * positively authorized external apertures and verified completions;
 * neither a driver-provided BDF nor a hole in the boot RAM map is proof.
 */
enum vm_page_kind {
	VM_PAGE_BALLOON = 1, VM_PAGE_MEMORY, VM_PAGE_PMEM
};
struct vm_page_device {
	int32_t endpoint;	/* Full MINIX endpoint, including generation. */
	uint32_t bdf;		/* PCI segment zero. */
	uint64_t incarnation;	/* Trusted reservation generation, never zero. */
	enum vm_page_kind kind;
};
enum vm_page_state {
	VM_PAGE_HELD = 1, VM_PAGE_INFLATING, VM_PAGE_BALLOONED,
	VM_PAGE_DEFLATING, VM_PAGE_OFFLINE, VM_PAGE_PLUGGING,
	VM_PAGE_ONLINE, VM_PAGE_UNPLUGGING, VM_PAGE_PMEM_CLEAN,
	VM_PAGE_PMEM_DIRTY, VM_PAGE_PMEM_FLUSHING, VM_PAGE_QUARANTINED
};
enum vm_page_operation {
	VM_PAGE_INFLATE = 1, VM_PAGE_DEFLATE, VM_PAGE_PLUG, VM_PAGE_UNPLUG,
	VM_PAGE_FLUSH
};
enum vm_page_completion {
	VM_PAGE_ACK = 1, VM_PAGE_NACK, VM_PAGE_UNCERTAIN
};
struct vm_page_range {
	uint64_t handle;	/* unique for VM lifetime */
	uint64_t base;		/* byte address, aligned */
	uint64_t bytes;
	enum vm_page_state state;
};

#define VM_PAGE_OWNER_MAX 256U
#define VM_PAGE_OWNER_DEVICES 32U
#define VM_PAGE_OWNER_APERTURES 32U
#define VM_PAGE_OWNER_BALLOON_MAX (64ULL * 1024 * 1024)
#define VM_PAGE_OWNER_BALLOON_BATCH (2ULL * 1024 * 1024)
#define VM_PAGE_OWNER_MEMORY_BATCH (64ULL * 1024 * 1024)
#define VM_PAGE_OWNER_EXTERNAL_MAX (1024ULL * 1024 * 1024)
#define VM_PAGE_OWNER_COPY_MAX 4096U

/* Trusted PCI/RS broker only. A successful exclusive reservation and
 * device-specific lifecycle fence must precede binding; incarnation must
 * strictly increase for this BDF. No production broker exists yet. */
int vm_page_bind_device(const struct vm_page_device *);
int vm_page_unbind_device(const struct vm_page_device *);

/* Trusted platform provider only, never a VirtIO config-space address
 * alone. Reserve a positively identified external aperture, excluding
 * kernel, firmware, MMIO and all existing RAM. Block is the authorized
 * hotplug granularity (PMEM: page size). Current boot paths have NO such
 * producer. The entire aperture remains reserved for the VM lifetime. */
int vm_page_authorize_aperture(uint32_t, enum vm_page_kind, uint64_t,
    uint64_t, uint64_t);

/* All operations require a prior bound device. External registrations
 * must fit a previously authorized aperture. No driver-callable IPC. */
int vm_page_balloon_reserve(const struct vm_page_device *, uint64_t,
    struct vm_page_range *);
int vm_page_register_external(const struct vm_page_device *, uint64_t,
    uint64_t, struct vm_page_range *);
int vm_page_query(const struct vm_page_device *, uint64_t,
    struct vm_page_range *);
int vm_page_cancel_held(const struct vm_page_device *, uint64_t);
int vm_page_begin(const struct vm_page_device *, uint64_t,
    enum vm_page_operation, uint64_t *);
int vm_page_complete(const struct vm_page_device *, uint64_t, uint64_t,
    enum vm_page_completion);
/* Trusted architecture provider only: confirms CPU cache writeback and
 * ordering for the exact frozen PMEM transaction, before device FLUSH.
 * No current producer; an ACK without this proof cannot mark PMEM clean. */
int vm_page_pmem_writeback_done(const struct vm_page_device *, uint64_t,
    uint64_t);
/* Trusted range-specific DMA/CPU alias fence; required before balloon
 * inflation or hotplug unplug. Free bitmap == free of VM references,
 * NOT proof that old DMA has stopped. No current producer. */
int vm_page_range_fenced(const struct vm_page_device *, uint64_t, uint64_t);
/* Broker must consume this one-shot permit immediately before queuing
 * the exact operation. No duplicate submission; on ambiguous failure
 * complete as UNCERTAIN. */
int vm_page_claim_submit(const struct vm_page_device *, uint64_t, uint64_t);

/* PMEM only: synchronous copy to/from an INTERNAL VM buffer. Does not
 * map a driver, accept a user pointer/grant, or promise persistence.
 * Writes remain dirty until a trusted device FLUSH completion. */
int vm_page_pmem_copy(const struct vm_page_device *, uint64_t, uint64_t,
    void *, unsigned, int);
void vm_page_owner_lost(int32_t);
int vm_page_has_owner(int32_t);
int vm_page_has_any(void);

#endif
