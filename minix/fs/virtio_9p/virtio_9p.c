/* Read-only VirtIO 9P2000.L VFS service. MINIX BSD license.
 * A single explicitly named export, one outstanding RPC, no mutations,
 * symlinks, special files, host path strings or remote ".." walks.
 */
#include <minix/service.h>
#include <minix/fsdriver.h>
#include <minix/virtio.h>
#include <minix/vfsif.h>
#include <sys/stat.h>
#include <sys/statvfs.h>
#include <sys/dirent.h>
#include "virtio_9p_core.h"

#define DEVICE_ID 9
#define P9_QUEUE 0
#define P9_MSIZE 16384U
#define NODE_MAX 256
#define WAIT_POLLS 5000U
#define NOFID VIRTIO_9P_NOFID
#define NOTAG VIRTIO_9P_NOTAG
#define TAG_NAME "minix-ro"

enum {
	RLERROR=7, TLOPEN=12, RLOPEN=13, TGETATTR=24, RGETATTR=25,
	TREADDIR=40, RREADDIR=41, TVERSION=100, RVERSION=101,
	TATTACH=104, RATTACH=105, TWALK=110, RWALK=111,
	TREAD=116, RREAD=117, TCLUNK=120, RCLUNK=121
};

struct node {
	int used;
	uint32_t fid, openfid, iounit;
	unsigned refs, children;
	struct node *parent;
	struct fsdriver_node vfs;
	uint64_t path;
};

static struct virtio_device *device;
static struct virtio_feature features[] = {{"mount-tag", 0, 0, 1}};
static uint8_t *tx, *rx;
static phys_bytes tx_phys, rx_phys;
static int queues, mounted;
static uint32_t msize = P9_MSIZE, next_fid = 1;
static uint16_t tag;
static struct node nodes[NODE_MAX], *root;
static dev_t mount_dev;

static uint16_t
get16(const uint8_t *p)
{
	return (uint16_t)p[0] | (uint16_t)p[1]<<8;
}
static uint32_t
get32(const uint8_t *p)
{
	return (uint32_t)get16(p) | (uint32_t)get16(p+2)<<16;
}
static uint64_t
get64(const uint8_t *p)
{
	return (uint64_t)get32(p) | (uint64_t)get32(p+4)<<32;
}
static void
put16(uint8_t *p, uint16_t v)
{
	p[0]=(uint8_t)v; p[1]=(uint8_t)(v>>8);
}
static void
put32(uint8_t *p, uint32_t v)
{
	put16(p,(uint16_t)v); put16(p+2,(uint16_t)(v>>16));
}
static void
put64(uint8_t *p, uint64_t v)
{
	put32(p,(uint32_t)v); put32(p+4,(uint32_t)(v>>32));
}

static void
stop_transport(void)
{
	if (device) {
		if (queues)
			virtio_free_queues(device);
		virtio_free_device(device);
		device = NULL;
	}
	queues = 0;
	if (tx) {
		free_contig(tx, P9_MSIZE);
		tx = NULL;
	}
	if (rx) {
		free_contig(rx, P9_MSIZE);
		rx = NULL;
	}
}

static int
protocol_fault(void)
{
	stop_transport();
	return EIO;
}

/* Linux wire errno is not the MINIX kernel errno ABI. Translate only
 * known values; never treat an arbitrary host value as a local result. */
static int
wire_error(uint32_t err)
{
	switch (err) {
	case 1: return EPERM;
	case 2: return ENOENT;
	case 5: return EIO;
	case 13: return EACCES;
	case 20: return ENOTDIR;
	case 21: return EISDIR;
	case 22: return EINVAL;
	case 28: return ENOSPC;
	case 30: return EROFS;
	case 95: return ENOTSUP;
	default: return EIO;
	}
}

static uint16_t
new_tag(void)
{
	if (++tag == NOTAG)
		tag = 0;
	return tag;
}

static uint32_t
new_fid(void)
{
	/* A fid is never reused in this session, even on failure. */
	if (next_fid == NOFID)
		return NOFID;
	return next_fid++;
}

