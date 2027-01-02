/* Host-only fixture: actual service, entropy ingress, pool and staging
 * code; the queue and IPC endpoints are deterministic test doubles. */
#include "virtio-rng-fixture/host.h"
#define main rng_service_main
#include "../minix/drivers/system/virtio_rng/virtio_rng.c"
#undef main
#include "../minix/drivers/system/random/virtio_entropy.c"
#include "../minix/drivers/system/random/random.c"

static struct virtio_device fake;
static int dma_active, reset_seen, queues_live, submitted, completed;
static int absent, fail_alloc, fail_queue, fail_alarm, fail_submit, fail_copy;
static int random_absent, legacy, grant_live, replies, reply_status;
static int irq_enables, bad_cookie;
static size_t used_len, grant_len;
static uint8_t *grant_bytes;
static void *queue_cookie;
static unsigned char aligned_buffer[VIRTIO_RNG_CHUNK_MAX] __attribute__((aligned(4096)));

struct virtio_device *virtio_setup_device(unsigned id, const char *name,
    void *f, int n, int threads, int skip)
{
	assert(id==4 && !strcmp(name,"virtio_rng") && !f && !n && threads==1 && !skip);
	reset_seen=0;
	return absent ? NULL : &fake;
}
int virtio_alloc_queues(struct virtio_device *d, int n)
{
	assert(d==&fake && n==1);
	if (fail_queue) return ENOMEM;
	queues_live=1; return OK;
}
void virtio_device_ready(struct virtio_device *d) { assert(d==&fake && queues_live); }
void virtio_free_queues(struct virtio_device *d)
{
	assert(d==&fake && queues_live);
	reset_seen=1; dma_active=0; queues_live=0; completed=0;
}
void virtio_free_device(struct virtio_device *d) { assert(d==&fake && !queues_live); }
void virtio_irq_enable(struct virtio_device *d) { assert(d==&fake); irq_enables++; }
int virtio_had_irq(struct virtio_device *d) { assert(d==&fake); return completed; }
int virtio_is_modern(struct virtio_device *d) { assert(d==&fake); return !legacy; }
void *alloc_contig(size_t size, int flags, phys_bytes *phys)
{
	assert(size==sizeof(aligned_buffer) && flags==AC_ALIGN4K);
	if (fail_alloc) return NULL;
	*phys=(phys_bytes)aligned_buffer; return aligned_buffer;
}
void free_contig(void *p,size_t n)
{
	assert(reset_seen && !dma_active && p==aligned_buffer && n==sizeof(aligned_buffer));
	for(size_t i=0;i<n;i++) assert(!aligned_buffer[i]);
}
void *explicit_memset(void *p,int c,size_t n)
{
	volatile unsigned char *b=p;
	for(size_t i=0;i<n;i++) b[i]=(unsigned char)c;
	return p;
}
int virtio_to_queue(struct virtio_device *d,int q,struct vumap_phys *p,size_t n,void *cookie)
{
	assert(d==&fake && q==0 && n==1 && !dma_active && queues_live);
	assert(p->vp_addr==((phys_bytes)aligned_buffer|1) && p->vp_size==sizeof(aligned_buffer));
	if(fail_submit) return EAGAIN;
	queue_cookie=cookie; submitted++; dma_active=1; return OK;
}
int virtio_from_queue(struct virtio_device *d,int q,void **cookie,size_t *len)
{
	assert(d==&fake && q==0);
	if(!completed) return -1;
	assert(dma_active);
	*cookie=bad_cookie ? &fake : queue_cookie;
	*len=used_len; completed=0; dma_active=0; return OK;
}
int ds_retrieve_label_endpt(const char *label, endpoint_t *ep)
{
	if(!strcmp(label,"random")) {
		if(random_absent) return ESRCH;
		*ep=42;
	} else {
		assert(!strcmp(label,"virtio_rng"));
		*ep=19;
	}
	return OK;
}
int cpf_grant_direct(endpoint_t ep,vir_bytes p,size_t n,int access)
{
	assert(ep==42 && !grant_live && !dma_active && access==CPF_READ);
	assert(n>0 && n<=RANDOM_VIRTIO_MAX && (void *)p!=aligned_buffer);
	grant_bytes=(void *)p; grant_len=n; grant_live=1; return 3;
}
int cpf_revoke(int g) { assert(g==3 && grant_live); grant_live=0; return OK; }
int sys_safecopyfrom(endpoint_t src,int g,size_t off,vir_bytes dst,size_t n)
{
	assert(src==19 && g==3 && off==0 && grant_live && n==grant_len);
	if(fail_copy) return EFAULT;
	memcpy((void *)dst,grant_bytes,n); return OK;
}
int ipc_sendnb(endpoint_t ep,message *m)
{
	assert(ep==19 || ep==55);
	replies++; reply_status=m->m_type; return OK;
}
int ipc_sendrec(endpoint_t ep,message *m)
{
	assert(ep==42 && m->m_type==RANDOM_VIRTIO_MIX);
	m->m_source=19; random_virtio_message(m,SENDREC);
	m->m_type=reply_status; return OK;
}
int sys_setalarm(unsigned t,int abs) { assert(t==100 && !abs); return fail_alarm ? EIO : OK; }
unsigned sys_hz(void) { return 100; }

