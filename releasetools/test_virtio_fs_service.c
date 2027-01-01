/* Host fixture exercises actual filesystem callbacks and FUSE DMA frames;
 * no claim of virtiofsd, guest VFS, PCI or grant qualification. */
#define main virtio_fs_service_main
#include "../minix/fs/virtio_fs/virtio_fs.c"
#undef main
static struct virtio_device mock_dev;
static unsigned reset_count,alloc_count,ready,pending,timeout,bad_unique,bad_dir,bad_tag;
static unsigned lookup_count[5],open_count[5],forgets,releases,destroyed,calls;
static const char block_line[]="minix-virtio-fs-ordinary-block-0123456789\n";
#define BLOCK_BYTES ((sizeof(block_line)-1)*300U)
static size_t block_read_limit,last_read_request,last_read_capacity;
static int bad_read_completion;
static void *completion;
static size_t response_len;
static uint64_t handled_unique;

struct virtio_device *virtio_setup_device(unsigned id,const char *name,void *feat,int n,int dev,int skip) {
	assert(id==26 && !strcmp(name,"virtio_fs") && !feat && !n && dev==1 && !skip);
	assert(!ready && !pending && !alloc_count);
	memset(lookup_count,0,sizeof(lookup_count));memset(open_count,0,sizeof(open_count));
	handled_unique=0;
	return &mock_dev;
}
int virtio_is_modern(struct virtio_device *d) { assert(d==&mock_dev);return 1; }
uint8_t virtio_sread8(struct virtio_device *d,int off) {
	assert(d==&mock_dev && off>=0 && off<40);
	if(off<8)return bad_tag?'x':TAG_NAME[off];
	return off==36?1:0;
}
int virtio_alloc_queues(struct virtio_device *d,int n) { assert(d==&mock_dev && n==2);return OK; }
void virtio_device_ready(struct virtio_device *d) { assert(d==&mock_dev);ready=1; }
void virtio_free_queues(struct virtio_device *d) { assert(d==&mock_dev);pending=ready=0;reset_count++; }
void virtio_free_device(struct virtio_device *d) { assert(d==&mock_dev && !pending);ready=0; }
void virtio_irq_enable(struct virtio_device *d) { assert(d==&mock_dev); }
int virtio_had_irq(struct virtio_device *d) { assert(d==&mock_dev);return 1; }
void micro_delay(unsigned us) { assert(us==1000); }
void *alloc_contig(size_t n,int flags,phys_bytes *p) { void *buf=malloc(n);assert(buf && flags==AC_ALIGN4K);*p=(uintptr_t)buf;alloc_count++;return buf; }
void free_contig(void *p,size_t n) { assert(!ready && !pending && n==BUFFER_SIZE && alloc_count);free(p);alloc_count--; }

