/* Exercise actual VFS callbacks with a strict deterministic wire peer.
 * This is a host fixture, not a guest/QEMU or kernel grant test. */
#define main virtio_9p_service_main
#include "../minix/fs/virtio_9p/virtio_9p.c"
#undef main
static struct virtio_device mock_dev;
static unsigned reset_count, alloc_count, ready, pending, timeout, bad_tag;
static unsigned bad_mount, bad_dir, calls, clunks;
static void *completion;
static size_t response_len;
static unsigned fids[1024];
#define BLOCK_BYTES 12600U
static const char block_line[] = "minix-virtio-9p-ordinary-block-0123456789\n";
static uint8_t block_byte(size_t pos) { return block_line[pos % (sizeof(block_line)-1)]; }

struct virtio_device *
virtio_setup_device(unsigned id,const char *name,void *feat,int n,int dev,int indirect)
{
	assert(id==9 && !strcmp(name,"virtio_9p") && feat && n==1 && dev==1 && indirect==0);
	assert(!ready && !pending && !alloc_count);
	memset(fids,0,sizeof(fids));
	return &mock_dev;
}
int virtio_guest_supports(struct virtio_device *d,int bit) { assert(d==&mock_dev);return bit==0; }
uint16_t virtio_sread16(struct virtio_device *d,int off) { assert(d==&mock_dev && off==0); return 8; }
uint8_t virtio_sread8(struct virtio_device *d,int off) { assert(d==&mock_dev && off>=2 && off<10); return bad_mount?'x':TAG_NAME[off-2]; }
int virtio_alloc_queues(struct virtio_device *d,int n) { assert(d==&mock_dev && n==1);return OK; }
void virtio_device_ready(struct virtio_device *d) { assert(d==&mock_dev);ready=1; }
void virtio_free_queues(struct virtio_device *d) { assert(d==&mock_dev);pending=ready=0;reset_count++; }
void virtio_free_device(struct virtio_device *d) { assert(d==&mock_dev && !pending);ready=0; }
void virtio_irq_enable(struct virtio_device *d) { assert(d==&mock_dev); }
int virtio_had_irq(struct virtio_device *d) { assert(d==&mock_dev);return 1; }
void micro_delay(unsigned us) { assert(us==1000); }
void *alloc_contig(size_t n,int flags,phys_bytes *p) { void *buf=malloc(n);assert(buf && flags==AC_ALIGN4K);*p=(uintptr_t)buf;alloc_count++;return buf; }
void free_contig(void *p,size_t n) { assert(!ready && !pending && n==P9_MSIZE && alloc_count);free(p);alloc_count--; }