static void
header(uint8_t type, uint16_t t, size_t n)
{
	put32(tx,(uint32_t)n);
	tx[4]=type;
	put16(tx+5,t);
}

/* Exact length and tag checks happen ahead of every decoder. */
static int
rpc(size_t len, uint8_t expected, uint16_t t, size_t *used)
{
	struct vumap_phys v[2];
	void *cookie;
	int r;

	if (!device)
		return EIO;
	if (len < 7 || len > msize || get32(tx) != len ||
	    get16(tx+5) != t)
		return EINVAL;
	memset(rx,0,msize);
	v[0]=(struct vumap_phys){tx_phys,len};
	v[1]=(struct vumap_phys){rx_phys|1,msize};
	r=virtio_to_queue(device,P9_QUEUE,v,2,&tag);
	if (r != OK)
		return r;
	for (unsigned i=0;i<WAIT_POLLS;i++) {
		if (virtio_from_queue(device,P9_QUEUE,&cookie,used)==OK)
			goto completed;
		micro_delay(1000);
	}
	stop_transport();
	return ETIMEDOUT;
completed:
	(void)virtio_had_irq(device);
	virtio_irq_enable(device);
	if (cookie!=&tag || *used<7 || *used>msize ||
	    get32(rx)!=*used || get16(rx+5)!=t)
		return protocol_fault();
	if (rx[4]==RLERROR) {
		if (*used!=11 || !get32(rx+7))
			return protocol_fault();
		return wire_error(get32(rx+7));
	}
	if (rx[4]!=expected)
		return protocol_fault();
	return OK;
}

static int
clunk(uint32_t fid)
{
	size_t used;
	int r;
	uint16_t t;

	if (!device || fid==NOFID)
		return OK;
	t=new_tag();
	header(TCLUNK,t,11);
	put32(tx+7,fid);
	r=rpc(11,RCLUNK,t,&used);
	if (r!=OK || used!=7)
		return protocol_fault();
	return OK;
}

static int
walk(uint32_t from, uint32_t to, const char *name, uint64_t *path)
{
	size_t len=name?strlen(name):0, n=17+(name?2+len:0), used;
	int r;
	uint16_t t;

	if (!device)
		return EIO;
	if (name && (!len || len>NAME_MAX || strchr(name,'/') ||
	    !strcmp(name,".") || !strcmp(name,"..")))
		return EINVAL;
	t=new_tag();
	header(TWALK,t,n);
	put32(tx+7,from); put32(tx+11,to); put16(tx+15,name?1:0);
	if (name) {
		put16(tx+17,(uint16_t)len);
		memcpy(tx+19,name,len);
	}
	r=rpc(n,RWALK,t,&used);
	if (r!=OK)
		return r;
	if (name && used==9 && get16(rx+7)==0)
		return ENOENT;
	if (used!=9+(name?13:0) || get16(rx+7)!=(name?1:0))
		return protocol_fault();
	if (name)
		*path=get64(rx+14);
	return OK;
}

static int
getattr(uint32_t fid, uint64_t path, struct fsdriver_node *vfs,
    struct virtio_9p_metadata *meta)
{
	struct virtio_9p_file_summary summary;
	uint16_t t;
	size_t n, used;
	int r;

