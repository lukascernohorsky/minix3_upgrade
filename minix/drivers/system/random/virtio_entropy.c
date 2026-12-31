/* Grant-based ingress from the dedicated VirtIO RNG service.
 * MINIX BSD license. Never credit bytes as measured entropy.
 */
#include <minix/service.h>
#include <minix/safecopies.h>
#include "random.h"

void
random_virtio_message(message *m, int ipc_status)
{
	endpoint_t ep;
	uint8_t bytes[RANDOM_VIRTIO_MAX];
	message reply;
	int r;

	if (m->m_type != RANDOM_VIRTIO_MIX ||
	    IPC_STATUS_CALL(ipc_status) != SENDREC ||
	    IPC_STATUS_FLAGS_TEST(ipc_status, IPC_FLG_MSG_FROM_KERNEL))
		return;
	r = ds_retrieve_label_endpt("virtio_rng", &ep);
	if (r != OK || ep != m->m_source)
		r = EPERM;
	else if (m->m1_i2 <= 0 || m->m1_i2 > RANDOM_VIRTIO_MAX ||
	    !GRANT_VALID(m->m1_i1))
		r = EINVAL;
	else {
		r = sys_safecopyfrom(m->m_source, m->m1_i1, 0,
		    (vir_bytes)bytes, (size_t)m->m1_i2);
		if (r == OK)
			random_mixbytes(bytes, (size_t)m->m1_i2);
		explicit_memset(bytes, 0, sizeof(bytes));
	}
	memset(&reply, 0, sizeof(reply));
	reply.m_type = r;
	(void)ipc_sendnb(m->m_source, &reply);
}
