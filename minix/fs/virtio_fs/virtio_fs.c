/*
 * Read-only VirtIO-FS FUSE 7.23-7.31 client, MINIX BSD license.
 * One modern PCI device, one request queue, one high priority queue.
 * No DAX, mutation, credential delegation, notification or writeback.
 */
#include <minix/service.h>
#include <minix/fsdriver.h>
#include <minix/virtio.h>
#include <minix/vfsif.h>
#include <sys/stat.h>
#include <sys/dirent.h>
#include "virtio_fs_core.h"

#define DEVICE_ID 26
#define HIPRIO 0
#define REQUEST 1
#define BUFFER_SIZE 65536U
#define IN_HEADER 40U
#define OUT_HEADER 16U
#define WAIT_POLLS 5000U
#define MAX_NODES 256U
#define TAG_NAME "minix-ro"
#define ROOT_ID UINT64_C(1)
#define MINOR 31U

enum {
	F_LOOKUP=1,F_FORGET=2,F_GETATTR=3,F_OPEN=14,F_READ=15,
	F_RELEASE=18,F_INIT=26,F_OPENDIR=27,F_READDIR=28,F_RELEASEDIR=29,
	F_DESTROY=38
};

struct node {
	int used,opened;
	uint64_t id,generation,nlookup,fh;
	unsigned refs,children;
	struct node *parent;
	struct fsdriver_node vfs;
};
static struct virtio_device *device;
static uint8_t *tx,*rx;
static phys_bytes tx_phys,rx_phys;
static int queues,mounted;
static uint64_t unique;
static struct node nodes[MAX_NODES],*root;
static dev_t mount_dev;