	if (!device)
		return EIO;
	t=new_tag();
	if (virtio_9p_getattr_request(tx,msize,msize,t,fid,&n)!=OK)
		return EIO;
	r=rpc(n,RGETATTR,t,&used);
	if (r!=OK)
		return r;
	if (virtio_9p_getattr_reply(rx,used,msize,t,meta)!=OK ||
	    meta->qid_path!=path || path==UINT64_MAX ||
	    virtio_9p_metadata_summary(meta,&summary)!=OK ||
	    !summary.mode_present || !summary.size_present ||
	    meta->size>INT64_MAX)
		return protocol_fault();
	if (summary.kind!=VIRTIO_9P_KIND_REGULAR &&
	    summary.kind!=VIRTIO_9P_KIND_DIRECTORY)
		return EACCES;
	if ((summary.kind==VIRTIO_9P_KIND_DIRECTORY) != !!(meta->qid_type&0x80) ||
	    (meta->qid_type&0x02))
		return protocol_fault();
	memset(vfs,0,sizeof(*vfs));
	vfs->fn_ino_nr=path+1; /* avoid inode zero and preserve identity */
	vfs->fn_mode=summary.kind==VIRTIO_9P_KIND_DIRECTORY ?
	    S_IFDIR|0500 : S_IFREG|0400;
	/* Intentionally root-owned, read-only view. No host UID authority,
	 * setuid/setgid bits, executable regular files, or device nodes. */
	vfs->fn_uid=0; vfs->fn_gid=0; vfs->fn_size=(off_t)meta->size;
	return OK;
}

static struct node *
find_node(ino_t ino)
{
	for (unsigned i=0;i<NODE_MAX;i++)
		if (nodes[i].used && nodes[i].vfs.fn_ino_nr==ino)
			return &nodes[i];
	return NULL;
}

static struct node *
new_node(void)
{
	for (unsigned i=0;i<NODE_MAX;i++)
		if (!nodes[i].used)
			return &nodes[i];
	return NULL;
}

static void
release_node(struct node *node)
{
	/* Parent references are independent of VFS refs. Release bottom-up
	 * and never remotely walk ".." out of the selected export. */
	while (node && node!=root && !node->refs && !node->children) {
		struct node *parent=node->parent;
		(void)clunk(node->openfid);
		(void)clunk(node->fid);
		memset(node,0,sizeof(*node));
		if (parent && parent->children)
			parent->children--;
		node=parent;
	}
}

static int start_transport(void);

static int
p9_mount(dev_t dev, unsigned int flags, struct fsdriver_node *vfs,
    unsigned int *res_flags)
{
	struct virtio_9p_metadata meta;
	uint32_t fid;
	uint16_t t;
	size_t n, used;
	uint64_t path;
	int r;

	if (!(flags&REQ_RDONLY) || (flags&REQ_ISROOT))
		return EROFS;
	if (mounted)
		return EBUSY;
	if (!device && (r=start_transport())!=OK)
		return r;
	if (virtio_9p_version_request(tx,P9_MSIZE,P9_MSIZE,&n)!=OK)
		return EIO;
	r=rpc(n,RVERSION,NOTAG,&used);
	if (r!=OK)
		goto fail;
	if (virtio_9p_version_reply(rx,used,P9_MSIZE,&msize)!=OK) {
		r=EPROTO;
		goto fail;
	}
	fid=new_fid();
	if (fid==NOFID) {
		r=ENOSPC;
		goto fail;
	}
	t=new_tag();
	/* Tattach(fid, NOFID, "root", "", uid 0). Only the PCI mount tag
	 * selects the export; no caller-supplied host path is accepted. */
	header(TATTACH,t,27);
	put32(tx+7,fid); put32(tx+11,NOFID);
	put16(tx+15,4); memcpy(tx+17,"root",4);
	put16(tx+21,0); put32(tx+23,0);
	r=rpc(27,RATTACH,t,&used);
	if (r!=OK)
		goto fail;
	if (used!=20 || !(rx[7]&0x80)) {
		r=EPROTO;
		goto fail;
	}
	path=get64(rx+12);
	r=getattr(fid,path,vfs,&meta);
	if (r!=OK || !S_ISDIR(vfs->fn_mode)) {
		if (r==OK) r=ENOTDIR;
		goto fail;
	}
	root=&nodes[0];
	*root=(struct node){.used=1,.fid=fid,.openfid=NOFID,
	    .refs=1,.parent=NULL,.vfs=*vfs,.path=path};
	root->parent=root;
	mount_dev=dev;
	*res_flags=RES_64BIT;
	mounted=1;
	printf("virtio_9p: read-only export %s mounted\n",TAG_NAME);
	return OK;
fail:
	stop_transport();
	return r;
}

