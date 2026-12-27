#include <assert.h>
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include "ale_dma_backing.h"

#define EPOCH 23U
#define BASE 0xf0000000U
#define BAR_BYTES 0x4000U
#define STRIDE 0x40000U

struct fake {
    struct ale_dma_allocation a[ALE_DMA_REGIONS];
    unsigned char mem[ALE_DMA_REGIONS][STRIDE];
    unsigned live, calls, zeroes, releases, fail_reserve, fail_zero, fail_release, fail_verify;
    unsigned bad, bad_at;
};
static struct fake f;
static int reserve(void *c, uint64_t g, uint32_t bytes, struct ale_dma_allocation *a)
{
    struct fake *p = c;
    unsigned i = p->calls++;
    assert(g == EPOCH && i < ALE_DMA_REGIONS && bytes <= STRIDE && !(bytes & 4095U));
    if (i + 1 == p->fail_reserve) return EIO;
    *a = (struct ale_dma_allocation){0x100000U + i * STRIDE, i+1, bytes};
    if (i + 1 == p->bad_at) {
        switch (p->bad) {
        case 1: a->address = 0; break;
        case 2: ++a->address; break;
        case 3: a->address = UINT64_C(0x100000000); break;
        case 4: a->address = UINT32_MAX & ~4095U; break;
        case 5: a->address = BASE; break;
        case 6: a->address = p->a[0].address; break;
        case 7: a->token = p->a[0].token; break;
        case 8: a->bytes -= 4; break;
        case 9: a->token = 0; break;
        case 10: return EIO; /* backend violates atomic failure contract */
        default: assert(0);
        }
    }
    p->a[i] = *a;
    memset(p->mem[i], 0xa5, bytes);
    p->live |= 1U << i;
    return 0;
}
static int verify(void *c, uint64_t g, const struct ale_dma_allocation *a)
{
    struct fake *p = c;
    unsigned i;
    if (g != EPOCH || !a->token || a->token > ALE_DMA_REGIONS) return EIO;
    i = (unsigned)a->token - 1;
    return (p->live & (1U << i)) && !(p->fail_verify & (1U << i)) &&
        p->a[i].address == a->address && p->a[i].bytes == a->bytes ? 0 : EIO;
}
static int zero_sync(void *c, uint64_t g, const struct ale_dma_allocation *a)
{
    struct fake *p = c;
    assert(verify(c,g,a) == 0);
    ++p->zeroes;
    if (a->token == p->fail_zero) return EIO;
    memset(p->mem[a->token-1], 0, a->bytes);
    return 0;
}
static int release(void *c, uint64_t g, const struct ale_dma_allocation *a)
{
    struct fake *p = c;
    unsigned i = (unsigned)a->token-1;
    assert(verify(c,g,a) == 0);
    assert((p->live >> i) == 1); /* strictly reverse order */
    ++p->releases;
    if (a->token == p->fail_release) return EIO;
    p->live &= ~(1U << i);
    return 0;
}
static struct ale_dma_backing_ops ops = {&f, reserve, verify, zero_sync, release};
static void reset(struct ale_dma_backing *b)
{
    memset(&f,0,sizeof(f)); *b = (struct ale_dma_backing){0};
}
int main(void)
{
    struct ale_dma_backing b = {0};
    struct ale_dma_layout l = {0};
    struct ale_dma_backing_ops other = ops;
    struct ale_queue_plan g;
    struct ale_dma_precondition pre = {0};
    struct ale_dma_register_plan plan;
    struct ale_tx_flow tx;
    struct ale_rx_flow rx;
    uint64_t ticket;
    unsigned i,j,k;
    assert(ale_queue_plan_make(256,&g)==0);
    for (i=ALE_PLAN_TX_MIN;i<=ALE_PLAN_TX_MAX;i+=4) {
        reset(&b);
        assert(ale_dma_backing_acquire(&b,&ops,EPOCH,i,BASE,BAR_BYTES)==0);
        assert(b.state==ALE_DMA_BACKING_READY && b.count==6 && b.initialized==6 && f.live==63 && f.zeroes==6);
        assert(b.layout.region[ALE_DMA_RX_PAGE0].bytes==g.rx_backing_bytes);
        assert(b.layout.region[ALE_DMA_TX_RING].bytes==i*16);
        assert(b.layout.region[ALE_DMA_TX_CMB].bytes==4);
        for (j=0;j<6;++j) for(k=0;k<f.a[j].bytes;++k) assert(f.mem[j][k]==0);
        assert(ale_dma_backing_release(&b,&other)==EINVAL);
        assert(ale_dma_backing_release(&b,&ops)==0 && !f.live && f.releases==6 && b.state==ALE_DMA_BACKING_EMPTY);
    }
    for (i=1;i<=6;++i) {
        reset(&b);f.fail_reserve=i;
        assert(ale_dma_backing_acquire(&b,&ops,EPOCH,256,BASE,BAR_BYTES)!=0);
        assert(!f.live && f.releases==i-1 && b.state==ALE_DMA_BACKING_EMPTY);
        reset(&b);f.fail_zero=i;
        assert(ale_dma_backing_acquire(&b,&ops,EPOCH,256,BASE,BAR_BYTES)!=0);
        assert(!f.live && f.releases==i && b.state==ALE_DMA_BACKING_EMPTY);
        reset(&b);f.fail_verify=1U<<(i-1);
        assert(ale_dma_backing_acquire(&b,&ops,EPOCH,256,BASE,BAR_BYTES)!=0);
        assert(b.state==ALE_DMA_BACKING_DIRTY && b.count==i && f.releases==0);
        f.fail_verify=0;assert(ale_dma_backing_release(&b,&ops)==0 && !f.live);
        reset(&b);assert(ale_dma_backing_acquire(&b,&ops,EPOCH,256,BASE,BAR_BYTES)==0);
        f.fail_release=i;assert(ale_dma_backing_release(&b,&ops)!=0);
        assert(b.state==ALE_DMA_BACKING_DIRTY && b.count==i && f.live==((1U<<i)-1));
        f.fail_release=0;assert(ale_dma_backing_release(&b,&ops)==0 && !f.live);
    }
    for (i=1;i<=10;++i) {
        reset(&b);f.bad=i;f.bad_at=2;
        assert(ale_dma_backing_acquire(&b,&ops,EPOCH,256,BASE,BAR_BYTES)!=0);
        assert(b.state==ALE_DMA_BACKING_CONFLICT && b.count==2 && !f.releases);
        assert(ale_dma_backing_release(&b,&ops)==EINVAL);
    }
    reset(&b);assert(ale_dma_backing_acquire(&b,&ops,0,256,BASE,BAR_BYTES)==EINVAL);
    assert(ale_dma_backing_acquire(&b,&ops,EPOCH,256,0xfffff000U,0x2000)==EINVAL);
    assert(ale_dma_backing_acquire(&b,&ops,EPOCH,256,BASE,BAR_BYTES)==0);
    b.layout.region[0].bytes++;assert(ale_dma_backing_export(&b,&ops,&l)==EINVAL);
    b.layout.region[0].bytes--;f.fail_verify=1;assert(ale_dma_backing_export(&b,&ops,&l)==EINVAL);
    f.fail_verify=0;assert(ale_dma_backing_export(&b,&ops,&l)==0 && l.address_bits==32);
    pre.generation=EPOCH; pre.evidence=ALE_DMA_PRE_REQUIRED;
    pre.vendor=0x1969; pre.product=0x1026; pre.class_code=2;
    pre.raw_bar=pre.bar_base=BASE; pre.bar_bytes=BAR_BYTES;
    pre.pci_command=0x0402;
    assert(ale_tx_flow_init(256,&tx)==0 && ale_rx_flow_init(&rx,0)==0);
    assert(ale_rx_flow_prepare_page(&rx,0,&ticket)==0 && ale_rx_flow_prepare_page(&rx,1,&ticket)==0);
    assert(ale_dma_plan_make(&l,&pre,&tx,&rx,&plan)==0);
    assert(plan.count==12 && plan.common_high==0 && plan.rx_backing_bytes==198144 && plan.rx_page_bytes==196608);
    assert(b.state==ALE_DMA_BACKING_RETAINED && ale_dma_backing_release(&b,&ops)==EINVAL && !f.releases);
    assert(ale_dma_backing_export(&b,&ops,&l)==EINVAL);
    puts("ALE DMA backing: all ring geometries, 24 per-role failure/recovery and 10 corrupt allocation cases passed");
    return 0;
}
