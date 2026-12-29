/* Exact dormant production MMIO preparation/rollback with a fake bus.
 * No network, DMA memory, device pointer or physical access. */
#include <assert.h>
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "ale_probe.h"
#include "ale_dma_prepare.h"

static const uint32_t offsets[9]={0x1540,0x154c,0x155c,0x1544,0x1548,0x1840,0x1820,0x1824,0x1558};
static const uint32_t desired[9]={0,0x00100000,256,0x00200000,0x00300000,0x00400000,0x00401000,0x00402000,196608};
struct fixture {
    struct ale_dma_layout l;
    struct ale_dma_precondition p;
    struct ale_tx_flow tx;
    struct ale_rx_flow rx;
    struct ale_dma_register_plan plan;
    struct ale_dma_prepare_context context;
    struct ale_dma_prepare_subset subset;
    struct ale_dma_prepare_journal j;
};
struct fake {
    struct fixture *f;
    uint32_t reg[9], baseline[9];
    uint32_t master, intr_mask, idle, txq, rxq, dma, mac;
    uint16_t command;
    unsigned int writes, reads, pci_reads, irq_reads;
    unsigned int write_index[64];
    uint32_t write_value[64];
    unsigned int fail_at, fail2_at, drop_at, readback_fail_at, fired_readback;
    unsigned int disable_at, disable_kind, alias_at, alias_index, mutate_epoch_at, competing_at, unstable_pci;
    uint32_t control_fail_offset;
    int irq_fail, pci_fail, baseline_fail_index;
};