static void finish(size_t n)
{
	assert(dma_active);
	for(size_t i=0;i<sizeof(aligned_buffer);i++) aligned_buffer[i]=(uint8_t)(i+17);
	used_len=n; completed=1;
}
static void expect_pool(const uint8_t *data,size_t len)
{
	SHA256_CTX expected, actual=pool_ctx[0];
	uint8_t a[32], b[32];
	SHA256_Init(&expected); SHA256_Update(&expected,data,len);
	SHA256_Final(a,&actual); SHA256_Final(b,&expected);
	assert(!memcmp(a,b,sizeof(a)));
	assert(samples==0 && !random_isseeded());
}
#if defined(__x86_64__) && defined(__LP64__)
/* Deterministic host fixtures test only the private batch acceptance path;
 * these values never enter a production driver or guest. */
static unsigned seed_calls, seed_mode;
static int test_seed_word(uint64_t *word)
{
	++seed_calls;
	if (seed_mode==0 || (seed_mode==1 && seed_calls>2)) return 0;
	if (seed_mode==2) { *word=7; return 1; }
	if (seed_mode==3 && (seed_calls%2)) return 0;
	*word=0x3040506070809000ULL + seed_calls;
	return 1;
}
static void test_seed_policy(void)
{
	unsigned char zeros[1024]={0}, output[32], again[32];
	random_init();
	/* Neither public writes nor timing can establish initial AMD64 seed. */
	for(unsigned i=0;i<16;++i)random_mixbytes(zeros,sizeof(zeros));
	for(unsigned i=0;i<1024;++i)add_sample(0,(unsigned long)(i*127U+i*i));
	assert(!random_isseeded() && samples==0);
	seed_mode=0; seed_calls=0;
	assert(!random_seed_from_source(test_seed_word) && seed_calls==HARDWARE_SEED_ATTEMPTS);
	assert(!random_isseeded() && reseed_count==0 && samples==0);
	seed_mode=1; seed_calls=0;
	assert(!random_seed_from_source(test_seed_word) && seed_calls==2+HARDWARE_SEED_ATTEMPTS);
	assert(!random_isseeded() && reseed_count==0 && samples==0);
	seed_mode=2; seed_calls=0;
	assert(!random_seed_from_source(test_seed_word) && seed_calls==2);
	assert(!random_isseeded() && reseed_count==0 && samples==0);
	seed_mode=3; seed_calls=0;
	assert(random_seed_from_source(test_seed_word) && seed_calls==8);
	assert(random_isseeded() && reseed_count==1 && samples==0);
	random_getbytes(output,sizeof(output));
	random_getbytes(again,sizeof(again));
	assert(memcmp(output,again,sizeof(output)) && memcmp(output,zeros,sizeof(output)));
	seed_mode=0; seed_calls=0;
	assert(!random_seed_from_source(test_seed_word));
	assert(random_isseeded() && reseed_count==1);
	seed_mode=3; seed_calls=0;
	assert(random_seed_from_source(test_seed_word) && reseed_count==2);
	random_init();
	assert(!random_isseeded() && samples==0 && reseed_count==0);
	puts("PASS: AMD64 seed policy, zero-credit writes/timing, bounded source failure, partial/repeated sample refusal, reseed/reset and real AES output (host fixture)");
}
#endif
int main(void)
{
#if defined(__x86_64__) && defined(__LP64__)
	test_seed_policy();
#endif
	uint8_t input[256];
	message m={.m_source=55,.m_type=RANDOM_VIRTIO_MIX,.m1_i1=3,.m1_i2=8};
	for(size_t i=0;i<sizeof(input);i++) input[i]=(uint8_t)(i+17);
	random_init();
	absent=1; assert(rng_init(0,NULL)==ENODEV); absent=0;
	fail_queue=1; assert(rng_init(0,NULL)==ENOMEM); fail_queue=0;
	fail_alloc=1; assert(rng_init(0,NULL)==ENOMEM && reset_seen); fail_alloc=0;
	fail_alarm=1; assert(rng_init(0,NULL)==EIO && reset_seen); fail_alarm=0;
	fail_submit=1; assert(rng_init(0,NULL)==EAGAIN && reset_seen); fail_submit=0;
	assert(rng_init(0,NULL)==OK && dma_active);
	rng_intr(); assert(dma_active && replies==0); /* spurious IRQ */
	finish(7); rng_intr(); assert(!dma_active && replies==1 && reply_status==OK && !grant_live);
	expect_pool(input,7);
	rng_alarm(); finish(0); rng_intr(); assert(replies==1); expect_pool(input,7);
	rng_alarm(); finish(10); fail_copy=1; rng_intr(); fail_copy=0;
	assert(reply_status==EFAULT); expect_pool(input,7);
	rng_alarm(); finish(20); random_absent=1; rng_intr(); random_absent=0;
	expect_pool(input,7);
	random_virtio_message(&m,SENDREC); assert(reply_status==EPERM); expect_pool(input,7);
	m.m_source=19; m.m1_i2=257; random_virtio_message(&m,SENDREC);
	assert(reply_status==EINVAL); expect_pool(input,7);
	m.m1_i2=0; random_virtio_message(&m,SENDREC); assert(reply_status==EINVAL);
	int before=replies; random_virtio_message(&m,NOTIFY);
	random_virtio_message(&m,SENDREC|(1<<16)); assert(replies==before);
	rng_alarm(); finish(257); rng_intr(); assert(device==NULL && reset_seen);
	expect_pool(input,7);
	legacy=1; assert(rng_init(0,NULL)==OK);
	finish(256); random_init(); rng_alarm(); /* fallback polling, no IRQ */
	expect_pool(input,256); assert(dma_active);
	for(unsigned i=0;i<RNG_TIMEOUT_SECONDS;i++) rng_alarm();
	assert(device==NULL && reset_seen && !grant_live);
	assert(rng_init(0,NULL)==OK);
	finish(5); bad_cookie=1; rng_intr(); bad_cookie=0;
	assert(device==NULL && reset_seen);
	assert(rng_init(0,NULL)==OK); rng_stop(); assert(reset_seen && !dma_active);
	puts("PASS: actual RNG service, grant ingress and random pool, zero credit, IRQ/poll, short/empty, failures, timeout and shutdown (host fixture)");
	return 0;
}
