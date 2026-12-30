/* Exercise only the actual PCI ACL admission predicate in a private array.
 * No bus operation, reservation, device access or OS privilege change. */
#define _SYSTEM 1
#include <minix/service.h>
#include <minix/rs.h>
#include "pci.h"
#include "acl_policy.h"

static struct pci_acl records[3];
static struct rs_pci proposed;

static __dead void finish(int status)
{
#if defined(__i386__)
	__asm__ volatile ("int $0x80" :: "a"(1), "b"(status) : "memory");
#else
	__asm__ volatile ("syscall" :: "a"(60), "D"((long)status) : "rcx", "r11", "memory");
#endif
	__builtin_unreachable();
}
#define CHECK(x) do { if (!(x)) finish(__LINE__); } while (0)

void _start(void);
void _start(void)
{
	unsigned slot = 99;
	proposed.rsp_endpoint = 0x1234;
	proposed.rsp_label[0] = 'd';
	proposed.rsp_nr_device = 1;
	CHECK(pci_acl_counts_valid(&proposed));
	CHECK(pci_acl_stage_slot(records, 3, &proposed, &slot) == OK && slot == 0);
	CHECK(!records[0].inuse && !records[1].inuse && !records[2].inuse);
	records[0].inuse = 1;
	records[0].acl.rsp_endpoint = 0x2345;
	CHECK(pci_acl_stage_slot(records, 3, &proposed, &slot) == OK && slot == 1);
	records[2].inuse = 1;
	records[2].acl.rsp_endpoint = proposed.rsp_endpoint;
	slot = 99;
	CHECK(pci_acl_stage_slot(records, 3, &proposed, &slot) == EBUSY && slot == 99);
	records[2].acl.rsp_endpoint = 0x3456;
	records[1].inuse = 1;
	records[1].acl.rsp_endpoint = 0x4567;
	CHECK(pci_acl_stage_slot(records, 3, &proposed, &slot) == ENOMEM && slot == 99);
	/* All ordinary shape refusals leave selection and table unchanged. */
	proposed.rsp_nr_device = 0;
	CHECK(pci_acl_stage_slot(records, 3, &proposed, &slot) == EINVAL && slot == 99);
	proposed.rsp_nr_class = 1;
	CHECK(pci_acl_counts_valid(&proposed));
	records[1].inuse = 0;
	CHECK(pci_acl_stage_slot(records, 3, &proposed, &slot) == OK && slot == 1);
	CHECK(!records[1].inuse);
	proposed.rsp_nr_device = RS_NR_PCI_DEVICE;
	proposed.rsp_nr_class = RS_NR_PCI_CLASS;
	CHECK(pci_acl_counts_valid(&proposed));
	proposed.rsp_nr_class = RS_NR_PCI_CLASS + 1;
	CHECK(!pci_acl_counts_valid(&proposed));
	proposed.rsp_nr_class = 0;
	proposed.rsp_nr_device = -1;
	CHECK(!pci_acl_counts_valid(&proposed));
	proposed.rsp_nr_device = 1;
	proposed.rsp_endpoint = 0;
	CHECK(pci_acl_stage_slot(records, 3, &proposed, &slot) == EINVAL);
	finish(0);
}
