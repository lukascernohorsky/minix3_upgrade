/* CPU-only fixture for the actual PIO ATAPI transfer loop.
 * Simulate ordinary command completions, never access a device or DMA. */
#include <assert.h>
#include <errno.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>

#include "ata-registers.inc"
#define OK 0
#define ERR (-1)
#define SELF (-1)
#define CD_SECTOR_SIZE 2048U
#define DMA_BUF_SIZE 65536U
#define panic(...) abort()
typedef uint8_t u8_t;
typedef uint64_t u64_t;
typedef int endpoint_t;
typedef struct { uintptr_t iov_addr; size_t iov_size; } iovec_t;
struct wini { unsigned state, base_cmd; int dma, dma_intseen; };
struct device { u64_t dv_size, dv_base; };
static struct wini drive = { .state=INITIALIZED, .base_cmd=0x170 };
static struct device disk = { .dv_size=8U*CD_SECTOR_SIZE, .dv_base=0 };
static struct wini *w_wn=&drive;
static struct device *w_dv=&disk;
static int dma_poisoned,w_atapi_dma,w_command,max_errors=MAX_ERRORS,atapi_debug;
static unsigned char tmp_buf[DMA_BUF_SIZE];

/* Real PIO I/O is replaced by a fixed ordinary data pattern. */
static int sys_insw(unsigned port, endpoint_t ep, void *p, size_t count)
{
	assert(port==drive.base_cmd+REG_DATA && ep==SELF && !(count&1));
	memset(p,0x5a,count);
	return OK;
}
static int sys_safe_insw(unsigned port, endpoint_t ep, void *p, size_t off, size_t n)
{
	(void)port;(void)ep;(void)p;(void)off;(void)n;
	assert(!"unexpected grant access in isolated SELF fixture");return ERR;
}
/* The production DMA branches remain compiled but must not be used. */
static int w_specify(void){assert(!"unexpected specify");return ERR;}
static int stop_dma(const struct wini *wn){(void)wn;assert(!"unexpected DMA");return 0;}
static int start_dma(const struct wini *wn,int wr){(void)wn;(void)wr;assert(!"unexpected DMA");return ERR;}
static int error_dma(const struct wini *wn){(void)wn;assert(!"unexpected DMA");return ERR;}
static int setup_dma(unsigned *n,endpoint_t ep,iovec_t *iov,unsigned nr,size_t off,int wr)
{ (void)n;(void)ep;(void)iov;(void)nr;(void)off;(void)wr;assert(!"unexpected DMA");return ERR; }
static int w_intr_wait(void){assert(!"unexpected DMA wait");return ERR;}
static int w_waitfor_dma(unsigned mask,unsigned value)
{ (void)mask;(void)value;assert(!"unexpected DMA wait");return 0; }
static void w_need_reset(void){assert(!"unexpected DMA reset");}
static void sense_request(void){assert(!"unexpected request sense");}
static const char *w_name(void){return "ATAPI fixture";}

struct packet_case {
	unsigned block,blocks;
	int send_result;
	unsigned nphase;
	int phase[3];
};
static const struct packet_case *plan,*current;
static size_t plan_count,packet_count;
static unsigned phase_index;

static int atapi_sendpacket(u8_t *packet,unsigned cnt,int do_dma)
{
	assert(!do_dma && packet_count<plan_count);
	if(current)assert(phase_index==current->nphase);
	current=&plan[packet_count++];
	phase_index=0;
	assert(packet[0]==SCSI_READ10 && !packet[1] && !packet[6] &&
	    !packet[9] && !packet[10] && !packet[11]);
	unsigned block=((unsigned)packet[2]<<24)|((unsigned)packet[3]<<16)|
	    ((unsigned)packet[4]<<8)|packet[5];
	unsigned blocks=((unsigned)packet[7]<<8)|packet[8];
	assert(block==current->block && blocks==current->blocks &&
	    cnt==blocks*CD_SECTOR_SIZE);
	w_command=1;
	return current->send_result;
}
static int atapi_intr_wait(int do_dma,size_t max)
{
	assert(!do_dma && current && phase_index<current->nphase &&
	    max==current->blocks*CD_SECTOR_SIZE);
	return current->phase[phase_index++];
}