static void
p9_unmount(void)
{
	/* Close all known fids, then reset even if a clunk failed. */
	for (unsigned i=0;i<NODE_MAX;i++)
		if (nodes[i].used) {
			(void)clunk(nodes[i].openfid);
			(void)clunk(nodes[i].fid);
		}
	stop_transport();
	memset(nodes,0,sizeof(nodes));
	root=NULL;
	mounted=0;
}

static int
p9_lookup(ino_t dir_nr, char *name, struct fsdriver_node *vfs, int *is_mountpt)
{
	struct node *dir=find_node(dir_nr), *node;
	struct virtio_9p_metadata meta;
	struct fsdriver_node result;
	uint32_t fid;
	uint64_t path;
	int r;

	if (!device)
		return EIO;
	if (!dir || !S_ISDIR(dir->vfs.fn_mode))
		return ENOTDIR;
	if (!strcmp(name,".") || !strcmp(name,"..")) {
		node=!strcmp(name,".")?dir:dir->parent;
		goto found;
	}
	if (!*name || strlen(name)>NAME_MAX || strchr(name,'/'))
		return EINVAL;
	fid=new_fid();
	if (fid==NOFID)
		return ENOSPC;
	r=walk(dir->fid,fid,name,&path);
	if (r!=OK)
		return r;
	r=getattr(fid,path,&result,&meta);
	if (r!=OK) {
		(void)clunk(fid);
		return r;
	}
	node=find_node(result.fn_ino_nr);
	if (node) {
		if ((S_ISDIR(result.fn_mode) && node->parent!=dir) ||
		    (node->vfs.fn_mode&S_IFMT)!=(result.fn_mode&S_IFMT)) {
			(void)clunk(fid);
			return EIO;
		}
		if (clunk(fid)!=OK)
			return EIO;
		node->vfs=result;
	} else {
		node=new_node();
		if (!node) {
			(void)clunk(fid);
			return ENFILE;
		}
		*node=(struct node){.used=1,.fid=fid,.openfid=NOFID,
		    .parent=dir,.vfs=result,.path=path};
		dir->children++;
	}
found:
	if (node->refs==UINT_MAX)
		return EOVERFLOW;
	node->refs++;
	*vfs=node->vfs;
	*is_mountpt=0; /* no nested mount points in this profile */
	return OK;
}

static int
p9_putnode(ino_t ino, unsigned int count)
{
	struct node *node=find_node(ino);
	if (!node || !count || node->refs<count)
		return EINVAL;
	node->refs-=count;
	release_node(node);
	return OK;
}

static int
ensure_open(struct node *node)
{
	uint16_t t;
	uint32_t fid;
	size_t used;
	uint64_t path=0;
	int r;

	if (!device)
		return EIO;
	if (node->openfid!=NOFID)
		return OK;
	fid=new_fid();
	if (fid==NOFID)
		return ENOSPC;
	r=walk(node->fid,fid,NULL,&path); /* clone; retain walking fid */
	if (r!=OK)
		return r;
	t=new_tag();
	header(TLOPEN,t,15); put32(tx+7,fid); put32(tx+11,0); /* Linux O_RDONLY */
	r=rpc(15,RLOPEN,t,&used);
	if (r!=OK) {
		(void)clunk(fid);
		return r;
	}
	if (used!=24 || get64(rx+12)!=node->path)
		return protocol_fault();
	node->openfid=fid;
	node->iounit=get32(rx+20);
	return OK;
}

static int
read_rpc(struct node *node, uint64_t pos, size_t bytes, int directory,
    size_t *received)
{
	size_t used;
	uint16_t t;
	int r;

	if ((r=ensure_open(node))!=OK)
		return r;
	bytes=MIN(bytes,msize-11);
	if (node->iounit)
		bytes=MIN(bytes,node->iounit);
	if (!bytes)
		return EIO;
	t=new_tag();
	header(directory?TREADDIR:TREAD,t,23);
	put32(tx+7,node->openfid); put64(tx+11,pos);
	put32(tx+19,(uint32_t)bytes);
	r=rpc(23,directory?RREADDIR:RREAD,t,&used);
	if (r!=OK)
		return r;
	if (used<11 || get32(rx+7)!=used-11 || used-11>bytes)
		return protocol_fault();
	*received=used-11;
	return OK;
}

