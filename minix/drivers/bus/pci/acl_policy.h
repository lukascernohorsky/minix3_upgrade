#ifndef PCI_ACL_POLICY_H
#define PCI_ACL_POLICY_H

/* Internal validation for the existing RS-issued PCI ACL. This grants no
 * device, performs no PCI I/O and provides no DMA or page-fence evidence.
 * Include after pci.h and the normal MINIX service/RS headers. */
static inline int
pci_acl_counts_valid(const struct rs_pci *acl)
{
	return acl && acl->rsp_nr_device >= 0 &&
	    acl->rsp_nr_device <= RS_NR_PCI_DEVICE &&
	    acl->rsp_nr_class >= 0 && acl->rsp_nr_class <= RS_NR_PCI_CLASS;
}

static inline int
pci_acl_stage_slot(const struct pci_acl *table, unsigned count,
    const struct rs_pci *candidate, unsigned *slot)
{
	unsigned first = count, i;
	int terminated = 0;

	if (!table || !slot || !pci_acl_counts_valid(candidate) ||
	    candidate->rsp_endpoint <= 0 || !candidate->rsp_label[0] ||
	    (!candidate->rsp_nr_device && !candidate->rsp_nr_class))
		return EINVAL;
	for (i = 0; i < sizeof(candidate->rsp_label); i++)
		if (!candidate->rsp_label[i]) {
			terminated = 1;
			break;
		}
	if (!terminated) return EINVAL;
	for (i = 0; i < count; i++) {
		if (!table[i].inuse) {
			if (first == count) first = i;
		} else if (table[i].acl.rsp_endpoint == candidate->rsp_endpoint) {
			/* A single endpoint must never have two competing ACLs. */
			return EBUSY;
		}
	}
	if (first == count) return ENOMEM;
	*slot = first;
	return OK;
}

#endif
