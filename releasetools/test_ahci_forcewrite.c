/* Exercise the actual normal AHCI transfer code against a local disk model.
 * Device completion and mapping are stand-ins, not live AHCI hardware. */
#include <assert.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/types.h>
#include <time.h>
#include "ahci_bounds.h"
#define OK 0
#define EINVAL (-22)
#define ENOMEM (-12)
#define EIO (-5)
#define SELF (-1)
#define TRUE 1
#define FALSE 0
#define NR_IOREQS 64
#define VUA_READ 1
#define VUA_WRITE 2
#define MIN(a,b) ((a)<(b)?(a):(b))
#define dprintf(...) ((void)0)
typedef int endpoint_t, devminor_t;
typedef uint8_t u8_t;
typedef uint32_t u32_t;
typedef uint64_t u64_t;
typedef uintptr_t vir_bytes;
typedef int32_t cp_grant_id_t;
typedef struct { uintptr_t iov_addr; size_t iov_size; } iovec_t;
typedef struct { cp_grant_id_t iov_grant; size_t iov_size; } iovec_s_t;
struct vumap_vir { union { uintptr_t vv_addr, vv_grant; }; size_t vv_size; };
struct vumap_phys { uintptr_t vp_addr; size_t vp_size; };
#include "ahci_model.h"
#include "block_protocol.h"
typedef struct { int m_type; struct { unsigned flags; } m_lbdev_lblockdriver_msg; } message;
struct port_state {
    unsigned flags, state, sector_size, pend_mask;
    int queue_depth;
    uint64_t lba_count;
    uintptr_t pad_phys;
};
struct device { uint64_t dv_base, dv_size; };
static struct port_state port;
static struct device partition;
static unsigned char media[16384], cache[16384], buffer[8192], pad[8192];
static unsigned char *map[NR_IOREQS];
static unsigned history[8], ncmd, nmap, map_access;
static int fail_transfer, fail_flush, detach_after_write;
static cmd_fis_t pending;
static prd_t descriptors[NR_PRDS];
static int descriptor_count, pending_write;
static const clock_t ahci_transfer_timeout=30, ahci_flush_timeout=60;
static struct port_state *ahci_get_port(devminor_t m) { assert(m==0); return &port; }
static struct device *ahci_part(devminor_t m) { assert(m==0); return &partition; }
static int port_get_padbuf(struct port_state *ps, size_t size)
{
    assert(size<=sizeof(pad)); ps->pad_phys=0x200000; return OK;
}
static int sys_vumap(endpoint_t ep, struct vumap_vir *v, int n, int off,
    int access, prd_t *p, int *count)
{
    assert(ep==SELF && off==0 && n>0 && n<=*count && n<=NR_IOREQS);
    map_access=access; nmap=(unsigned)n; *count=n;
    for (int i=0;i<n;++i) {
        map[i]=(unsigned char *)v[i].vv_addr;
        p[i].vp_addr=0x100000+(unsigned)i*0x1000;
        p[i].vp_size=v[i].vv_size;
    }
    return OK;
}
static void port_set_cmd(struct port_state *ps, int cmd, cmd_fis_t *fis,
    u8_t packet[ATAPI_PACKET_SIZE], prd_t *prdt, int nr_prds, int write)
{
    (void)packet; assert(cmd==0 && !ps->pend_mask);
    assert(nr_prds>=0 && nr_prds<=NR_PRDS); pending=*fis;
    descriptor_count=nr_prds; pending_write=write;
    if (nr_prds) memcpy(descriptors,prdt,(size_t)nr_prds*sizeof(*prdt));
}
static int port_exec(struct port_state *ps, int cmd, clock_t timeout)
{
    assert(cmd==0 && ncmd<sizeof(history)/sizeof(*history));
    history[ncmd++]=pending.cf_cmd;
    if (pending.cf_cmd==ATA_CMD_FLUSH_CACHE) {
        assert(!descriptor_count && !pending_write && timeout==ahci_flush_timeout);
        if (fail_flush) return EIO;
        memcpy(media,cache,sizeof(media));
        return OK;
    }
    assert(timeout==ahci_transfer_timeout);
    if (fail_transfer) return EIO;
    uint64_t lba=(uint64_t)pending.cf_lba_exp<<24 | pending.cf_lba;
    unsigned count=(unsigned)pending.cf_sec_exp<<8 | pending.cf_sec;
    size_t off=(size_t)(lba*ps->sector_size), start=off;
    size_t bytes=(size_t)count*ps->sector_size;
    assert(count && off+bytes<=sizeof(cache));
    assert(map_access==(pending_write?VUA_READ:VUA_WRITE));
    for (int i=0;i<descriptor_count;++i) {
        uintptr_t addr=descriptors[i].vp_addr;
        size_t len=descriptors[i].vp_size;
        unsigned char *dst;
        if (addr>=0x200000) {
            size_t idx=(size_t)(addr-0x200000);
            assert(idx+len<=sizeof(pad)); dst=pad+idx;
        } else {
            unsigned idx=(unsigned)((addr-0x100000)/0x1000);
            assert(idx<nmap && addr==0x100000+idx*0x1000); dst=map[idx];
        }
        assert(off+len<=start+bytes);
        if (pending_write) memcpy(cache+off,dst,len);
        else memcpy(dst,cache+off,len);
        off+=len;
    }
    assert(off==start+bytes);
    if (pending_write && (pending.cf_cmd==ATA_CMD_WRITE_DMA_FUA_EXT ||
            (pending.cf_cmd==ATA_CMD_WRITE_FPDMA_QUEUED && (pending.cf_dev&ATA_DEV_FUA))))
        memcpy(media+start,cache+start,bytes);
    if (pending_write && detach_after_write) ps->flags|=FLAG_BARRIER;
    return OK;
}
/* The unchanged ATAPI policy is not exercised as hardware here. */
static int atapi_transfer(struct port_state *ps,int cmd,u64_t start,
    unsigned count,int write,prd_t *prdt,int nr_prds)
{
    (void)ps; (void)cmd; (void)start; (void)count; (void)write;
    (void)prdt; (void)nr_prds; return EIO;
}
#include "ata_transfer.inc"
#include "gen_flush_wcache.inc"
#include "sum_iovec.inc"
#include "setup_prdt.inc"
#include "port_find_cmd.inc"
#include "port_transfer.inc"
#include "ahci_transfer.inc"
#include "is_parallel_transfer_req.inc"
static void reset(unsigned sector,unsigned capabilities)
{
    memset(&port,0,sizeof(port)); memset(media,0,sizeof(media));
    memset(cache,0,sizeof(cache)); memset(buffer,0x5a,sizeof(buffer));
    port.flags=FLAG_HAS_MEDIUM|FLAG_HAS_FLUSH|capabilities;
    port.state=STATE_GOOD_DEV; port.sector_size=sector; port.queue_depth=1;
    port.lba_count=sizeof(media)/sector; partition.dv_base=0;
    partition.dv_size=sizeof(media); ncmd=nmap=0;
    fail_transfer=fail_flush=detach_after_write=0;
}
static ssize_t request(int write,uint64_t off,unsigned size,unsigned flags)
{
    iovec_t iov={(uintptr_t)buffer,size};
    return ahci_transfer(0,write,off,SELF,&iov,1,(int)flags);
}
int main(void)
{
    message m={0};
    const int normal[]={BDEV_READ,BDEV_GATHER,BDEV_WRITE,BDEV_SCATTER};
    for (unsigned i=0;i<sizeof(normal)/sizeof(*normal);++i) {
        m.m_type=normal[i]; m.m_lbdev_lblockdriver_msg.flags=BDEV_NOFLAGS;
        assert(is_parallel_transfer_req(&m));
        m.m_lbdev_lblockdriver_msg.flags=BDEV_FORCEWRITE;
        assert(is_parallel_transfer_req(&m)==(i<2));
    }
    m.m_type=BDEV_IOCTL; assert(!is_parallel_transfer_req(&m));
    m.m_type=BDEV_CLOSE; assert(!is_parallel_transfer_req(&m));
    for (unsigned sector=512;sector<=4096;sector*=8) {
        for (unsigned ncq=0;ncq<2;++ncq) {
            unsigned cap=ncq?FLAG_HAS_NCQ:0;
            reset(sector,cap);
            assert(request(1,0,sector,BDEV_NOFLAGS)==sector && ncmd==1);
            assert(history[0]==(ncq?ATA_CMD_WRITE_FPDMA_QUEUED:ATA_CMD_WRITE_DMA_EXT));
            assert(!memcmp(cache,buffer,sector) && media[0]==0);
            assert(gen_flush_wcache(&port)==OK && ncmd==2);
            assert(history[1]==ATA_CMD_FLUSH_CACHE && !memcmp(media,buffer,sector));
            reset(sector,cap);
            assert(request(1,sizeof(media)-sector,sector,BDEV_FORCEWRITE)==sector);
            assert(ncmd==2 && history[1]==ATA_CMD_FLUSH_CACHE);
            assert(!memcmp(media+sizeof(media)-sector,buffer,sector));
            memset(buffer,0,sector);
            assert(request(0,sizeof(media)-sector,sector,BDEV_NOFLAGS)==sector && ncmd==3);
            assert(buffer[0]==0x5a);
            reset(sector,cap|FLAG_HAS_FUA);
            assert(request(1,0,sector,BDEV_FORCEWRITE)==sector && ncmd==1);
            assert(history[0]==(ncq?ATA_CMD_WRITE_FPDMA_QUEUED:ATA_CMD_WRITE_DMA_FUA_EXT));
            assert(!memcmp(media,buffer,sector));
            reset(sector,cap); fail_transfer=1;
            assert(request(1,0,sector,BDEV_FORCEWRITE)==EIO && ncmd==1);
            reset(sector,cap); port.flags&=~FLAG_HAS_FLUSH;
            assert(request(1,0,sector,BDEV_FORCEWRITE)==EINVAL && ncmd==0 && nmap==0);
            reset(sector,cap); fail_flush=1;
            assert(request(1,0,sector,BDEV_FORCEWRITE)==EIO && ncmd==2 && media[0]==0);
            reset(sector,cap); detach_after_write=1;
            assert(request(1,0,sector,BDEV_FORCEWRITE)==EIO && ncmd==1);
            reset(sector,cap);
            assert(request(1,sizeof(media),sector,BDEV_FORCEWRITE)==0 && ncmd==0);
        }
    }
    puts("PASS: normal/forced ATA DMA and NCQ writes, explicit flush, FUA, readback, failure and EOF on 512/4096-byte sectors");
    return 0;
}