static void qid(uint8_t *p,unsigned file) { p[0]=file==1?0x80:file==3?0x02:0;put32(p+1,0);put64(p+5,UINT64_C(0x100000000)+file); }
static void response(uint8_t *p,unsigned type,size_t n,const uint8_t *in) {
	put32(p,n);p[4]=type;put16(p+5,get16(in+5)+(bad_tag?1:0));response_len=n;
}
static size_t dirent_wire(uint8_t *p,unsigned file,unsigned cookie,const char *n) {
	size_t k=strlen(n);qid(p,file);put64(p+13,cookie);p[21]=file==1?4:file==3?10:8;put16(p+22,k);memcpy(p+24,n,k);return 24+k;
}
int virtio_to_queue(struct virtio_device *d,int q,struct vumap_phys *v,size_t n,void *cookie) {
	assert(d==&mock_dev && q==0 && n==2 && ready && !pending);
	assert(!(v[0].vp_addr&1) && (v[1].vp_addr&1));
	const uint8_t *in=(const uint8_t *)(uintptr_t)v[0].vp_addr;
	uint8_t *out=(uint8_t *)(uintptr_t)(v[1].vp_addr&~(phys_bytes)1);
	unsigned fid=0,file=0;
	size_t len=v[0].vp_size;
	assert(len==get32(in) && len>=7 && v[1].vp_size>=4096);
	calls++;pending=1;completion=cookie;
	if (timeout) return OK;
	if (in[4]!=TVERSION) { fid=get32(in+7);assert(fid<1024);file=fids[fid]; }
	switch(in[4]) {
	case TVERSION:
		assert(len==21 && get16(in+5)==NOTAG && !memcmp(in+13,"9P2000.L",8));
		response(out,RVERSION,21,in);put32(out+7,4096);put16(out+11,8);memcpy(out+13,"9P2000.L",8);break;
	case TATTACH:
		assert(len==27 && get32(in+11)==NOFID && !memcmp(in+17,"root",4) && !get16(in+21) && !get32(in+23));
		assert(!file);fids[fid]=1;response(out,RATTACH,20,in);qid(out+7,1);break;
	case TGETATTR:
		assert(file && len==19 && get64(in+11)==VIRTIO_9P_METADATA_MASK);
		response(out,RGETATTR,160,in);put64(out+7,VIRTIO_9P_METADATA_MASK);qid(out+15,file);
		put32(out+28,file==1?0040777:file==3?0120777:0106777);
		put32(out+32,123);put32(out+36,123);put64(out+40,1);put64(out+56,file==1?0:file==4?BLOCK_BYTES:5);
		put64(out+64,4096);put64(out+72,1);break;
	case TWALK: {
		unsigned nf=get32(in+11);assert(file && nf<1024 && !fids[nf]);
		if (!get16(in+15)) { assert(len==17);fids[nf]=file;response(out,RWALK,9,in);put16(out+7,0);break; }
		assert(file==1 && get16(in+15)==1 && len==19U+get16(in+17));
		if (len==23 && !memcmp(in+19,"file",4)) file=2;
		else if (len==23 && !memcmp(in+19,"link",4)) file=3;
		else if (len==25 && !memcmp(in+19,"blocks",6)) file=4;
		else { response(out,RLERROR,11,in);put32(out+7,2);break; }
		fids[nf]=file;response(out,RWALK,22,in);put16(out+7,1);qid(out+9,file);break;
	}
	case TLOPEN:
		assert(file && len==15 && !get32(in+11));response(out,RLOPEN,24,in);qid(out+7,file);put32(out+20,0);break;
	case TREAD: {
		assert((file==2 || file==4) && len==23);
		uint64_t pos=get64(in+11);size_t count=get32(in+19),bytes=file==4?BLOCK_BYTES:5;
		size_t k=pos>=bytes?0:MIN(count,bytes-(size_t)pos);
		assert(count<=4096-11 && k<=v[1].vp_size-11);
		response(out,RREAD,11+k,in);put32(out+7,k);
		if(file==4)for(size_t i=0;i<k;i++)out[11+i]=block_byte((size_t)pos+i);
		else if(k)memcpy(out+11,"hello"+pos,k);
		break;
	}
	case TREADDIR: {
		assert(file==1 && len==23);
		uint64_t pos=get64(in+11);size_t k=0;
		if(pos==0)k+=dirent_wire(out+11+k,1,1,".");
		if(pos<=1)k+=dirent_wire(out+11+k,1,2,"..");
		if(pos<=2)k+=dirent_wire(out+11+k,2,3,"file");
		if(pos<=3)k+=dirent_wire(out+11+k,3,4,"link");
		if(bad_dir && k)put16(out+11+22,UINT16_MAX);
		assert(k<=get32(in+19));response(out,RREADDIR,11+k,in);put32(out+7,k);break;
	}
	case TCLUNK: assert(file && len==11);clunks++;fids[fid]=0;response(out,RCLUNK,7,in);break;
	default: assert(!"unexpected mutation or protocol operation");
	}
	return OK;
}
int virtio_from_queue(struct virtio_device *d,int q,void **cookie,size_t *used) {
	assert(d==&mock_dev && q==0 && pending);
	if(timeout)return ENOENT;
	*cookie=completion;*used=response_len;pending=0;return OK;
}
int fsdriver_copyout(const struct fsdriver_data *data,size_t off,const void *p,size_t n) {
	assert(off<=data->size && n<=data->size-off);memcpy(data->ptr+off,p,n);return OK;
}
void fsdriver_dentry_init(struct fsdriver_dentry *d,const struct fsdriver_data *data,size_t bytes,char *buf,size_t sz) {
	*d=(struct fsdriver_dentry){.data=data,.data_size=bytes,.buf=buf,.buf_size=sz};
}
ssize_t fsdriver_dentry_add(struct fsdriver_dentry *d,ino_t i,const char *n,size_t k,unsigned type) {
	assert(i>UINT32_MAX && type<=DT_REG);
	if(k+1>d->data_size-d->data_off)return 0;
	memcpy(d->data->ptr+d->data_off,n,k);d->data->ptr[d->data_off+k]='\n';d->data_off+=k+1;return 1;
}
ssize_t fsdriver_dentry_finish(struct fsdriver_dentry *d) { return d->data_off; }

