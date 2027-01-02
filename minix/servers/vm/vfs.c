
/* Sending requests to VFS and handling the replies.  */

#define _SYSTEM 1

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
#include <minix/type.h>
#include <minix/bitmap.h>
#include <string.h>
#include <errno.h>
#include <unistd.h>
#include <assert.h>
#include <limits.h>
#include <sys/param.h>

#include "proto.h"
#include "glo.h"
#include "util.h"
#include "region.h"
#include "sanitycheck.h"

/* Existing pagefault contexts fit in 70 bytes. A complete message
 * must fit as well in either IPC profile. Keep callback data separate
 * from the request node so neither allocation exceeds the VM slab
 * allocator's supported object size. The message member also preserves
 * the alignment required by callbacks that recover a message. */
#define STATELEN (sizeof(message) > 70 ? sizeof(message) : 70)
union vfs_request_state {
	message alignment;
	char bytes[STATELEN];
};

static struct vfs_request_node {
	message			reqmsg;
	union vfs_request_state *reqstate;
	void			*opaque;
	endpoint_t		who;
	int			req_id;
	vfs_callback_t		callback;
	struct vfs_request_node	*next;
} *first_queued, *last_queued, *active;

/* slaballoc rounds each object to eight bytes, and its largest usable
 * object class is 200 bytes. Message-aligned types are multiples of 16. */
_Static_assert(sizeof(struct vfs_request_node) <= 200, "VFS request slab size");
_Static_assert(sizeof(union vfs_request_state) <= 200, "VFS callback slab size");
_Static_assert(sizeof(((union vfs_request_state *)0)->bytes) >= sizeof(message),
    "complete IPC callback state must fit");

/* Dispatch only work whose original process still exists. Reserved
 * descriptor closes are independent of that process, and must always
 * reach VFS in FIFO order. Cancellation never touches an active request:
 * its eventual reply owns the descriptor and callback completion. */
static int dispatching;
/* A native image replacement preserves its endpoint generation. A delayed
 * FDLOOKUP or FDIO must not act on the replacement image. The VM main loop
 * serializes this barrier with the request FIFO and image transactions.
 * Descriptor-close nodes are independent of an image and remain ordered. */
static endpoint_t image_transition=NONE;
static unsigned completing;

static int image_request(const struct vfs_request_node *node,endpoint_t endpoint)
{
	return node && node->who==endpoint &&
	    (node->reqmsg.VFS_VMCALL_REQ==VMVFSREQ_FDIO ||
	     node->reqmsg.VFS_VMCALL_REQ==VMVFSREQ_FDLOOKUP);
}

static int image_pending(endpoint_t endpoint)
{
	/* No image transition may nest inside a VFS callback or dispatch. */
	if (dispatching || completing || image_request(active,endpoint)) return 1;
	for (const struct vfs_request_node *node=first_queued;node;node=node->next)
		if (image_request(node,endpoint)) return 1;
	return 0;
}

int vfs_image_busy(endpoint_t endpoint)
{
	return (image_transition!=NONE && image_transition==endpoint) || image_pending(endpoint);
}

int vfs_image_transition_begin(endpoint_t endpoint)
{
	int slot;
	if (vm_isokendpt(endpoint,&slot)!=OK ||
	    (vmproc[slot].vm_flags&VMF_EXITING)) return EINVAL;
	if (image_transition!=NONE || image_pending(endpoint)) return EBUSY;
	image_transition=endpoint;
	return OK;
}

int vfs_image_transition_held(endpoint_t endpoint)
{
	return endpoint!=NONE && image_transition==endpoint && !image_pending(endpoint);
}

int vfs_image_transition_end(endpoint_t endpoint)
{
	if (!vfs_image_transition_held(endpoint)) return EBUSY;
	image_transition=NONE;
	return OK;
}

static void activate(void)
{
	assert(!active);
	/* A local cancellation callback may enqueue additional work. Keep
	 * it behind the existing FIFO rather than nesting dispatch. */
	if (dispatching) return;
	dispatching = 1;
	while (!active && first_queued) {
		struct vfs_request_node *node = first_queued;
		int req = node->reqmsg.VFS_VMCALL_REQ;
		first_queued = node->next;
		if (!first_queued) last_queued = NULL;
		node->next = NULL;

		if (req == VMVFSREQ_FDLOOKUP || req == VMVFSREQ_FDIO) {
			int slot;
			struct vmproc *vmp = NULL;
			if (vm_isokendpt(node->who, &slot) == OK)
				vmp = &vmproc[slot];
			if (!vmp || (vmp->vm_flags & VMF_EXITING)) {
				/* Unsent lookups have no duplicate to close. An
				 * unsent read may still have a live requestor
				 * waiting for an ordinary error completion. */
				if (req == VMVFSREQ_FDIO && node->callback) {
					message reply;
					memset(&reply, 0, sizeof(reply));
					reply.VMV_REQID = node->req_id;
					reply.VMV_ENDPOINT = node->who;
					reply.VMV_RESULT = EFAULT;
					node->callback(vmp, &reply, node->opaque,
					    node->reqstate ? node->reqstate->bytes : NULL);
				}
				if (node->reqstate) SLABFREE(node->reqstate);
				SLABFREE(node);
				continue;
			}
		}

		active = node;
		if (asynsend3(VFS_PROC_NR, &active->reqmsg, AMF_NOREPLY) != OK)
			panic("VM: asynsend to VFS failed");
	}
	dispatching = 0;
}

/* VM/VFS has one active request. A follow-up close receives its own
 * request identity, without allocating a second close node. */
static int next_reqid(void)
{
	static int reqid;
	if (reqid == INT_MAX) reqid = 0;
	return ++reqid;
}