static ssize_t
p9_read(ino_t ino, struct fsdriver_data *data, size_t bytes, off_t pos,
    int call)
{
	struct node *node=find_node(ino);
	size_t n;
	int r;

	if (!device)
		return EIO;
	if (call!=FSC_READ || pos<0)
		return EINVAL;
	if (!node)
		return ENOENT;
	if (!S_ISREG(node->vfs.fn_mode))
		return EISDIR;
	if (!bytes)
		return 0;
	r=read_rpc(node,(uint64_t)pos,bytes,0,&n);
	if (r!=OK)
		return r;
	if (!n)
		return 0;
	r=fsdriver_copyout(data,0,rx+11,n);
	return r==OK?(ssize_t)n:r;
}

static ssize_t
p9_getdents(ino_t ino, struct fsdriver_data *data, size_t bytes, off_t *pos)
{
	struct node *node=find_node(ino);
	struct fsdriver_dentry dir;
	/* Native dirent records require suitable alignment. */
	union { struct dirent align; char data[1024]; } scratch;
	size_t n, off;
	uint64_t current, next, path;
	ssize_t r;

	if (!device)
		return EIO;
	if (!node || !S_ISDIR(node->vfs.fn_mode))
		return ENOTDIR;
	if (*pos<0)
		return EINVAL;
	if (!bytes)
		return 0;
	current=(uint64_t)*pos;
	r=read_rpc(node,current,msize-11,1,&n);
	if (r!=OK)
		return r;
	fsdriver_dentry_init(&dir,data,bytes,scratch.data,sizeof(scratch.data));
	for (off=0;off<n;) {
		const uint8_t *p=rx+11+off;
		uint16_t len;
		unsigned type;

		if (n-off<24)
			return protocol_fault();
		path=get64(p+5);
		next=get64(p+13);
		len=get16(p+22);
		if (!len || len>NAME_MAX || len>n-off-24 ||
		    memchr(p+24,0,len) || memchr(p+24,'/',len) ||
		    path==UINT64_MAX || next>INT64_MAX || !next || next==current)
			return protocol_fault();
		type=p[21]==4?DT_DIR:p[21]==8?DT_REG:DT_UNKNOWN;
		if (len==1 && p[24]=='.') {
			path=node->path; type=DT_DIR;
		} else if (len==2 && !memcmp(p+24,"..",2)) {
			path=node->parent->path; type=DT_DIR;
		}
		/* Non-regular entries may be listed as unknown; lookup rejects
		 * them. Never interpret host special node numbers or symlinks. */
		r=fsdriver_dentry_add(&dir,path+1,(const char*)p+24,len,type);
		if (r<0)
			return r;
		if (!r)
			break;
		current=next;
		off+=24+len;
	}
	r=fsdriver_dentry_finish(&dir);
	if (r>=0)
		*pos=(off_t)current;
	return r;
}

static int
p9_stat(ino_t ino, struct stat *st)
{
	struct node *node=find_node(ino);
	struct virtio_9p_metadata meta;
	struct fsdriver_node vfs;
	int r;
	if (!node)
		return ENOENT;
	r=getattr(node->fid,node->path,&vfs,&meta);
	if (r!=OK)
		return r;
	if ((vfs.fn_mode&S_IFMT)!=(node->vfs.fn_mode&S_IFMT))
		return protocol_fault();
	node->vfs=vfs;
	memset(st,0,sizeof(*st));
	st->st_dev=mount_dev;
	st->st_ino=vfs.fn_ino_nr;
	st->st_mode=vfs.fn_mode;
	st->st_uid=vfs.fn_uid; st->st_gid=vfs.fn_gid;
	st->st_size=vfs.fn_size;
	/* Avoid truncation of host metadata into native field widths. */
	if ((meta.valid&VIRTIO_9P_STAT_NLINK) && meta.nlink<=UINT32_MAX)
		st->st_nlink=(nlink_t)meta.nlink;
	if ((meta.valid&VIRTIO_9P_STAT_BLOCKS) &&
	    meta.blocks<=INT64_MAX && meta.blksize<=INT32_MAX) {
		st->st_blocks=(blkcnt_t)meta.blocks;
		st->st_blksize=(blksize_t)meta.blksize;
	}
	return OK;
}