int main(void) {
	struct fsdriver_node r,f,x,b;
	unsigned flags=0;int mp;
	char buf[128]={0};
	struct fsdriver_data data={.ptr=buf,.size=sizeof(buf)};
	struct stat st;
	struct statvfs sv;
	unsigned before;
	off_t pos=0;
	bad_mount=1;assert(p9_init(0,NULL)==ENODEV && !alloc_count);bad_mount=0;
	assert(p9_init(0,NULL)==OK);
	assert(p9_mount(0,0,&r,&flags)==EROFS && !calls);
	assert(p9_mount(0,REQ_RDONLY|REQ_ISROOT,&r,&flags)==EROFS && !calls);
	assert(table.fdr_statvfs != NULL);
	assert(table.fdr_flags==FSDRIVER_NO_EMULATED_PEEK && table.fdr_peek==NULL);
	memset(&sv,0,sizeof(sv));
	assert(table.fdr_statvfs(&sv)==EINVAL);
	assert(p9_mount(0,REQ_RDONLY,&r,&flags)==OK && flags==RES_64BIT && S_ISDIR(r.fn_mode));
	before=calls;
	assert(table.fdr_statvfs(&sv)==OK && calls==before);
	assert(sv.f_flag==(ST_RDONLY|ST_NOTRUNC) && sv.f_namemax==NAME_MAX);
	assert(!sv.f_blocks && !sv.f_bfree && !sv.f_bavail && !sv.f_files && !sv.f_ffree);
	assert(p9_lookup(r.fn_ino_nr,"..",&x,&mp)==OK && x.fn_ino_nr==r.fn_ino_nr && !mp);
	assert(p9_putnode(x.fn_ino_nr,1)==OK);
	assert(p9_lookup(r.fn_ino_nr,"file",&f,&mp)==OK && !mp);
	assert(f.fn_uid==0 && f.fn_gid==0 && f.fn_mode==(S_IFREG|0400));
	assert(p9_read(f.fn_ino_nr,&data,5,0,FSC_READ)==5 && !memcmp(buf,"hello",5));
	assert(p9_read(f.fn_ino_nr,&data,2,2,FSC_READ)==2 && !memcmp(buf,"ll",2));
	assert(p9_read(f.fn_ino_nr,&data,5,5,FSC_READ)==0);
	assert(p9_stat(f.fn_ino_nr,&st)==OK && st.st_size==5 && st.st_ino==f.fn_ino_nr);
	assert(p9_lookup(r.fn_ino_nr,"blocks",&b,&mp)==OK && !mp);
	assert(p9_stat(b.fn_ino_nr,&st)==OK && st.st_size==BLOCK_BYTES);
	uint8_t block_buf[4096];size_t offset=0;
	struct fsdriver_data block_data={.ptr=(char *)block_buf,.size=sizeof(block_buf)};
	while(offset<BLOCK_BYTES){
		memset(block_buf,0xaa,sizeof(block_buf));
		ssize_t n=p9_read(b.fn_ino_nr,&block_data,sizeof(block_buf),(off_t)offset,FSC_READ);
		assert(n==(ssize_t)MIN((size_t)(4096-11),BLOCK_BYTES-offset));
		for(size_t i=0;i<(size_t)n;i++)assert(block_buf[i]==block_byte(offset+i));
		for(size_t i=(size_t)n;i<sizeof(block_buf);i++)assert(block_buf[i]==0xaa);
		offset+=(size_t)n;
	}
	assert(offset==BLOCK_BYTES && p9_read(b.fn_ino_nr,&block_data,sizeof(block_buf),(off_t)offset,FSC_READ)==0);
	before=calls;
	assert(p9_read(b.fn_ino_nr,&block_data,sizeof(block_buf),0,FSC_PEEK)==EINVAL && calls==before);
	assert(p9_putnode(b.fn_ino_nr,1)==OK && !find_node(b.fn_ino_nr));
	assert(p9_write(f.fn_ino_nr,&data,1,0,FSC_WRITE)==EROFS);
	assert(p9_lookup(r.fn_ino_nr,"link",&x,&mp)==EACCES);
	assert(p9_lookup(r.fn_ino_nr,"missing",&x,&mp)==ENOENT);
	assert(p9_lookup(r.fn_ino_nr,"a/b",&x,&mp)==EINVAL);
	assert(p9_getdents(r.fn_ino_nr,&data,3,&pos)==2 && pos==1);
	memset(buf,0,sizeof(buf));
	assert(p9_getdents(r.fn_ino_nr,&data,sizeof(buf),&pos)==13 && pos==4 && !memcmp(buf,"..\nfile\nlink\n",13));
	assert(p9_getdents(r.fn_ino_nr,&data,sizeof(buf),&pos)==0);
	assert(p9_putnode(f.fn_ino_nr,1)==OK && !find_node(f.fn_ino_nr));
	p9_unmount();assert(!alloc_count && !pending && !device && clunks>=4);
	assert(table.fdr_statvfs(&sv)==EINVAL);
	assert(p9_mount(0,REQ_RDONLY,&r,&flags)==OK);pos=0;before=calls;
	memset(&sv,0,sizeof(sv));
	assert(table.fdr_statvfs(&sv)==OK && calls==before && sv.f_flag==(ST_RDONLY|ST_NOTRUNC));
	bad_dir=1;
	assert(p9_getdents(r.fn_ino_nr,&data,sizeof(buf),&pos)==EIO && !device && !alloc_count && !pos);
	bad_dir=0;p9_unmount();
	assert(p9_mount(0,REQ_RDONLY,&r,&flags)==OK);
	bad_tag=1;assert(p9_lookup(r.fn_ino_nr,"file",&f,&mp)==EIO && !device && !alloc_count);
	bad_tag=0;p9_unmount();
	assert(p9_mount(0,REQ_RDONLY,&r,&flags)==OK);
	timeout=1;assert(p9_lookup(r.fn_ino_nr,"file",&f,&mp)==ETIMEDOUT && !device && !alloc_count);
	timeout=0;p9_unmount();assert(reset_count==4);
	puts("PASS: actual 9P service mount, directory cookies, lookup, metadata, read, deny mutations, fid lifetime, reset on corrupt/timeout");
	return 0;
}