/* FIFO is required for descriptor lifetime: an already queued FDIO
 * must finish before the last reference queues FDCLOSE. */
static void enqueue(struct vfs_request_node *node)
{
	node->next = NULL;
	if (last_queued) last_queued->next = node;
	else first_queued = node;
	last_queued = node;
	if (!active) activate();
}

/* Reserve the last-reference close when acquiring the file descriptor.
 * Once a region holds the descriptor, teardown cannot require memory. */
struct vfs_request_node *vfs_close_reserve(void)
{
	struct vfs_request_node *node;
	if (!SLABALLOC(node)) return NULL;
	memset(node, 0, sizeof(*node));
	return node;
}

void vfs_close_reserved(struct vfs_request_node *node, int fd, endpoint_t who)
{
	message *m;
	assert(node && !node->reqstate);
	memset(node, 0, sizeof(*node));
	node->req_id = next_reqid();
	node->who = who;
	m = &node->reqmsg;
	m->m_type = VFS_VMCALL;
	m->VFS_VMCALL_REQ = VMVFSREQ_FDCLOSE;
	m->VFS_VMCALL_FD = fd;
	m->VFS_VMCALL_REQID = node->req_id;
	m->VFS_VMCALL_ENDPOINT = who;
	enqueue(node);
}

/*===========================================================================*
 *                              vfs_request                                 *
 *===========================================================================*/
int vfs_request(int reqno, int fd, struct vmproc *vmp, u64_t offset, u32_t len,
	vfs_callback_t reply_callback, void *cbarg, void *state, int statelen)
{
/* Perform an asynchronous request to VFS.
 * We send a message of type VFS_VMCALL to VFS. VFS will respond
 * with message type VM_VFS_REPLY. We send the request asynchronously
 * and then handle the reply as it if were a VM_VFS_REPLY request.
 */
 	message *m;
	int reqid;
	struct vfs_request_node *reqnode;

	if (statelen < 0 || (size_t)statelen > STATELEN ||
	    (statelen != 0 && state == NULL)) return EINVAL;
	if ((reqno==VMVFSREQ_FDLOOKUP || reqno==VMVFSREQ_FDIO) &&
	    image_transition!=NONE && image_transition==vmp->vm_endpoint) return EBUSY;
	/* FDLOOKUP callbacks receive an internal adoption flag, not an
	 * arbitrary opaque argument. Only adoption of the actual descriptor consumes
	 * the VFS-owned duplicate; deduplication leaves it here to close. */
	if (reqno == VMVFSREQ_FDLOOKUP && (!reply_callback || cbarg))
		return EINVAL;

	reqid = next_reqid();

	if(!SLABALLOC(reqnode)) {
		printf("vfs_request: no memory for request node\n");
		return ENOMEM;
	}

	reqnode->reqstate = NULL;
	if (statelen != 0) {
		if (!SLABALLOC(reqnode->reqstate)) {
			SLABFREE(reqnode);
			return ENOMEM;
		}
		memset(reqnode->reqstate, 0, sizeof(*reqnode->reqstate));
		memcpy(reqnode->reqstate->bytes, state, (size_t)statelen);
	}

	m = &reqnode->reqmsg;
	memset(m, 0, sizeof(*m));
	m->m_type = VFS_VMCALL;
	m->VFS_VMCALL_REQ = reqno;
	m->VFS_VMCALL_FD = fd;
	m->VFS_VMCALL_REQID = reqid;
	m->VFS_VMCALL_ENDPOINT = vmp->vm_endpoint;
	m->VFS_VMCALL_OFFSET = offset;
	m->VFS_VMCALL_LENGTH = len;

	reqnode->who = vmp->vm_endpoint;
	reqnode->req_id = reqid;
	reqnode->callback = reply_callback;
	reqnode->opaque = cbarg;
	enqueue(reqnode);

	return OK;
}

/*===========================================================================*
 *                              do_vfs_reply                                 *
 *===========================================================================*/
int do_vfs_reply(message *m)
{
/* VFS has handled a VM request and VFS has replied. It must be the
 * active request.
 */
 	struct vfs_request_node *orignode = active;
 	vfs_callback_t req_callback;
	void *cbarg;
	int n;
	int lookup, handled = 0;
	struct vmproc *vmp;

	assert(active);
	assert(active->req_id == m->VMV_REQID);
	assert(active->who == m->VMV_ENDPOINT);
	lookup = active->reqmsg.VFS_VMCALL_REQ == VMVFSREQ_FDLOOKUP;

	/* the endpoint may have exited */
	if(vm_isokendpt(m->VMV_ENDPOINT, &n) != OK)
		vmp = NULL;
	else	vmp = &vmproc[n];

	req_callback = active->callback;
	cbarg = active->opaque;
	active = NULL;

	/* A lookup may complete after the requesting process has gone.
	 * Do not install a mapping or send a reply to that endpoint. A
	 * successful unused duplicate belongs to VM's VFS descriptor table;
	 * reuse the original request allocation to close it even under OOM. */
	++completing;
	if (lookup) {
		if (vmp && !(vmp->vm_flags & VMF_EXITING) && req_callback)
			req_callback(vmp, m, &handled,
			    orignode->reqstate ? orignode->reqstate->bytes : NULL);
	} else if (req_callback) {
		req_callback(vmp, m, cbarg,
		    orignode->reqstate ? orignode->reqstate->bytes : NULL);
	}

	--completing;
	if (orignode->reqstate) SLABFREE(orignode->reqstate);
	if (lookup && m->VMV_RESULT == OK && !handled) {
		vfs_close_reserved(orignode, m->VMV_FD, orignode->who);
	} else SLABFREE(orignode);

	/* Send the next request message if any and not re-activated. */
	if(first_queued && !active)
		activate();

	return SUSPEND;	/* don't reply to the reply */
}