static int find(uint32_t offset)
{
    unsigned int i;
    for(i=0;i<9;i++) if(offset==offsets[i]) return (int)i;
    return -1;
}
static void epoch(struct fixture *f, uint64_t generation)
{
    unsigned int i;
    f->p.generation=generation;
    for(i=0;i<6;i++) f->l.region[i].generation=generation;
    assert(ale_dma_plan_make(&f->l,&f->p,&f->tx,&f->rx,&f->plan)==0);
}
static void init(struct fixture *f, struct fake *b)
{
    static const uint32_t address[6]={0x00100000,0x00200000,0x00300000,0x00400000,0x00401000,0x00402000};
    unsigned int i;
    uint64_t ticket;
    memset(f,0,sizeof(*f)); memset(b,0,sizeof(*b));
    f->l.address_bits=32; f->p.evidence=0x0f;
    f->p.vendor=0x1969; f->p.product=0x1026; f->p.class_code=2;
    f->p.raw_bar=f->p.bar_base=0xf0000000; f->p.bar_bytes=0x4000;
    f->p.pci_command=0x0402; f->p.master_cfg=0x12340000;
    for(i=0;i<6;i++) {
        f->l.region[i].address=address[i]; f->l.region[i].lease_id=100+i;
        f->l.region[i].segments=1; f->l.region[i].evidence=0x1f;
        f->l.region[i].bytes=(i==0)?4096:(i==1||i==2)?198144:4;
    }
    assert(ale_tx_flow_init(256,&f->tx)==0 && ale_rx_flow_init(&f->rx,0)==0);
    assert(ale_rx_flow_prepare_page(&f->rx,0,&ticket)==0 && ale_rx_flow_prepare_page(&f->rx,1,&ticket)==0);
    epoch(f,42);
    f->context.layout=&f->l; f->context.precondition=&f->p; f->context.tx=&f->tx;
    f->context.rx=&f->rx; f->context.plan=&f->plan;
    assert(ale_dma_prepare_make_subset(&f->context,&f->subset)==0 && f->subset.count==9);
    b->f=f; b->master=f->p.master_cfg; b->command=f->p.pci_command; b->baseline_fail_index=-1;
    for(i=0;i<9;i++) b->reg[i]=b->baseline[i]=0x90000000U+i;
}
static int read32(void *cookie,uint32_t offset,uint32_t *value)
{
    struct fake *b=cookie;
    int n=find(offset);
    assert(value!=NULL); b->reads++;
    if(offset==b->control_fail_offset) return EIO;
    if(n>=0) {
        if(b->baseline_fail_index==n && b->writes==0) return EIO;
        if(b->readback_fail_at && b->write_index[b->writes?b->writes-1:0]==(unsigned)n &&
            b->writes==b->readback_fail_at && !b->fired_readback) {
            b->fired_readback=1; return EIO;
        }
        *value=b->reg[n]; return 0;
    }
    switch(offset) {
    case ALE_MASTER_CFG:*value=b->master;break;
    case ALE_INTR_MASK:*value=b->intr_mask;break;
    case ALE_IDLE_STATUS:*value=b->idle;break;
    case ALE_TXQ_CFG:*value=b->txq;break;
    case ALE_RXQ_CFG:*value=b->rxq;break;
    case ALE_DMA_CFG:*value=b->dma;break;
    case ALE_MAC_CFG:*value=b->mac;break;
    default:assert(0);
    }
    return 0;
}
static int write32(void *cookie,uint32_t offset,uint32_t value)
{
    struct fake *b=cookie;
    int n=find(offset);
    /* Exact whitelist: any deferred/activation/IRQ/control write aborts. */
    assert(n>=0 && b->writes<64);
    assert(!(b->command&ALE_DMA_PLAN_PCI_BME) && !b->intr_mask && !b->idle && !b->irq_fail);
    assert(!(b->txq&TXQ_CFG_ENB) && !(b->rxq&RXQ_CFG_ENB));
    assert(!(b->dma&(DMA_CFG_TXCMB_ENB|DMA_CFG_RXCMB_ENB)) && !(b->mac&(MAC_CFG_TX_ENB|MAC_CFG_RX_ENB)));
    assert(b->f->j.state==ALE_DMA_PREPARE_DIRTY && b->f->j.remaining==(unsigned)n+1);
    assert(b->f->j.attempted>=b->f->j.remaining);
    assert(value==desired[n] || value==b->baseline[n]);
    b->write_index[b->writes]=(unsigned)n; b->write_value[b->writes]=value; b->writes++;
    if(b->writes!=b->drop_at) b->reg[n]=value;
    if(b->writes==b->disable_at) switch(b->disable_kind) {
    case 0:b->command|=ALE_DMA_PLAN_PCI_BME;break;
    case 1:b->mac|=MAC_CFG_TX_ENB;break;
    case 2:b->txq|=TXQ_CFG_ENB;break;
    case 3:b->rxq|=RXQ_CFG_ENB;break;
    case 4:b->dma|=DMA_CFG_RXCMB_ENB;break;
    case 5:b->intr_mask=1;break;
    case 6:b->irq_fail=1;break;
    case 7:b->idle=1;break;
    default:assert(0);
    }
    if(b->writes==b->alias_at) b->reg[b->alias_index]^=1;
    if(b->writes==b->mutate_epoch_at) epoch(b->f,43);
    if(b->writes==b->competing_at && n<8) b->reg[n+1]^=1;
    if(b->writes==b->fail_at || b->writes==b->fail2_at) return EIO; /* may have reached device */
    return 0;
}
static int read_pci(void *cookie,uint16_t *value)
{
    struct fake *b=cookie;
    b->pci_reads++;
    if(b->pci_fail) return EIO;
    if(b->unstable_pci && b->pci_reads==2) b->command|=ALE_DMA_PLAN_PCI_BME;
    *value=b->command; return 0;
}
static int irq_inactive(void *cookie)
{
    struct fake *b=cookie;
    b->irq_reads++; return b->irq_fail?EIO:0;
}
static struct ale_dma_prepare_io io(struct fake *b)
{
    struct ale_dma_prepare_io ret={b,read32,write32,read_pci,irq_inactive}; return ret;
}
static int apply(struct fixture *f,struct fake *b)
{
    struct ale_dma_prepare_io ops=io(b);
    return ale_dma_prepare_apply(&f->context,&f->subset,&ops,&f->j);
}
static int restore(struct fixture *f,struct fake *b)
{
    struct ale_dma_prepare_io ops=io(b);
    return ale_dma_prepare_restore(&f->context,&ops,&f->j);
}
static void baseline(const struct fake *b) { assert(!memcmp(b->reg,b->baseline,sizeof(b->reg))); }
static void order(const struct fake *b,unsigned int n)
{
    unsigned int i;
    assert(b->writes==2*n);
    for(i=0;i<n;i++) {
        assert(b->write_index[i]==i && b->write_value[i]==desired[i]);
        assert(b->write_index[n+i]==n-1-i && b->write_value[n+i]==b->baseline[n-1-i]);
    }
}
static void test_exact(void)
{
    struct fixture f;
    struct fake b;
    unsigned int i;
    init(&f,&b);
    for(i=0;i<9;i++) {
        assert(f.subset.step[i].offset==offsets[i] && f.subset.step[i].value==desired[i]);
        assert(f.subset.step[i].width==4 && f.subset.step[i].kind==ALE_DMA_PLAN_LAYOUT32);
    }
    assert(apply(&f,&b)==0 && f.j.state==ALE_DMA_PREPARE_APPLIED && f.j.attempted==9 && f.j.remaining==9);
    assert(!memcmp(b.reg,desired,sizeof(desired)) && b.writes==9);
    assert(apply(&f,&b)==EINVAL && b.writes==9);
    assert(restore(&f,&b)==0 && f.j.state==ALE_DMA_PREPARE_RESTORED && !f.j.remaining);
    baseline(&b); order(&b,9);
    assert(restore(&f,&b)==EINVAL && b.writes==18);
}
static void test_reject(void)
{
    struct fixture f;
    struct fake b;
    struct ale_dma_prepare_subset good;
    struct ale_dma_prepare_journal clean={0};
    unsigned int i;
    init(&f,&b); good=f.subset;
    for(i=0;i<9;i++) {
        f.subset=good; f.subset.step[i].offset=0x15f4; f.subset.step[i].width=1;
        f.subset.step[i].kind=ALE_DMA_PLAN_DEFERRED_PAGE_VALID8;
        assert(apply(&f,&b)==EINVAL);
        f.subset=good; f.subset.step[i].offset=0x1534; f.subset.step[i].kind=ALE_DMA_PLAN_DEFERRED_LOAD32;
        assert(apply(&f,&b)==EINVAL);
        f.subset=good; f.subset.step[i].value^=1; assert(apply(&f,&b)==EINVAL);
        f.subset=good; f.subset.step[i].offset=ALE_MAC_CFG; assert(apply(&f,&b)==EINVAL);
        f.subset=good; f.subset.step[i].offset=ALE_INTR_MASK; assert(apply(&f,&b)==EINVAL);
    }
    f.subset=good; f.subset.count=12; assert(apply(&f,&b)==EINVAL);
    assert(!b.reads && !b.writes && !memcmp(&f.j,&clean,sizeof(clean)));
    f.subset=good;
    for(i=0;i<9;i++) {
        b.baseline_fail_index=(int)i; assert(apply(&f,&b)==EIO && !b.writes);
        b.baseline_fail_index=-1; b.reg[i]=UINT32_MAX; assert(apply(&f,&b)==EIO && !b.writes); b.reg[i]=b.baseline[i];
    }
    assert(!memcmp(&f.j,&clean,sizeof(clean)));
    { const uint32_t control[]={ALE_MASTER_CFG,ALE_INTR_MASK,ALE_IDLE_STATUS,ALE_TXQ_CFG,ALE_RXQ_CFG,ALE_DMA_CFG,ALE_MAC_CFG};
      for(i=0;i<sizeof(control)/sizeof(control[0]);i++) {
          b.control_fail_offset=control[i]; assert(apply(&f,&b)==EIO && !b.writes);
      }
      b.control_fail_offset=0; }
    b.pci_fail=1; assert(apply(&f,&b)==EIO && !b.writes); b.pci_fail=0;
    b.command|=4; assert(apply(&f,&b)==EIO && !b.writes); b.command=0x402;
    b.command&=~0x2; assert(apply(&f,&b)==EIO && !b.writes); b.command=0x402;
    b.command&=~0x400; assert(apply(&f,&b)==EIO && !b.writes); b.command=0x402;
    b.irq_fail=1; assert(apply(&f,&b)==EIO && !b.writes); b.irq_fail=0;
    b.master|=MASTER_RESET; assert(apply(&f,&b)==EIO && !b.writes); b.master=f.p.master_cfg;
    b.intr_mask=1; assert(apply(&f,&b)==EIO && !b.writes); b.intr_mask=0;
    b.idle=1; assert(apply(&f,&b)==EIO && !b.writes); b.idle=0;
    b.txq=TXQ_CFG_ENB; assert(apply(&f,&b)==EIO && !b.writes); b.txq=0;
    b.rxq=RXQ_CFG_ENB; assert(apply(&f,&b)==EIO && !b.writes); b.rxq=0;
    b.dma=DMA_CFG_TXCMB_ENB; assert(apply(&f,&b)==EIO && !b.writes); b.dma=0;
    b.mac=MAC_CFG_RX_ENB; assert(apply(&f,&b)==EIO && !b.writes); b.mac=0;
    b.pci_reads=0; b.unstable_pci=1; assert(apply(&f,&b)==EIO && !b.writes);
    assert(!memcmp(&f.j,&clean,sizeof(clean)));
}
static void test_faults(void)
{
    struct fixture f;
    struct fake b;
    unsigned int n,kind,count=0;
    for(n=1;n<=9;n++) for(kind=0;kind<3;kind++) {
        init(&f,&b);
        if(kind==0)b.fail_at=n;
        if(kind==1)b.drop_at=n;
        if(kind==2)b.readback_fail_at=n;
        assert(apply(&f,&b)==EIO);
        assert(f.j.state==ALE_DMA_PREPARE_RESTORED && f.j.attempted==n && !f.j.remaining);
        assert(f.j.cause==EIO && f.j.failed_offset==offsets[n-1] && !f.j.restore_error);
        baseline(&b); order(&b,n); ++count;
    }
    /* Loss of quiescence during any write: do not touch another register,
     * then retry recovery only after independently restoring quiescence. */
    for(n=1;n<=9;n++) for(kind=0;kind<8;kind++) {
        init(&f,&b); b.disable_at=n; b.disable_kind=kind;
        assert(apply(&f,&b)==EIO && b.writes==n && f.j.state==ALE_DMA_PREPARE_DIRTY && f.j.remaining==n);
        assert(restore(&f,&b)==EIO && b.writes==n);
        b.command=0x402; b.mac=b.txq=b.rxq=b.dma=b.intr_mask=b.idle=0; b.irq_fail=0;
        assert(restore(&f,&b)==0); baseline(&b); order(&b,n); ++count;
    }
    /* A failed rollback callback may itself have reached the device. */
    init(&f,&b); b.fail_at=5; b.fail2_at=8;
    assert(apply(&f,&b)==EIO && b.writes==8 && f.j.state==ALE_DMA_PREPARE_DIRTY && f.j.remaining==3);
    assert(f.j.restore_error==EIO && f.j.restore_offset==offsets[2]);
    assert(restore(&f,&b)==0 && f.j.state==ALE_DMA_PREPARE_RESTORED && !f.j.remaining); baseline(&b);
    /* Whole-prefix check catches a late alias after earlier exact writes. */
    init(&f,&b); b.alias_at=9; b.alias_index=0;
    assert(apply(&f,&b)==EIO && f.j.failed_offset==offsets[0] && f.j.state==ALE_DMA_PREPARE_RESTORED); baseline(&b);
    init(&f,&b); assert(apply(&f,&b)==0); b.alias_at=18; b.alias_index=8;
    assert(restore(&f,&b)==EIO && f.j.remaining==9 && f.j.state==ALE_DMA_PREPARE_DIRTY);
    assert(restore(&f,&b)==0 && !f.j.remaining); baseline(&b);
    /* A new independently qualified generation must not continue an old
     * journal even if every control-state bit remains disabled. */
    init(&f,&b); b.mutate_epoch_at=3;
    assert(apply(&f,&b)!=0 && b.writes==3 && f.j.state==ALE_DMA_PREPARE_DIRTY && f.j.remaining==3);
    assert(restore(&f,&b)==EINVAL && b.writes==3);
    epoch(&f,42); assert(restore(&f,&b)==0); baseline(&b);
    printf("ALE verified preparation: %u per-register write/readback and quiescence failure controls passed\n",count);
}
static void test_conflict(void)
{
    struct fixture f;
    struct fake b;
    unsigned int before;
    init(&f,&b); b.competing_at=2;
    assert(apply(&f,&b)==EBUSY && b.writes==2 && f.j.state==ALE_DMA_PREPARE_CONFLICT && f.j.remaining==2);
    assert(b.reg[0]==desired[0] && b.reg[1]==desired[1] && b.reg[2]!=b.baseline[2]);
    assert(restore(&f,&b)==EINVAL && b.writes==2);
    init(&f,&b); assert(apply(&f,&b)==0); b.reg[2]^=1; before=b.writes;
    assert(restore(&f,&b)==EBUSY && b.writes==before && f.j.state==ALE_DMA_PREPARE_CONFLICT);
    assert(restore(&f,&b)==EINVAL && b.writes==before);
    init(&f,&b); assert(apply(&f,&b)==0); before=b.writes; f.j.subset.step[0].offset=0x1534;
    assert(restore(&f,&b)==EINVAL && b.writes==before);
    init(&f,&b); assert(apply(&f,&b)==0); before=b.writes; f.j.before[0]=UINT32_MAX;
    assert(restore(&f,&b)==EINVAL && b.writes==before);
}
int main(void)
{
    test_exact(); test_reject(); test_faults(); test_conflict();
    puts("ALE exact safe register subset and reverse rollback journal passed"); return 0;
}
