/* Host fixture uses actual SCSI CDB/response parsing, grant bounce path,
 * and device lifecycle, with deterministic memory-backed transport. */
#include "virtio-scsi-fixture/blockdriver.h"
#define main scsi_service_main
#include "../minix/drivers/storage/virtio_scsi/virtio_scsi.c"
#undef main

static uint8_t disk[128*1024], user[64*1024];
static uint8_t reqbuf[REQ_SIZE] __attribute__((aligned(4096)));
static uint8_t rspbuf[RESP_SIZE] __attribute__((aligned(4096)));
static uint8_t datbuf[BOUNCE_SIZE] __attribute__((aligned(4096)));
static struct virtio_device fake;
static int reset, active, submissions, reads, writes, flushes, fua, announced;
static int pending_timeout, fail_status, fail_grant, bad_length, short_data, cap16;
static int total_write_length;
static unsigned delays, allocs, frees;
static size_t actual_used;
static void *submitted_cookie;

struct virtio_device *virtio_setup_device(unsigned id,const char *name,
    void *f,int n,int threads,int skip)
{
	assert(id==8 && !strcmp(name,"virtio_scsi") && !f && !n && threads==1 && !skip);
	reset=0; return &fake;
}
int virtio_alloc_queues(struct virtio_device *d,int n) { assert(d==&fake && n==3); return OK; }
void virtio_free_queues(struct virtio_device *d) { assert(d==&fake); active=0; reset=1; }
void virtio_free_device(struct virtio_device *d) { assert(d==&fake && reset); }
void virtio_device_ready(struct virtio_device *d) { assert(d==&fake); }
void virtio_irq_enable(struct virtio_device *d) { assert(d==&fake && !reset); }
int virtio_had_irq(struct virtio_device *d) { assert(d==&fake); return 1; }
int virtio_is_modern(struct virtio_device *d) { assert(d==&fake); return 1; }
uint32_t virtio_sread32(struct virtio_device *d,int off)
{
	assert(d==&fake);
	switch(off) {case 0:return 1;case 4:return 128;case 8:return 64;
	case 20:return SENSE_SIZE;case 24:return CDB_SIZE;default:abort();}
}
uint16_t virtio_sread16(struct virtio_device *d,int off)
{ assert(d==&fake && off==30); return 255; }
void *alloc_contig(size_t n,int flags,phys_bytes *p)
{
	assert(flags==AC_ALIGN4K);
	void *buf=n==REQ_SIZE?reqbuf:n==RESP_SIZE?rspbuf:n==BOUNCE_SIZE?datbuf:NULL;
	assert(buf); *p=(phys_bytes)buf; allocs++; return buf;
}
void free_contig(void *p,size_t n)
{ assert(reset && !active && ((p==reqbuf&&n==REQ_SIZE)||(p==rspbuf&&n==RESP_SIZE)||(p==datbuf&&n==BOUNCE_SIZE))); frees++; }
void *explicit_memset(void *p,int c,size_t n)
{ volatile unsigned char *ptr=p; for(size_t i=0;i<n;i++) ptr[i]=(unsigned char)c; return p; }
static uint64_t be64_load(const uint8_t *p)
{ uint64_t v=0; for(unsigned i=0;i<8;i++) v=(v<<8)|p[i]; return v; }
static uint32_t be32_load(const uint8_t *p)
{ return (uint32_t)be64_load((const uint8_t[8]){0,0,0,0,p[0],p[1],p[2],p[3]}); }
int virtio_to_queue(struct virtio_device *d,int q,struct vumap_phys *v,size_t n,void *cookie)
{
	assert(d==&fake && q==2 && !active && (n==2||n==3));
	assert(v[0].vp_addr==(phys_bytes)reqbuf && v[0].vp_size==REQ_SIZE);
	assert(reqbuf[0]==1 && reqbuf[1]==0);
	const uint8_t *cdb=reqbuf+19;
	int writing=cdb[0]==0x8a;
	size_t rsp_index=writing?2:1, data_index=writing?1:2;
	assert(v[rsp_index].vp_addr==((phys_bytes)rspbuf|1) && v[rsp_index].vp_size==RESP_SIZE);
	size_t bytes=n==3?v[data_index].vp_size:0;
	if(bytes) assert(v[data_index].vp_addr==((phys_bytes)datbuf|(writing?0:1)) && bytes<=BOUNCE_SIZE);
	memset(rspbuf,0,sizeof(rspbuf));
	active=1; submissions++; submitted_cookie=cookie;
	actual_used=RESP_SIZE+(!writing||total_write_length?bytes:0);
	if(fail_status) { rspbuf[10]=2; rspbuf[0]=4; return OK; }
	if(short_data) { rspbuf[4]=1; return OK; }
	if(bad_length) { actual_used=RESP_HEADER-1; return OK; }
	if(pending_timeout) return OK;
	switch(cdb[0]){
	case 0x12: assert(bytes==36 && cdb[4]==36); memset(datbuf,0,bytes);datbuf[2]=6;datbuf[4]=31;break;
	case 0x00: assert(!bytes);break;
	case 0x25: assert(bytes==8);be32_store(datbuf,cap16?UINT32_MAX:sizeof(disk)/512-1);be32_store(datbuf+4,512);break;
	case 0x9e: assert(cap16 && bytes==32 && cdb[1]==0x10 && be32_load(cdb+10)==32);
		be64_store(datbuf,sizeof(disk)/512-1);be32_store(datbuf+8,512);break;
	case 0x88: case 0x8a:{
		uint64_t lba=be64_load(cdb+2);
		assert(bytes==be32_load(cdb+10)*512 && lba<=sizeof(disk)/512 && bytes<=sizeof(disk)-lba*512);
		if(writing){ memcpy(disk+lba*512,datbuf,bytes); writes++; if(cdb[1]&8)fua++; }
		else {memcpy(datbuf,disk+lba*512,bytes);reads++;}
		break;}
	case 0x35: assert(!bytes);flushes++;break;
	default: abort();
	}
	return OK;
}
int virtio_from_queue(struct virtio_device *d,int q,void **cookie,size_t *len)
{
	assert(d==&fake && q==2);
	if(!active||pending_timeout) return -1;
	*cookie=submitted_cookie; *len=actual_used; active=0; return OK;
}
void micro_delay(unsigned n) { assert(n==1000); delays++; }
int sys_safecopyfrom(endpoint_t ep,cp_grant_id_t g,size_t off,vir_bytes dst,size_t n)
{
	assert(ep==42 && g==7 && off+n<=sizeof(user));
	if(fail_grant) return EFAULT;
	memcpy((void *)dst,user+off,n);return OK;
}
int sys_safecopyto(endpoint_t ep,cp_grant_id_t g,size_t off,vir_bytes src,size_t n)
{
	assert(ep==42&&g==7&&off+n<=sizeof(user));
	if(fail_grant)return EFAULT;
	memcpy(user+off,(void *)src,n);return OK;
}
void env_parse(const char *n,const char *fmt,int i,long *v,long min,long max)
{ assert((!strcmp(n,"target")||!strcmp(n,"instance"))&&!strcmp(fmt,"d")&&!i&&min==0&&max==255);*v=0; }
void blockdriver_announce(int type) { assert(type==0);announced++; }
void blockdriver_terminate(void) {}
void partition(struct blockdriver *t,int d,int style,int atapi)
{
	assert(t==&table&&!d&&style==P_PRIMARY&&!atapi);
	/* Actual SELF transfer, with a pointer above the legacy grant width
	 * on normal LP64 hosts. The common partition parser has its own tests. */
	uint8_t pt[512];
	iovec_t v={ (vir_bytes)pt, sizeof(pt) };
	assert(scsi_transfer(0,0,0,SELF,&v,1,0)==sizeof(pt));
	parts[1]=(struct device){512,1024};
}
static void restart(void)
{
	assert(!device && allocs==frees);
	open_count=dirty=terminating=0;
	assert(scsi_init(0,NULL)==OK);
	assert(capacity.bytes==sizeof(disk) && capacity.logical_block_size==512);
	assert(scsi_open(1,0)==OK);
}
int main(void)
{
	iovec_t v={7,1024};
	restart();
	for(size_t i=0;i<sizeof(user);i++)user[i]=(uint8_t)(i+118);
	assert(scsi_transfer(1,1,0,42,&v,1,BDEV_FORCEWRITE)==1024 && fua==1);
	assert(!memcmp(disk+512,user,1024));
	memset(user,0,1024);
	assert(scsi_transfer(1,0,0,42,&v,1,0)==1024);
	for(size_t i=0;i<1024;i++)assert(user[i]==(uint8_t)(i+118));
	assert(scsi_transfer(1,0,512,42,&v,1,0)==512);
	assert(scsi_transfer(1,0,1024,42,&v,1,0)==0);
	assert(scsi_transfer(1,0,1,42,&v,1,0)==EINVAL);
	assert(scsi_close(1)==OK && flushes==1);
	assert(scsi_open(0,0)==OK);
	v.iov_size=sizeof(user);
	for(size_t i=0;i<sizeof(user);i++)user[i]=(uint8_t)(i+23);
	assert(scsi_transfer(0,1,0,42,&v,1,0)==sizeof(user));
	assert(writes==3 && !memcmp(disk,user,sizeof(user)));
	memset(user,0,sizeof(user));
	assert(scsi_transfer(0,0,0,42,&v,1,0)==sizeof(user));
	assert(!memcmp(disk,user,sizeof(user)));
	/* QEMU includes the outgoing scatter/gather bytes in its used count.
	 * Verify the same ordinary write, readback and status handling. */
	total_write_length=1;
	v.iov_size=4096;
	for(size_t i=0;i<v.iov_size;i++)user[i]=(uint8_t)(i+42);
	assert(scsi_transfer(0,1,0,42,&v,1,0)==4096 && device);
	assert(!memcmp(disk,user,4096));
	memset(user,0,4096);
	assert(scsi_transfer(0,0,0,42,&v,1,0)==4096);
	assert(!memcmp(disk,user,4096));
	fail_status=1;
	assert(scsi_transfer(0,1,0,42,&v,1,0)==EIO && device);
	fail_status=0;
	short_data=1;
	assert(scsi_transfer(0,1,0,42,&v,1,0)==EIO && device);
	short_data=0;
	total_write_length=0;
	v.iov_size=512;int old=submissions;
	fail_grant=1;assert(scsi_transfer(0,1,0,42,&v,1,0)==EFAULT&&submissions==old);fail_grant=0;
    old=submissions; fail_status=1;
    assert(scsi_transfer(0,1,0,42,&v,1,0)==EIO && device && submissions==old+1 && dirty);
    fail_status=0;
	fail_status=1;assert(scsi_transfer(0,0,0,42,&v,1,0)==EIO);fail_status=0;
	short_data=1;assert(scsi_transfer(0,0,0,42,&v,1,0)==EIO && device);short_data=0;
	assert(scsi_ioctl(0,DIOCFLUSH,42,7,0)==OK&&flushes==2);
	bad_length=1;assert(scsi_transfer(0,0,0,42,&v,1,0)==EIO && !device && reset);bad_length=0;
	cap16=1;restart();
	pending_timeout=1;assert(scsi_transfer(0,0,0,42,&v,1,0)==ETIMEDOUT&&!device&&reset&&delays==WAIT_POLLS);
	pending_timeout=0;restart();
	assert(scsi_close(1)==OK);scsi_signal(SIGTERM);assert(!device&&allocs==frees && announced==3);
	puts("PASS: actual VirtIO-SCSI CDBs and disk transfer, capacity10/16, partition, FUA, flush, errors and timeout/reset (host fixture)");
	return 0;
}