static uint32_t get32(const uint8_t *p)
{
	return (uint32_t)p[0] | (uint32_t)p[1]<<8 |
	    (uint32_t)p[2]<<16 | (uint32_t)p[3]<<24;
}
static uint64_t get64(const uint8_t *p)
{
	return (uint64_t)get32(p) | (uint64_t)get32(p+4)<<32;
}
static void put32(uint8_t *p,uint32_t v)
{
	for (unsigned i=0;i<4;i++) p[i]=(uint8_t)(v>>(i*8));
}
static void put64(uint8_t *p,uint64_t v)
{
	put32(p,(uint32_t)v);put32(p+4,(uint32_t)(v>>32));
}
static void stop_transport(void)
{
	if (device) {
		if (queues) virtio_free_queues(device);
		virtio_free_device(device);
		device=NULL;
	}
	queues=0;
	if (tx) { free_contig(tx,BUFFER_SIZE);tx=NULL; }
	if (rx) { free_contig(rx,BUFFER_SIZE);rx=NULL; }
}
static int fault_at(const char *stage)
{
	printf("virtio_fs: protocol failure at %s\n",stage);
	stop_transport();
	return EIO;
}
#define fault() fault_at(__func__)
/* Linux errno is signed negative on the wire, not a local errno. */
static int wire_error(uint32_t v)
{
	switch (UINT32_C(0)-v) {
	case 1:return EPERM;
	case 2:return ENOENT;
	case 5:return EIO;
	case 9:return EBADF;
	case 12:return ENOMEM;
	case 13:return EACCES;
	case 20:return ENOTDIR;
	case 21:return EISDIR;
	case 22:return EINVAL;
	case 28:return ENOSPC;
	case 30:return EROFS;
	case 38:return ENOSYS;
	case 95:return ENOTSUP;
	case 116:return ESTALE;
	default:return EIO;
	}
}
static int prepare(unsigned op,uint64_t id,size_t body)
{
	if (!device) return EIO;
	if (unique==UINT64_MAX || body>BUFFER_SIZE-IN_HEADER)
		return fault();
	memset(tx,0,IN_HEADER+body);
	put32(tx,IN_HEADER+body);put32(tx+4,op);
	put64(tx+8,++unique);put64(tx+16,id);
	/* Fixed root-only local view, not caller-provided credentials. */
	return OK;
}
static int submit(unsigned queue,size_t body,size_t reply_capacity,size_t *received)
{
	struct vumap_phys v[2];
	void *cookie;
	size_t used=0;
	int result,reply=reply_capacity!=0;
	if (!device) return EIO;
	if (reply && (reply_capacity<OUT_HEADER || reply_capacity>BUFFER_SIZE || !received))
		return EINVAL;
	v[0]=(struct vumap_phys){tx_phys,IN_HEADER+body};
	v[1]=(struct vumap_phys){rx_phys|1,reply_capacity};
	if (reply) memset(rx,0,BUFFER_SIZE);
	result=virtio_to_queue(device,queue,v,reply?2:1,&unique);
	if (result!=OK) return result;
	for (unsigned i=0;i<WAIT_POLLS;i++) {
		if (virtio_from_queue(device,queue,&cookie,&used)==OK)
			goto complete;
		micro_delay(1000);
	}
	stop_transport();
	return ETIMEDOUT;
complete:
	(void)virtio_had_irq(device);virtio_irq_enable(device);
	if (cookie!=&unique) return fault_at("completion cookie");
	if (!reply)
		return used==0?OK:fault_at("no-reply completion");
	if (used<OUT_HEADER || used>reply_capacity) {
		printf("virtio_fs: completion bytes=%zu capacity=%zu\n",used,reply_capacity);
		return fault_at("completion length");
	}
	if (get32(rx)!=used || get64(rx+8)!=unique) {
		printf("virtio_fs: reply header bytes=%u used=%zu id-match=%d\n",
		    get32(rx),used,get64(rx+8)==unique);
		return fault_at("reply header");
	}
	if (get32(rx+4)) {
		uint32_t err=get32(rx+4);
		if (used!=OUT_HEADER || err<UINT32_MAX-4094U)
			return fault_at("error reply header");
		result=wire_error(err);
		if (result==EIO)
			printf("virtio_fs: FUSE reply op=%u errno=%u\n",
			    get32(tx+4),UINT32_C(0)-err);
		return result;
	}
	*received=used-OUT_HEADER;
	return OK;
}
static int request(size_t body,size_t *received)
{
	return submit(REQUEST,body,BUFFER_SIZE,received);
}
static int forget(uint64_t id,uint64_t count)
{
	int r;
	if (!device || !count) return OK;
	if ((r=prepare(F_FORGET,id,8))!=OK) return r;
	put64(tx+IN_HEADER,count);
	r=submit(HIPRIO,8,0,NULL);
	/* Losing a forget is a session lifetime fault, not success. */
	return r==OK?OK:fault();
}
static int attr_decode(const uint8_t *p,struct fsdriver_node *vfs,struct stat *st)
{
	uint64_t ino=get64(p),size=get64(p+8),blocks=get64(p+16);
	uint32_t mode=get32(p+60),kind=mode&0170000;
	if (!ino || size>INT64_MAX) return fault();
	if (kind!=0040000 && kind!=0100000) return EACCES;
	memset(vfs,0,sizeof(*vfs));
	vfs->fn_ino_nr=ino;vfs->fn_size=(off_t)size;
	vfs->fn_mode=kind==0040000?S_IFDIR|0500:S_IFREG|0400;
	if (st) {
		memset(st,0,sizeof(*st));
		st->st_dev=mount_dev;st->st_ino=ino;st->st_mode=vfs->fn_mode;
		st->st_size=(off_t)size;st->st_nlink=get32(p+64);
		if (blocks<=INT64_MAX)st->st_blocks=(blkcnt_t)blocks;
		if (get32(p+80)<=INT32_MAX)st->st_blksize=(blksize_t)get32(p+80);
	}
	return OK;
}
static int getattr(uint64_t id,struct fsdriver_node *vfs,struct stat *st)
{
	size_t n;
	int r;
	if ((r=prepare(F_GETATTR,id,16))!=OK) return r;
	if ((r=request(16,&n))!=OK) return r;
	if (n!=104) return fault();
	return attr_decode(rx+OUT_HEADER+16,vfs,st);
}
static struct node *find(ino_t ino)
{
	for (unsigned i=0;i<MAX_NODES;i++)
		if (nodes[i].used && nodes[i].vfs.fn_ino_nr==ino)return &nodes[i];
	return NULL;
}
static struct node *find_id(uint64_t id)
{
	for (unsigned i=0;i<MAX_NODES;i++)
		if (nodes[i].used && nodes[i].id==id)return &nodes[i];
	return NULL;
}
static struct node *new_node(void)
{
	for (unsigned i=0;i<MAX_NODES;i++)if (!nodes[i].used)return &nodes[i];
	return NULL;
}
static int close_node(struct node *node)
{
	size_t n;
	int r;
	if (!device || !node->opened)return OK;
	if ((r=prepare(S_ISDIR(node->vfs.fn_mode)?F_RELEASEDIR:F_RELEASE,node->id,24))!=OK)
		return r;
	put64(tx+IN_HEADER,node->fh);
	if ((r=request(24,&n))!=OK || n!=0)return fault();
	node->opened=0;
	return OK;
}
static void release_node(struct node *node)
{
	while (node && node!=root && !node->refs && !node->children) {
		struct node *parent=node->parent;
		(void)close_node(node);
		(void)forget(node->id,node->nlookup);
		memset(node,0,sizeof(*node));
		if (parent && parent->children)parent->children--;
		node=parent;
	}
}
static int start_transport(void)
{
	uint8_t config[VIRTIO_FS_CONFIG_BYTES],check[VIRTIO_FS_CONFIG_BYTES];
	struct virtio_fs_config_metadata info;
	int r;
	unique=0;
	device=virtio_setup_device(DEVICE_ID,"virtio_fs",NULL,0,1,0);
	if (!device)return ENODEV;
	if (!virtio_is_modern(device)) { r=ENOTSUP;goto fail; }
	/* Reject an unstable configuration snapshot and nonmatching tags. */
	for (unsigned i=0;i<sizeof(config);i++)config[i]=virtio_sread8(device,i);
	for (unsigned i=0;i<sizeof(check);i++)check[i]=virtio_sread8(device,i);
	if (memcmp(config,check,sizeof(config)) ||
	    virtio_fs_config_decode(config,sizeof(config),&info)!=OK ||
	    info.tag_length!=sizeof(TAG_NAME)-1 ||
	    memcmp(info.tag,TAG_NAME,sizeof(TAG_NAME)-1) ||
	    info.num_request_queues!=1) { r=ENODEV;goto fail; }
	if ((r=virtio_alloc_queues(device,2))!=OK)goto fail;
	queues=1;
	tx=alloc_contig(BUFFER_SIZE,AC_ALIGN4K,&tx_phys);
	rx=alloc_contig(BUFFER_SIZE,AC_ALIGN4K,&rx_phys);
	if (!tx || !rx) { r=ENOMEM;goto fail; }
	if ((tx_phys|rx_phys)&1) { r=EINVAL;goto fail; }
	virtio_device_ready(device);virtio_irq_enable(device);
	return OK;
fail:
	stop_transport();
	return r;
}
static int fs_mount(dev_t dev,unsigned flags,struct fsdriver_node *vfs,unsigned *res)
{
	uint32_t minor;
	size_t n;
	int r;
	if (!(flags&REQ_RDONLY) || (flags&REQ_ISROOT))return EROFS;
	if (mounted)return EBUSY;
	if (!device && (r=start_transport())!=OK)return r;
	if ((r=prepare(F_INIT,0,16))!=OK)goto fail;
	put32(tx+IN_HEADER,VIRTIO_FS_FUSE_MAJOR);put32(tx+IN_HEADER+4,MINOR);
	if ((r=request(16,&n))!=OK)goto fail;
	if ((r=virtio_fs_init_negotiate(rx,n+OUT_HEADER,unique,MINOR,&minor))!=OK)
		goto fail;
	printf("virtio_fs: negotiated FUSE 7.%u (no optional flags)\n",minor);
	if ((r=getattr(ROOT_ID,vfs,NULL))!=OK)goto fail;
	if (!S_ISDIR(vfs->fn_mode)) { r=ENOTDIR;goto fail; }
	root=&nodes[0];
	*root=(struct node){.used=1,.id=ROOT_ID,.refs=1,.vfs=*vfs,.parent=root};
	mount_dev=dev;*res=RES_64BIT;mounted=1;
	printf("virtio_fs: read-only export %s mounted\n",TAG_NAME);
	return OK;
fail:
	stop_transport();return r;
}
static void fs_unmount(void)
{
	size_t n;
	for (unsigned i=0;i<MAX_NODES;i++)if (nodes[i].used) {
		(void)close_node(&nodes[i]);
		(void)forget(nodes[i].id,nodes[i].nlookup);
	}
	if (device && prepare(F_DESTROY,0,0)==OK)
		(void)request(0,&n);
	stop_transport();memset(nodes,0,sizeof(nodes));mounted=0;root=NULL;
}
static int fs_lookup(ino_t ino,char *name,struct fsdriver_node *vfs,int *mountpt)
{
	struct node *dir=find(ino),*node,*by_id;
	struct fsdriver_node got;
	uint64_t id,gen;
	size_t len,n;
	int r;
	if (!device)return EIO;
	if (!dir || !S_ISDIR(dir->vfs.fn_mode))return ENOTDIR;
	if (!strcmp(name,".") || !strcmp(name,"..")) {
		node=!strcmp(name,".")?dir:dir->parent;
		goto found;
	}
	len=strlen(name);
	if (!len || len>NAME_MAX || strchr(name,'/'))return EINVAL;
	if ((r=prepare(F_LOOKUP,dir->id,len+1))!=OK)return r;
	memcpy(tx+IN_HEADER,name,len+1);
	if ((r=request(len+1,&n))!=OK)return r;
	if (n!=128)return fault();
	id=get64(rx+OUT_HEADER);gen=get64(rx+OUT_HEADER+8);
	if (!id)return ENOENT; /* negative lookup */
	if (id==ROOT_ID)return fault();
	r=attr_decode(rx+OUT_HEADER+40,&got,NULL);
	if (r!=OK) { (void)forget(id,1);return r; }
	node=find(got.fn_ino_nr);by_id=find_id(id);
	/* Never replace a live identity on reused/colliding host inode. */
	if (node || by_id) {
		if (!node || node!=by_id || node->generation!=gen ||
		    (node->vfs.fn_mode&S_IFMT)!=(got.fn_mode&S_IFMT) ||
		    (S_ISDIR(got.fn_mode) && node->parent!=dir) ||
		    node->nlookup==UINT64_MAX || node->refs==UINT_MAX) {
			printf("virtio_fs: lookup identity or reference mismatch\n");
			(void)forget(id,1);return EIO;
		}
		node->nlookup++;node->vfs=got;
	} else {
		node=new_node();
		if (!node) { (void)forget(id,1);return ENFILE; }
		*node=(struct node){.used=1,.id=id,.generation=gen,
		    .nlookup=1,.vfs=got,.parent=dir};
		dir->children++;
	}
found:
	if (node->refs==UINT_MAX)return EOVERFLOW;
	node->refs++;*vfs=node->vfs;*mountpt=0;return OK;
}
static int fs_putnode(ino_t ino,unsigned count)
{
	struct node *node=find(ino);
	if (!node || !count || node->refs<count)return EINVAL;
	node->refs-=count;release_node(node);return OK;
}
static int ensure_open(struct node *node)
{
	size_t n;
	int r;
	if (!device)return EIO;
	if (node->opened)return OK;
	if ((r=prepare(S_ISDIR(node->vfs.fn_mode)?F_OPENDIR:F_OPEN,node->id,8))!=OK)return r;
	/* Linux O_RDONLY, no creation or truncation flags. */
	if ((r=request(8,&n))!=OK)return r;
	if (n!=16)return fault();
	node->fh=get64(rx+OUT_HEADER);node->opened=1;
	return OK;
}
static int read_rpc(struct node *node,uint64_t pos,size_t bytes,int directory,size_t *n)
{
	int r;
	if ((r=ensure_open(node))!=OK)return r;
	bytes=MIN(bytes,BUFFER_SIZE-OUT_HEADER);
	if ((r=prepare(directory?F_READDIR:F_READ,node->id,40))!=OK)return r;
	put64(tx+IN_HEADER,node->fh);put64(tx+IN_HEADER+8,pos);
	put32(tx+IN_HEADER+16,bytes);
	/* Bound the device-writable payload to the FUSE read size.
	 * virtiofsd 1.10.0 may consume the entire final writable slice
	 * in its readv path; never offer more than the requested data. */
	if ((r=submit(REQUEST,40,OUT_HEADER+bytes,n))!=OK)return r;
	if (*n>bytes) {
		printf("virtio_fs: read reply bytes=%zu request=%zu\n",*n,bytes);
		return fault_at("read reply length");
	}
	return OK;
}
static ssize_t fs_read(ino_t ino,struct fsdriver_data *data,size_t bytes,off_t pos,int call)
{
	struct node *node=find(ino);size_t n;int r;
	if (!device)return EIO;
	if (call!=FSC_READ || pos<0)return EINVAL;
	if (!node)return ENOENT;
	if (!S_ISREG(node->vfs.fn_mode))return EISDIR;
	if (!bytes)return 0;
	if ((r=read_rpc(node,pos,bytes,0,&n))!=OK) {
		printf("virtio_fs: read RPC status=%d offset=%llu request=%zu\n",
		    r,(unsigned long long)pos,bytes);
		return r;
	}
	if (!n)return 0;
	r=fsdriver_copyout(data,0,rx+OUT_HEADER,n);
	if (r!=OK)
		printf("virtio_fs: read copy status=%d offset=%llu bytes=%zu\n",
		    r,(unsigned long long)pos,n);
	return r==OK?(ssize_t)n:r;
}
static ssize_t fs_getdents(ino_t ino,struct fsdriver_data *data,size_t bytes,off_t *pos)
{
	struct node *node=find(ino);
	struct fsdriver_dentry dir;
	union {struct dirent align;char data[1024];} scratch;
	uint64_t current,next,entry_ino;
	size_t n,off,record;uint32_t len,type;ssize_t r;
	if (!device)return EIO;
	if (!node || !S_ISDIR(node->vfs.fn_mode))return ENOTDIR;
	if (*pos<0)return EINVAL;
	if (!bytes)return 0;
	current=(uint64_t)*pos;
	if ((r=read_rpc(node,current,BUFFER_SIZE-OUT_HEADER,1,&n))!=OK)return r;
	fsdriver_dentry_init(&dir,data,bytes,scratch.data,sizeof(scratch.data));
	for (off=0;off<n;) {
		const uint8_t *p=rx+OUT_HEADER+off;
		if (n-off<24)return fault();
		entry_ino=get64(p);next=get64(p+8);len=get32(p+16);type=get32(p+20);
		if (!entry_ino || !len || len>NAME_MAX || len>n-off-24 ||
		    memchr(p+24,0,len) || memchr(p+24,'/',len) ||
		    !next || next>INT64_MAX || next==current)return fault();
		record=(24+len+7)&~(size_t)7;
		if (record>n-off)return fault();
		type=type==4?DT_DIR:type==8?DT_REG:DT_UNKNOWN;
		if (len==1 && p[24]=='.') { entry_ino=node->vfs.fn_ino_nr;type=DT_DIR; }
		else if (len==2 && !memcmp(p+24,"..",2)) { entry_ino=node->parent->vfs.fn_ino_nr;type=DT_DIR; }
		r=fsdriver_dentry_add(&dir,entry_ino,(const char*)p+24,len,type);
		if (r<0)return r;
		if (!r)break;
		current=next;off+=record;
	}
	r=fsdriver_dentry_finish(&dir);
	if (r>=0)*pos=(off_t)current;
	return r;
}
static int fs_stat(ino_t ino,struct stat *st)
{
	struct node *node=find(ino);struct fsdriver_node got;int r;
	if (!node)return ENOENT;
	if ((r=getattr(node->id,&got,st))!=OK) {
		printf("virtio_fs: stat getattr status=%d\n",r);
		return r;
	}
	if (got.fn_ino_nr!=ino || (got.fn_mode&S_IFMT)!=(node->vfs.fn_mode&S_IFMT))
		return fault_at("stat identity");
	node->vfs=got;return OK;
}
/* VFS requires STATVFS after READSUPER. Report only local read-only
 * metadata; fsdriver initializes unavailable capacity counts to zero. */