/* Exact body generated from minix/drivers/storage/at_wini/at_wini.c. */
#include "ata-atapi-transfer.inc"

#define PACKET_0 {0,1,OK,1,{OK}}
#define PACKET_ERR {0,1,OK,1,{ERR}}
#define SEND_ERR {0,1,ERR,0,{0}}
#define PARTIAL {0,1,OK,2,{1024,OK}}
#define FULL {0,1,OK,2,{2048,OK}}
static unsigned char buf[CD_SECTOR_SIZE];

static void setup(const struct packet_case *p,size_t n,int budget)
{
	plan=p;plan_count=n;packet_count=0;current=NULL;phase_index=0;
	max_errors=budget;w_command=CMD_IDLE;
	memset(buf,0,sizeof(buf));
}
static void finish(void)
{
	assert(packet_count==plan_count && w_command==CMD_IDLE);
	if(current)assert(phase_index==current->nphase);
}
static int read_one(void)
{
	iovec_t iov={ (uintptr_t)buf,sizeof(buf) };
	int r=atapi_transfer(0,0,SELF,&iov,1);
	if(r==(int)sizeof(buf))assert(!iov.iov_size);
	return r;
}
static void verify_pattern(void)
{
	for(size_t i=0;i<sizeof(buf);i++)assert(buf[i]==0x5a);
}

int main(void)
{
	assert(w_name()[0]);
	static const struct packet_case zero[]={PACKET_0,PACKET_0,PACKET_0,PACKET_0};
	static const struct packet_case partial[]={PARTIAL,FULL};
	static const struct packet_case full[]={FULL};
	static const struct packet_case mixed[]={SEND_ERR,PACKET_ERR,PACKET_0,PACKET_ERR};
	static const struct packet_case old_errors[]={PACKET_ERR,PACKET_ERR,PACKET_ERR};
	static const struct packet_case recover[]={PACKET_ERR,PARTIAL,SEND_ERR,PACKET_0,FULL};
	static const struct packet_case exhausted[]={PACKET_ERR,PARTIAL,SEND_ERR,PACKET_0,PACKET_ERR};

	setup(zero,sizeof(zero)/sizeof(zero[0]),MAX_ERRORS);
	assert(read_one()==EIO);finish();
	for(size_t i=0;i<sizeof(buf);i++)assert(!buf[i]);
	setup(partial,sizeof(partial)/sizeof(partial[0]),MAX_ERRORS);
	assert(read_one()==(int)sizeof(buf));finish();verify_pattern();
	setup(full,sizeof(full)/sizeof(full[0]),MAX_ERRORS);
	assert(read_one()==(int)sizeof(buf));finish();verify_pattern();

	/* The original optional-next-vector semantics remain intact. */
	setup(partial,1,MAX_ERRORS);
	iovec_t iov[2]={{(uintptr_t)buf,1024},{(uintptr_t)(buf+1024),1024}};
	assert(atapi_transfer(0,0,SELF,iov,2)==1024);finish();
	assert(!iov[0].iov_size && iov[1].iov_size==1024);
	for(size_t i=0;i<1024;i++)assert(buf[i]==0x5a);
	for(size_t i=1024;i<sizeof(buf);i++)assert(!buf[i]);

	/* Existing error budget counts negative and no-progress completions. */
	setup(mixed,sizeof(mixed)/sizeof(mixed[0]),MAX_ERRORS);
	assert(read_one()==EIO);finish();
	setup(old_errors,sizeof(old_errors)/sizeof(old_errors[0]),3);
	assert(read_one()==EIO);finish();
	setup(recover,sizeof(recover)/sizeof(recover[0]),MAX_ERRORS);
	assert(read_one()==(int)sizeof(buf));finish();verify_pattern();
	setup(exhausted,sizeof(exhausted)/sizeof(exhausted[0]),MAX_ERRORS);
	assert(read_one()==EIO);finish();
	/* Normal EOF is not a failed command and consumes no retry. */
	setup(NULL,0,MAX_ERRORS);
	iovec_t end={ (uintptr_t)buf,sizeof(buf) };
	assert(atapi_transfer(0,disk.dv_size,SELF,&end,1)==0);finish();
	assert(end.iov_size==sizeof(buf));
	puts("PASS: actual ATAPI PIO loop progress, partial/optional vector, EOF and existing retry budget");
	return 0;
}