/* VFS requires STATVFS immediately after READSUPER during mount.
 * Like VTreeFS, report only properties of this logical file system;
 * the backing host's capacity is neither known nor exported. fsdriver
 * supplies a zero-initialized result, so unavailable counts remain zero. */
static int
p9_statvfs(struct statvfs *st)
{
	if (!mounted)
		return EINVAL;
	if (!device)
		return EIO;
	st->f_flag=ST_RDONLY|ST_NOTRUNC;
	st->f_namemax=NAME_MAX;
	return OK;
}

static ssize_t
p9_write(ino_t UNUSED(ino), struct fsdriver_data *UNUSED(data),
    size_t UNUSED(bytes), off_t UNUSED(pos), int UNUSED(call))
{
	return EROFS;
}

static void
p9_other(const message *m, int status)
{
	if (device && is_ipc_notify(status) && m->m_source==HARDWARE) {
		(void)virtio_had_irq(device);
		virtio_irq_enable(device);
	}
}

static struct fsdriver table={
	.fdr_mount=p9_mount,.fdr_unmount=p9_unmount,.fdr_lookup=p9_lookup,
	.fdr_putnode=p9_putnode,.fdr_read=p9_read,.fdr_write=p9_write,
	.fdr_getdents=p9_getdents,.fdr_stat=p9_stat,.fdr_statvfs=p9_statvfs,
	.fdr_other=p9_other,
	/* No VM cache authority: use ordinary reads, not emulated mmap/PEEK. */
	.fdr_flags=FSDRIVER_NO_EMULATED_PEEK,
};

static int
start_transport(void)
{
	int r;
	msize=P9_MSIZE;
	next_fid=1;
	tag=0;
	device=virtio_setup_device(DEVICE_ID,"virtio_9p",features,1,1,0);
	if (!device)
		return ENODEV;
	/* Match only the explicitly selected, isolated read-only export. */
	if (!virtio_guest_supports(device,0) ||
	    virtio_sread16(device,0)!=sizeof(TAG_NAME)-1) {
		r=ENODEV;
		goto fail;
	}
	for (unsigned i=0;i<sizeof(TAG_NAME)-1;i++)
		if (virtio_sread8(device,2+i)!=(uint8_t)TAG_NAME[i]) {
			r=ENODEV;
			goto fail;
		}
	if ((r=virtio_alloc_queues(device,1))!=OK)
		goto fail;
	queues=1;
	tx=alloc_contig(P9_MSIZE,AC_ALIGN4K,&tx_phys);
	rx=alloc_contig(P9_MSIZE,AC_ALIGN4K,&rx_phys);
	if (!tx || !rx) {
		r=ENOMEM;
		goto fail;
	}
	if ((tx_phys|rx_phys)&1) {
		r=EINVAL;
		goto fail;
	}
	virtio_device_ready(device);
	virtio_irq_enable(device);
	return OK;
fail:
	stop_transport();
	return r;
}

static int
p9_init(int UNUSED(type), sef_init_info_t *UNUSED(info))
{
	return start_transport();
}

static void
p9_signal(int signo)
{
	/* libfsdriver exits once VFS has unmounted, not while references live. */
	if (signo==SIGTERM)
		fsdriver_terminate();
}

int
main(void)
{
	sef_setcb_init_fresh(p9_init);
	sef_setcb_signal_handler(p9_signal);
	sef_startup();
	fsdriver_task(&table);
	stop_transport();
	return OK;
}