static int fs_statvfs(struct statvfs *st)
{
	if (!mounted)return EINVAL;
	if (!device)return EIO;
	st->f_flag=ST_RDONLY|ST_NOTRUNC;
	st->f_namemax=NAME_MAX;
	return OK;
}
static ssize_t fs_write(ino_t UNUSED(ino),struct fsdriver_data *UNUSED(data),
    size_t UNUSED(bytes),off_t UNUSED(pos),int UNUSED(call))
{
	return EROFS;
}
static void fs_other(const message *m,int status)
{
	if (device && is_ipc_notify(status) && m->m_source==HARDWARE) {
		(void)virtio_had_irq(device);virtio_irq_enable(device);
	}
}
static struct fsdriver table={
	.fdr_mount=fs_mount,.fdr_unmount=fs_unmount,.fdr_lookup=fs_lookup,
	.fdr_putnode=fs_putnode,.fdr_read=fs_read,.fdr_write=fs_write,
	.fdr_getdents=fs_getdents,.fdr_stat=fs_stat,.fdr_statvfs=fs_statvfs,.fdr_other=fs_other,
	.fdr_flags=FSDRIVER_NO_EMULATED_PEEK
};
static int fs_init(int UNUSED(type),sef_init_info_t *UNUSED(info))
{
	return start_transport();
}
static void fs_signal(int signo)
{
	if (signo==SIGTERM)fsdriver_terminate();
}
int main(void)
{
	sef_setcb_init_fresh(fs_init);
	sef_setcb_signal_handler(fs_signal);
	sef_startup();
	fsdriver_task(&table);
	stop_transport();
	return OK;
}
