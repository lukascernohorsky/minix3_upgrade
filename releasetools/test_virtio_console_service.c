/* Host fixture exercising the real raw console's char-driver callbacks. */
#include "virtio-console-fixture/chardriver.h"
#define main console_service_main
#include "../minix/drivers/tty/virtio_console/virtio_console.c"
#undef main

static struct virtio_device fake;
static struct { int active, done; void *cookie; size_t len, capacity; } q[2];
static uint8_t buffers[2][CHUNK] __attribute__((aligned(4096)));
static uint8_t guest_rx[CHUNK], guest_tx[CHUNK];
static size_t allocs, frees;
static int reset, bad_copy, replies, reply_id, reply_result, selects, select_result;
static int announces, fail_alloc, fail_queue, fail_alarm, fail_post;
struct virtio_device *virtio_setup_device(unsigned id,const char *name,
    void *f,int n,int threads,int skip)
{
	assert(id==3 && !strcmp(name,"virtio_console") && !f && !n && threads==1 && !skip);
	reset=0; return &fake;
}
int virtio_alloc_queues(struct virtio_device *d,int n)
{ assert(d==&fake && n==2); return fail_queue?ENOMEM:OK; }
void virtio_device_ready(struct virtio_device *d) { assert(d==&fake); }
void virtio_free_queues(struct virtio_device *d)
{ assert(d==&fake); reset=1; memset(q,0,sizeof(q)); }
void virtio_free_device(struct virtio_device *d) { assert(d==&fake); }
int virtio_is_modern(struct virtio_device *d) { assert(d==&fake); return 1; }
void virtio_irq_enable(struct virtio_device *d) { assert(d==&fake && !reset); }
int virtio_had_irq(struct virtio_device *d) { assert(d==&fake); return q[0].done||q[1].done; }
void *alloc_contig(size_t n,int flags,phys_bytes *p)
{
	assert(n==CHUNK && flags==AC_ALIGN4K && allocs<2);
	if(fail_alloc && allocs==1) return NULL;
	*p=(phys_bytes)buffers[allocs]; return buffers[allocs++];
}
void free_contig(void *p,size_t n)
{ assert(reset && n==CHUNK && (p==buffers[0]||p==buffers[1])); frees++; }
int virtio_to_queue(struct virtio_device *d,int idx,struct vumap_phys *p,size_t n,void *cookie)
{
	assert(d==&fake && idx>=0 && idx<2 && n==1 && !q[idx].active);
	assert((p->vp_addr&1)==(idx==RXQ) && (p->vp_addr&~(phys_bytes)1)==(phys_bytes)buffers[idx]);
	assert(p->vp_size>0 && p->vp_size<=CHUNK);
	if(fail_post) return EAGAIN;
	q[idx].active=1; q[idx].cookie=cookie; q[idx].capacity=p->vp_size; return OK;
}
int virtio_from_queue(struct virtio_device *d,int idx,void **cookie,size_t *len)
{
	assert(d==&fake);
	if(!q[idx].done) return -1;
	assert(q[idx].active); *cookie=q[idx].cookie; *len=q[idx].len;
	q[idx].active=q[idx].done=0; return OK;
}
int sys_safecopyto(endpoint_t ep,cp_grant_id_t g,size_t off,vir_bytes src,size_t n)
{
	assert(ep==42 && g==7 && off==0 && n<=CHUNK);
	if(bad_copy) return EFAULT;
	memcpy(guest_rx,(void *)src,n); return OK;
}
int sys_safecopyfrom(endpoint_t ep,cp_grant_id_t g,size_t off,vir_bytes dst,size_t n)
{
	assert(ep==42 && g==7 && off==0 && n<=CHUNK);
	if(bad_copy) return EFAULT;
	memcpy((void *)dst,guest_tx,n); return OK;
}
int sys_setalarm(unsigned t,int abs) { assert(t==100 && !abs); return fail_alarm?EIO:OK; }
unsigned sys_hz(void) { return 100; }
void chardriver_announce(void) { announces++; }
void chardriver_reply_task(endpoint_t ep,cdev_id_t id,int r)
{ assert(ep==42); replies++; reply_id=id; reply_result=r; }
void chardriver_reply_select(endpoint_t ep,devminor_t m,int ops)
{ assert(ep==42 && m==0); selects++; select_result=ops; }
static void finish(int which,size_t n)
{
	assert(q[which].active);
	q[which].done=1; q[which].len=n;
}
static void restart(void)
{
	assert(device==NULL && allocs==frees);
	allocs=frees=0;
	assert(console_init(0,NULL)==OK);
	assert(q[RXQ].active && !q[TXQ].active);
}
int main(void)
{
	fail_queue=1; assert(console_init(0,NULL)==ENOMEM); fail_queue=0;
	fail_alloc=1; assert(console_init(0,NULL)==ENOMEM && allocs==frees);
	fail_alloc=0; allocs=frees=0;
	fail_alarm=1; assert(console_init(0,NULL)==EIO && allocs==frees);
	fail_alarm=0; allocs=frees=0;
	fail_post=1; assert(console_init(0,NULL)==EAGAIN && allocs==frees);
	fail_post=0;
	restart();
	assert(console_open(0,0,42)==OK && console_open(1,0,42)==ENXIO);
	assert(console_read(0,0,42,7,10,CDEV_NONBLOCK,1)==EAGAIN);
	assert(console_read(0,0,42,7,10,0,1)==EDONTREPLY);
	assert(console_cancel(0,42,2)==EDONTREPLY);
	assert(console_cancel(0,42,1)==EINTR);
	assert(console_read(0,0,42,7,10,0,3)==EDONTREPLY);
	assert(console_select(0,CDEV_OP_RD|CDEV_NOTIFY,42)==0);
	memcpy(buffers[RXQ],"hello console",13);
	finish(RXQ,13); console_intr(0);
	assert(replies==1 && reply_id==3 && reply_result==10 && !memcmp(guest_rx,"hello cons",10));
	assert(selects==1 && select_result==CDEV_OP_RD && core.rx.used==3);
	bad_copy=1; assert(console_read(0,0,42,7,3,0,4)==EFAULT && core.rx.used==3);
	bad_copy=0; assert(console_read(0,0,42,7,3,0,4)==3 && !memcmp(guest_rx,"ole",3));
	assert(q[RXQ].active);
	finish(RXQ,0); console_intr(0); assert(!q[RXQ].active);
	/* Empty RX waits for the alarm, even during normal read and TX activity. */
	assert(console_read(0,0,42,7,1,CDEV_NONBLOCK,12)==EAGAIN);
	assert(!q[RXQ].active);
	assert(console_write(0,0,42,7,1,0,13)==1);
	finish(TXQ,0); console_intr(0);
	assert(!q[RXQ].active && !q[TXQ].active);
	console_alarm(0); assert(q[RXQ].active);
	memset(guest_tx,0x53,CHUNK);
	assert(console_write(0,0,42,7,CHUNK,0,5)==CHUNK);
	assert(q[TXQ].active && !memcmp(buffers[TXQ],guest_tx,CHUNK));
	assert(console_write(0,0,42,7,1,CDEV_NONBLOCK,6)==EAGAIN);
	assert(console_write(0,0,42,7,8,0,7)==EDONTREPLY);
	assert(console_select(0,CDEV_OP_WR|CDEV_NOTIFY,42)==0);
	memset(guest_tx,0x20,8);
	finish(TXQ,0); console_intr(0);
	assert(replies==2 && reply_id==7 && reply_result==8 && q[TXQ].active);
	assert(q[TXQ].capacity==8 && !memcmp(buffers[TXQ],guest_tx,8));
	assert(selects==2 && select_result==CDEV_OP_WR);
	finish(TXQ,0); console_alarm(0); assert(!tx_pending);
	assert(console_write(0,0,42,7,CHUNK,0,8)==CHUNK);
	assert(console_write(0,0,42,7,1,0,9)==EDONTREPLY);
	assert(console_read(0,0,42,7,1,0,10)==EDONTREPLY);
	for(unsigned i=0;i<TX_TIMEOUT;i++) console_alarm(0);
	assert(device==NULL && reset && frees==2 && replies==4 && reply_result==EIO);
	restart(); finish(RXQ,CHUNK+1); console_intr(0); assert(device==NULL && reset);
	restart(); assert(console_write(0,0,42,7,1,0,11)==1);
	finish(TXQ,1); console_intr(0); assert(device==NULL && reset);
	restart(); finish(RXQ,0); console_intr(0); assert(!q[RXQ].active);
	console_stop(); assert(reset && frees==2);
	restart(); console_stop(); assert(reset && frees==2 && announces==5);
	puts("PASS: actual console RX/TX, grant I/O, backpressure, cancel/select, timeout and reset (host fixture)");
	return 0;
}