static uint32_t server_minor=38, server_flags;
static uint64_t host_ino(unsigned id) { return UINT64_C(0x200000000)+id; }
static void attr(uint8_t *p,unsigned id) {
	put64(p,host_ino(id));put64(p+8,id==1?0:id==4?BLOCK_BYTES:5);put64(p+16,1);
	put32(p+60,id==1?0040777:id==3?0120777:0106777);
	put32(p+64,1);put32(p+68,1234);put32(p+72,1234);put32(p+80,4096);
}
static void response(uint8_t *p,size_t n,uint32_t err) {
	put32(p,OUT_HEADER+n);put32(p+4,err);
	put64(p+8,handled_unique+(bad_unique?1:0));
	response_len=OUT_HEADER+n;
}
static size_t dirent_wire(uint8_t *p,unsigned id,unsigned cookie,const char *name) {
	size_t k=strlen(name),record=(24+k+7)&~(size_t)7;
	put64(p,host_ino(id));put64(p+8,cookie);put32(p+16,k);
	put32(p+20,id==1?4:id==3?10:8);memcpy(p+24,name,k);return record;
}
int virtio_to_queue(struct virtio_device *d,int q,struct vumap_phys *v,size_t n,void *cookie) {
	assert(d==&mock_dev && (q==REQUEST || q==HIPRIO) && n==(q==HIPRIO?1U:2U) && ready && !pending);
	const uint8_t *in=(const uint8_t *)(uintptr_t)v[0].vp_addr;
	assert(!(v[0].vp_addr&1) && get32(in)==v[0].vp_size && v[0].vp_size>=IN_HEADER);
	assert(get64(in+8)==++handled_unique && !get32(in+24) && !get32(in+28));
	unsigned id=get64(in+16),op=get32(in+4);
	size_t len=v[0].vp_size-IN_HEADER;
	in+=IN_HEADER;
	assert(id<=4);
	calls++;pending=1;completion=cookie;
	if(timeout)return OK;
	if(q==HIPRIO) {
		assert(op==F_FORGET && id>1 && len==8);
		uint64_t count=get64(in);assert(count && count<=lookup_count[id]);
		lookup_count[id]-=count;forgets+=count;response_len=0;return OK;
	}
	assert(v[1].vp_addr&1);
	uint8_t *out=(uint8_t *)(uintptr_t)(v[1].vp_addr&~(phys_bytes)1);
	size_t capacity=v[1].vp_size;
	assert(capacity>=OUT_HEADER && capacity<=BUFFER_SIZE);
	if(op!=F_READ && op!=F_READDIR)assert(capacity==BUFFER_SIZE);
	uint8_t *body=out+OUT_HEADER;
	switch(op) {
	case F_INIT:
		assert(id==0 && len==16 && get32(in)==7 && get32(in+4)==31 && !get32(in+12));
		response(out,64,0);put32(body,7);put32(body+4,server_minor);
		put32(body+12,server_flags);put32(body+20,65536);break;
	case F_GETATTR:
		assert(id && len==16 && (id==1 || lookup_count[id]));
		response(out,104,0);attr(body+16,id);break;
	case F_LOOKUP:
		assert(id==1 && len>1 && in[len-1]==0);
		if(!strcmp((const char*)in,"file"))id=2;
		else if(!strcmp((const char*)in,"link"))id=3;
		else if(!strcmp((const char*)in,"blocks"))id=4;
		else { response(out,0,UINT32_C(0)-2);break; }
		lookup_count[id]++;
		response(out,128,0);put64(body,id);put64(body+8,1);attr(body+40,id);break;
	case F_OPEN: case F_OPENDIR:
		assert((op==F_OPEN?(id==2||id==4):id==1) && len==8 && !get32(in));
		open_count[id]++;response(out,16,0);put64(body,100+id);break;
	case F_READ: {
		assert((id==2||id==4) && open_count[id] && len==40 && get64(in)==100+id);
		uint64_t pos=get64(in+8);
		size_t max=get32(in+16),file_size=id==4?BLOCK_BYTES:5;
		/* Model virtiofsd 1.10.0's ordinary readv path: it can
		 * consume the whole final writable slice, not just max. */
		size_t limit=id==4?capacity-OUT_HEADER:MIN(max,capacity-OUT_HEADER);
		size_t k=pos>=file_size?0:MIN(limit,(size_t)(file_size-pos));
		assert(max>0 && max<=BUFFER_SIZE-OUT_HEADER);
		last_read_request=max;last_read_capacity=capacity;
		if(id==4 && block_read_limit)k=MIN(k,block_read_limit);
		response(out,k,0);
		if(id==4) {
			for(size_t i=0;i<k;i++)body[i]=block_line[(pos+i)%(sizeof(block_line)-1)];
		} else if(k)memcpy(body,"hello"+pos,k);
		/* Only report an invalid length; never write outside the
		 * advertised buffer, even in this rejected-completion test. */
		if(bad_read_completion)response_len=capacity+1;
		break;
	}
	case F_READDIR: {
		assert(id==1 && open_count[id] && len==40 && get64(in)==101);
		uint64_t pos=get64(in+8);size_t k=0;
		if(pos==0)k+=dirent_wire(body+k,1,1,".");
		if(pos<=1)k+=dirent_wire(body+k,1,2,"..");
		if(pos<=2)k+=dirent_wire(body+k,2,3,"file");
		if(pos<=3)k+=dirent_wire(body+k,3,4,"link");
		if(bad_dir && k)put32(body+16,UINT32_MAX);
		assert(k<=get32(in+16) && k<=capacity-OUT_HEADER);
		response(out,k,0);break;
	}
	case F_RELEASE:case F_RELEASEDIR:
		assert(id && open_count[id] && len==24 && get64(in)==100+id && !get32(in+8));
		open_count[id]--;releases++;response(out,0,0);break;
	case F_DESTROY:
		assert(!id && !len && !lookup_count[2] && !lookup_count[3] && !lookup_count[4] &&
		    !open_count[1] && !open_count[2] && !open_count[4]);
		destroyed++;response(out,0,0);break;
	default:assert(!"unexpected mutation or protocol operation");
	}
	assert((op==F_READ && bad_read_completion) || response_len<=capacity);
	return OK;
}
int virtio_from_queue(struct virtio_device *d,int q,void **cookie,size_t *used) {
	assert(d==&mock_dev && (q==REQUEST||q==HIPRIO) && pending);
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
	assert(table.fdr_flags==FSDRIVER_NO_EMULATED_PEEK && !table.fdr_peek && !table.fdr_bpeek);
	struct fsdriver_node r,f,x;
	unsigned flags=0;int mp;
	char buf[128]={0};
	struct fsdriver_data data={.ptr=buf,.size=sizeof(buf)};
	struct stat st;off_t pos=0;
	struct statvfs sv;unsigned before;
	bad_tag=1;assert(fs_init(0,NULL)==ENODEV && !alloc_count);bad_tag=0;
	assert(fs_init(0,NULL)==OK);
	assert(fs_mount(0,0,&r,&flags)==EROFS && !calls);
	assert(fs_mount(0,REQ_RDONLY|REQ_ISROOT,&r,&flags)==EROFS && !calls);
	assert(table.fdr_statvfs != NULL);
	memset(&sv,0,sizeof(sv));
	assert(table.fdr_statvfs(&sv)==EINVAL && !calls);
	assert(fs_mount(0,REQ_RDONLY,&r,&flags)==OK && flags==RES_64BIT && S_ISDIR(r.fn_mode));
	before=calls;
	assert(table.fdr_statvfs(&sv)==OK && calls==before);
	assert(sv.f_flag==(ST_RDONLY|ST_NOTRUNC) && sv.f_namemax==NAME_MAX);
	assert(!sv.f_blocks && !sv.f_bfree && !sv.f_bavail && !sv.f_files && !sv.f_ffree);
	assert(fs_lookup(r.fn_ino_nr,"..",&x,&mp)==OK && x.fn_ino_nr==r.fn_ino_nr && !mp);
	assert(fs_putnode(x.fn_ino_nr,1)==OK);
	assert(fs_lookup(r.fn_ino_nr,"file",&f,&mp)==OK && !mp);
	assert(fs_lookup(r.fn_ino_nr,"file",&x,&mp)==OK && x.fn_ino_nr==f.fn_ino_nr);
	assert(lookup_count[2]==2 && f.fn_mode==(S_IFREG|0400));
	assert(fs_putnode(x.fn_ino_nr,1)==OK && lookup_count[2]==2);
	assert(fs_read(f.fn_ino_nr,&data,5,0,FSC_READ)==5 && !memcmp(buf,"hello",5));
	assert(fs_read(f.fn_ino_nr,&data,2,2,FSC_READ)==2 && !memcmp(buf,"ll",2));
	assert(fs_read(f.fn_ino_nr,&data,5,5,FSC_READ)==0);
	assert(fs_stat(f.fn_ino_nr,&st)==OK && st.st_size==5 && st.st_ino==f.fn_ino_nr);
	assert(fs_write(f.fn_ino_nr,&data,1,0,FSC_WRITE)==EROFS);
	assert(fs_lookup(r.fn_ino_nr,"link",&x,&mp)==EACCES && !lookup_count[3]);
	assert(fs_lookup(r.fn_ino_nr,"missing",&x,&mp)==ENOENT);
	assert(fs_lookup(r.fn_ino_nr,"a/b",&x,&mp)==EINVAL);
	assert(fs_getdents(r.fn_ino_nr,&data,3,&pos)==2 && pos==1);
	memset(buf,0,sizeof(buf));
	assert(fs_getdents(r.fn_ino_nr,&data,sizeof(buf),&pos)==13 && pos==4 && !memcmp(buf,"..\nfile\nlink\n",13));
	assert(fs_getdents(r.fn_ino_nr,&data,sizeof(buf),&pos)==0);
	assert(fs_putnode(f.fn_ino_nr,1)==OK && !find(f.fn_ino_nr) && !lookup_count[2]);
	fs_unmount();assert(!alloc_count && !pending && !device && forgets==3 && releases==2 && destroyed==1);
	assert(table.fdr_statvfs(&sv)==EINVAL);
	assert(fs_mount(0,REQ_RDONLY,&r,&flags)==OK);pos=0;bad_dir=1;
	assert(fs_getdents(r.fn_ino_nr,&data,sizeof(buf),&pos)==EIO && !device && !alloc_count && !pos);
	before=calls;
	assert(table.fdr_statvfs(&sv)==EIO && calls==before);
	bad_dir=0;fs_unmount();
	assert(fs_mount(0,REQ_RDONLY,&r,&flags)==OK);
	bad_unique=1;assert(fs_lookup(r.fn_ino_nr,"file",&f,&mp)==EIO && !device && !alloc_count);
	bad_unique=0;fs_unmount();
	assert(fs_mount(0,REQ_RDONLY,&r,&flags)==OK);
	timeout=1;assert(fs_lookup(r.fn_ino_nr,"file",&f,&mp)==ETIMEDOUT && !device && !alloc_count);
	timeout=0;fs_unmount();assert(reset_count==4);
	server_minor=27;
	assert(fs_mount(0,REQ_RDONLY,&r,&flags)==OK);
	fs_unmount();assert(!alloc_count && !device);
	server_minor=38;server_flags=1;
	assert(fs_mount(0,REQ_RDONLY,&r,&flags)==EPROTO && !device && !alloc_count);
	server_flags=0;server_minor=22;
	assert(fs_mount(0,REQ_RDONLY,&r,&flags)==ENOTSUP && !device && !alloc_count);
	server_minor=42;
	assert(fs_mount(0,REQ_RDONLY,&r,&flags)==ENOTSUP && !device && !alloc_count);

	/* Exercise the same 12600-byte ordinary file as the guest fixture. */
	server_minor=38;
	assert(fs_mount(0,REQ_RDONLY,&r,&flags)==OK);
	assert(fs_lookup(r.fn_ino_nr,"blocks",&f,&mp)==OK && f.fn_size==BLOCK_BYTES);
	assert(fs_stat(f.fn_ino_nr,&st)==OK && st.st_size==BLOCK_BYTES && st.st_ino==f.fn_ino_nr);
	static char blockbuf[BUFFER_SIZE];
	struct fsdriver_data bd={.ptr=blockbuf,.size=sizeof(blockbuf)};
	/* Reproduce the CI request against the backend's ordinary readv path. */
	assert(fs_read(f.fn_ino_nr,&bd,4096,0,FSC_READ)==4096);
	assert(last_read_request==4096 && last_read_capacity==OUT_HEADER+4096);
	for(size_t i=0;i<4096;i++)assert(blockbuf[i]==block_line[i%(sizeof(block_line)-1)]);
	/* An ordinary short read must not be mistaken for an error or EOF. */
	block_read_limit=1024;
	assert(fs_read(f.fn_ino_nr,&bd,4096,0,FSC_READ)==1024);
	for(size_t i=0;i<1024;i++)assert(blockbuf[i]==block_line[i%(sizeof(block_line)-1)]);
	block_read_limit=0;
	assert(fs_read(f.fn_ino_nr,&bd,4096,1024,FSC_READ)==4096);
	for(size_t i=0;i<4096;i++)assert(blockbuf[i]==block_line[(1024+i)%(sizeof(block_line)-1)]);
	/* Buffered multi-block read with normal short final block and exact EOF. */
	for(size_t off=0;off<BLOCK_BYTES;) {
		size_t expected=MIN(4096U,BLOCK_BYTES-off);
		assert(fs_read(f.fn_ino_nr,&bd,4096,off,FSC_READ)==(ssize_t)expected);
		for(size_t i=0;i<expected;i++)
			assert(blockbuf[i]==block_line[(off+i)%(sizeof(block_line)-1)]);
		off+=expected;
	}
	assert(fs_read(f.fn_ino_nr,&bd,4096,BLOCK_BYTES,FSC_READ)==0);
	assert(fs_read(f.fn_ino_nr,&bd,sizeof(blockbuf),0,FSC_READ)==BLOCK_BYTES);
	assert(last_read_request==BUFFER_SIZE-OUT_HEADER && last_read_capacity==BUFFER_SIZE);
	for(size_t i=0;i<BLOCK_BYTES;i++)assert(blockbuf[i]==block_line[i%(sizeof(block_line)-1)]);
	assert(fs_putnode(f.fn_ino_nr,1)==OK && !lookup_count[4] && !find(f.fn_ino_nr));
	fs_unmount();assert(!alloc_count && !pending && !device);

	/* Reject invalid capacities before queue submission, and an
	 * over-capacity completion before inspecting/copying its payload. */
	assert(fs_mount(0,REQ_RDONLY,&r,&flags)==OK);
	before=calls;
	size_t untouched=99;
	assert(submit(REQUEST,0,OUT_HEADER-1,&untouched)==EINVAL);
	assert(submit(REQUEST,0,BUFFER_SIZE+1,&untouched)==EINVAL);
	assert(submit(REQUEST,0,OUT_HEADER,NULL)==EINVAL);
	assert(calls==before && untouched==99 && device);
	assert(fs_lookup(r.fn_ino_nr,"blocks",&f,&mp)==OK);
	bad_read_completion=1;
	memset(blockbuf,0xa5,sizeof(blockbuf));
	assert(fs_read(f.fn_ino_nr,&bd,4096,0,FSC_READ)==EIO && !device && !alloc_count);
	for(size_t i=0;i<sizeof(blockbuf);i++)assert((uint8_t)blockbuf[i]==0xa5);
	bad_read_completion=0;fs_unmount();
	assert(fs_mount(0,REQ_RDONLY,&r,&flags)==OK);
	fs_unmount();assert(!alloc_count && !pending && !device);

	puts("PASS: actual VirtIO-FS bounded FUSE replies, multi-block/short/EOF read, stat, directory, release, destroy, reset and timeout");
	return 0;
}
