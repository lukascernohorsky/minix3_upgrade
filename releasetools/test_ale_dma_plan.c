/* Exact production DMA planner; all addresses, leases, control snapshots
 * and MMIO writes below are inert synthetic data in ordinary host RAM. */
#include <assert.h>
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "ale_probe.h"
#include "ale_dma_plan.h"

struct fixture {
    struct ale_dma_layout l;
    struct ale_dma_precondition p;
    struct ale_tx_flow tx;
    struct ale_rx_flow rx;
};

static void init(struct fixture *f, uint32_t entries)
{
    static const uint32_t address[6]={0x00100000,0x00200000,0x00300000,0x00400000,0x00401000,0x00402000};
    unsigned int i;
    uint64_t ticket;
    memset(f,0,sizeof(*f));
    f->l.address_bits=32;
    f->p.generation=42;
    f->p.evidence=0x0f;
    f->p.vendor=0x1969; f->p.product=0x1026; f->p.class_code=2;
    f->p.raw_bar=f->p.bar_base=0xf0000000; f->p.bar_bytes=0x4000;
    f->p.pci_command=0x0402; f->p.master_cfg=0x12340000;
    for(i=0;i<6;i++) {
        f->l.region[i].address=address[i]; f->l.region[i].lease_id=100+i;
        f->l.region[i].generation=42; f->l.region[i].segments=1; f->l.region[i].evidence=0x1f;
        f->l.region[i].bytes=(i==0)?entries*16:(i==1||i==2)?198144:4;
    }
    assert(ale_tx_flow_init(entries,&f->tx)==0);
    assert(ale_rx_flow_init(&f->rx,0)==0);
    assert(ale_rx_flow_prepare_page(&f->rx,0,&ticket)==0 && ticket==1);
    assert(ale_rx_flow_prepare_page(&f->rx,1,&ticket)==0 && ticket==2);
}

static int make(const struct fixture *f,struct ale_dma_register_plan *out)
{
    return ale_dma_plan_make(&f->l,&f->p,&f->tx,&f->rx,out);
}
static int model(const struct fixture *f,struct ale_dma_register_plan *out)
{
    return ale_dma_plan_make_wire_model(&f->l,&f->p,&f->tx,&f->rx,out);
}
static int matches(const struct fixture *f,const struct ale_dma_register_plan *out)
{
    return ale_dma_plan_matches(&f->l,&f->p,&f->tx,&f->rx,out);
}
static void reject(const struct fixture *f,int use_model)
{
    struct ale_dma_register_plan out,before;
    memset(&out,0x5a,sizeof(out)); memcpy(&before,&out,sizeof(before));
    assert((use_model?model(f,&out):make(f,&out))==EINVAL);
    assert(!memcmp(&out,&before,sizeof(out)));
}
static uint32_t read_mock(const uint8_t *mock,uint32_t off)
{
    return (uint32_t)mock[off]|((uint32_t)mock[off+1]<<8)|((uint32_t)mock[off+2]<<16)|((uint32_t)mock[off+3]<<24);
}
static void test_exact(void)
{
    struct fixture f,saved;
    struct ale_dma_register_plan plan;
    uint8_t mock[0x2000];
    unsigned int i,j;
    /* Independent numeric reference from pinned NetBSD ale_init. */
    const uint32_t offset[12]={0x1540,0x154c,0x155c,0x1544,0x1548,0x1840,0x1820,0x1824,0x15f4,0x15f5,0x1558,0x1534};
    const uint32_t value[12]={0,0x00100000,256,0x00200000,0x00300000,0x00400000,0x00401000,0x00402000,1,1,196608,1};
    const uint8_t width[12]={4,4,4,4,4,4,4,4,1,1,4,4};
    const unsigned int kind[12]={0,0,0,0,0,0,0,0,1,1,0,2};
    init(&f,256); memcpy(&saved,&f,sizeof(saved));
    assert(make(&f,&plan)==0 && matches(&f,&plan)==0);
    assert(!memcmp(&f,&saved,sizeof(f)));
    assert(plan.generation==42 && plan.rx_ticket[0]==1 && plan.rx_ticket[1]==2 && plan.tx_ticket==1);
    assert(plan.tx_entries==256 && plan.tx_capacity==253 && plan.rx_page_bytes==196608 && plan.rx_backing_bytes==198144);
    assert(plan.count==12 && plan.common_high==0 && plan.bar_base==0xf0000000 && plan.bar_bytes==0x4000);
    memset(mock,0xaa,sizeof(mock));
    for(i=0;i<12;i++) {
        const struct ale_dma_plan_step *p=&plan.step[i];
        assert(p->offset==offset[i] && p->value==value[i] && p->width==width[i] && (unsigned int)p->kind==kind[i]);
        assert(p->offset+p->width<=sizeof(mock));
        /* Mock only: byte array, never a hardware callback or pointer. */
        for(j=0;j<p->width;j++) mock[p->offset+j]=(uint8_t)(p->value>>(8*j));
    }
    for(i=0;i<12;i++) if(width[i]==4) assert(read_mock(mock,offset[i])==value[i]);
    assert(mock[0x15f4]==1 && mock[0x15f5]==1 && mock[0x15f6]==0xaa && mock[0x15f7]==0xaa);
    assert(read_mock(mock,0x1480)==0xaaaaaaaa && read_mock(mock,0x1580)==0xaaaaaaaa);
    assert(read_mock(mock,0x15a0)==0xaaaaaaaa && read_mock(mock,0x15c0)==0xaaaaaaaa && read_mock(mock,0x1604)==0xaaaaaaaa);
}
static void test_layout(void)
{
    struct fixture f,copy;
    struct ale_dma_register_plan plan;
    unsigned int i,j;
    uint64_t high=UINT64_C(0x1234567800000000);
    init(&f,256); copy=f;
    for(i=0;i<6;i++) {
        f=copy; f.l.region[i].bytes--; reject(&f,0);
        f=copy; f.l.region[i].bytes++; reject(&f,0);
        f=copy; f.l.region[i].address+= (i==0?8:32); reject(&f,0);
        f=copy; f.l.region[i].address=0; reject(&f,0);
        f=copy; f.l.region[i].segments=0; reject(&f,0);
        f=copy; f.l.region[i].segments=2; reject(&f,0);
        f=copy; f.l.region[i].generation++; reject(&f,0);
        f=copy; f.l.region[i].lease_id=0; reject(&f,0);
        f=copy; f.l.region[i].evidence|=0x20; reject(&f,0);
        for(j=0;j<5;j++) { f=copy; f.l.region[i].evidence&=~(1U<<j); reject(&f,0); }
    }
    for(i=0;i<6;i++) for(j=0;j<i;j++) {
        f=copy; f.l.region[i].address=f.l.region[j].address; reject(&f,0);
        f=copy; f.l.region[i].lease_id=f.l.region[j].lease_id; reject(&f,0);
    }
    f=copy; f.l.region[1].bytes=196608; reject(&f,0); /* missing guard */
    f=copy; f.l.region[4].address=f.l.region[1].address+0x30000; reject(&f,0); /* overlaps backing tail */
    f=copy; f.l.region[4].address=f.l.region[1].address+0x31000; assert(make(&f,&plan)==0);
    f=copy; f.l.region[3].address=f.p.bar_base; reject(&f,0);
    f=copy; f.l.address_bits=64; reject(&f,0); assert(model(&f,&plan)==0);
    for(i=0;i<6;i++) f.l.region[i].address+=high;
    assert(model(&f,&plan)==0 && plan.common_high==0x12345678 && plan.step[0].value==0x12345678);
    assert(plan.step[1].value==0x00100000 && plan.step[5].value==0x00400000);
    reject(&f,0);
    f.l.region[4].address+=UINT64_C(0x100000000); reject(&f,1); /* different upper window */
    f=copy; f.l.address_bits=64; f.l.region[1].address=0xfffff000U; reject(&f,1); /* crosses 4 GiB */
    f=copy; f.l.region[0].address=0xfffff000U; assert(make(&f,&plan)==0); /* exact last byte */
    f=copy; f.l.address_bits=64;
    for(i=0;i<6;i++) f.l.region[i].address+=UINT64_C(0xffffffff00000000);
    f.l.region[0].address=UINT64_C(0xfffffffffffff000);
    assert(model(&f,&plan)==0 && plan.common_high==UINT32_MAX);
    f.l.region[1].address=UINT64_C(0xfffffffffffff000); reject(&f,1); /* overflow */
    f=copy; f.l.address_bits=48; reject(&f,1);
}
static void test_precondition(void)
{
    struct fixture f,base;
    unsigned int i;
    init(&base,256);
    for(i=0;i<4;i++){ f=base; f.p.evidence&=~(1U<<i); reject(&f,0); }
    f=base; f.p.evidence|=0x10; reject(&f,0);
    f=base; f.p.generation=0; reject(&f,0);
    f=base; f.p.vendor=0x8086; reject(&f,0);
    f=base; f.p.product=0x2048; reject(&f,0);
    f=base; f.p.class_code=3; reject(&f,0);
    f=base; f.p.subclass=1; reject(&f,0);
    f=base; f.p.pci_command|=0x4; reject(&f,0);
    f=base; f.p.pci_command&=~0x2; reject(&f,0);
    f=base; f.p.pci_command&=~0x400; reject(&f,0);
    f=base; f.p.pci_command=UINT16_MAX; reject(&f,0);
    f=base; f.p.master_cfg|=MASTER_RESET; reject(&f,0);
    f=base; f.p.master_cfg=UINT32_MAX; reject(&f,0);
    f=base; f.p.intr_mask=1; reject(&f,0);
    f=base; f.p.idle_status=1; reject(&f,0);
    f=base; f.p.txq_cfg=TXQ_CFG_ENB; reject(&f,0);
    f=base; f.p.rxq_cfg=RXQ_CFG_ENB; reject(&f,0);
    f=base; f.p.dma_cfg=DMA_CFG_TXCMB_ENB; reject(&f,0);
    f=base; f.p.dma_cfg=DMA_CFG_RXCMB_ENB; reject(&f,0);
    f=base; f.p.mac_cfg=MAC_CFG_TX_ENB; reject(&f,0);
    f=base; f.p.mac_cfg=MAC_CFG_RX_ENB; reject(&f,0);
    f=base; f.p.bar_bytes=0x1000; reject(&f,0);
    f=base; f.p.raw_bar|=1; reject(&f,0);
    f=base; f.p.raw_bar|=4; f.p.bar_hi=1; reject(&f,0);
    f=base; f.p.io_space=1; reject(&f,0);
    f=base; f.p.bar_base+=0x4000; reject(&f,0);
}
static void test_fresh_and_match(void)
{
    struct fixture f,base;
    struct ale_dma_register_plan plan,bad;
    struct ale_tx_wire_batch batch;
    struct ale_tx_segment segment={0x00500000,60};
    uint64_t ticket;
    unsigned int i;
    init(&base,256); f=base; assert(make(&base,&plan)==0);
    assert(ale_tx_flow_admit(&f.tx,&segment,1,&batch)==0); reject(&f,0); assert(matches(&f,&plan)==EINVAL);
    assert(ale_tx_flow_publish_verified(&f.tx,&batch)==0); reject(&f,0);
    f=base; f.tx.observed=1; reject(&f,0);
    f=base; f.tx.packets.slots[1019]=1; reject(&f,0);
    f=base; f.tx.packets.cursor.producer=f.tx.packets.cursor.consumer=1; reject(&f,0);
    f=base; f.tx.next_ticket++; reject(&f,0);
    f=base; f.rx.pages[1].ticket=0; reject(&f,0);
    f=base; f.rx.pages[1].ticket=f.rx.pages[0].ticket; reject(&f,0);
    f=base; assert(ale_rx_flow_publish_verified(&f.rx,0,1)==0); reject(&f,0);
    f=base; f.rx.expected_sequence=1; reject(&f,0);
    f=base; f.rx.pages[0].producer=32; reject(&f,0);
    f=base; f.rx.pending_valid=1; reject(&f,0);
    f=base; f.rx.pair.active=1; reject(&f,0);
    f=base; f.rx.pair.pages[0].next_offset=96; reject(&f,0);
    f=base; f.rx.next_ticket=UINT64_MAX; reject(&f,0);
    for(i=0;i<12;i++) {
        bad=plan; bad.step[i].value^=1; assert(matches(&base,&bad)==EINVAL);
        bad=plan; bad.step[i].offset^=1; assert(matches(&base,&bad)==EINVAL);
        bad=plan; bad.step[i].width^=1; assert(matches(&base,&bad)==EINVAL);
        bad=plan; bad.step[i].kind=(enum ale_dma_plan_step_kind)99; assert(matches(&base,&bad)==EINVAL);
    }
    bad=plan; bad.count--; assert(matches(&base,&bad)==EINVAL);
    bad=plan; bad.tx_capacity++; assert(matches(&base,&bad)==EINVAL);
    bad=plan; bad.rx_backing_bytes--; assert(matches(&base,&bad)==EINVAL);
    bad=plan; bad.layout.region[0].lease_id++; assert(matches(&base,&bad)==EINVAL);
    f=base; f.l.region[0].lease_id=900; assert(make(&f,&bad)==0 && matches(&f,&plan)==EINVAL);
    f=base; f.p.generation=43; for(i=0;i<6;i++) f.l.region[i].generation=43;
    assert(make(&f,&bad)==0 && matches(&f,&plan)==EINVAL);
    f=base; assert(ale_rx_flow_reset_verified(&f.rx,0)==0); assert(ale_rx_flow_prepare_page(&f.rx,0,&ticket)==0);
    assert(ale_rx_flow_prepare_page(&f.rx,1,&ticket)==0); assert(make(&f,&bad)==0 && matches(&f,&plan)==EINVAL);
    f=base; f.tx.next_ticket=f.tx.publish_ticket=2; assert(make(&f,&bad)==0 && matches(&f,&plan)==EINVAL);
}
int main(void)
{
    struct fixture f;
    struct ale_dma_register_plan out;
    unsigned int entries,count=0;
    test_exact(); test_layout(); test_precondition(); test_fresh_and_match();
    for(entries=32;entries<=1020;entries+=4) {
        init(&f,entries); assert(make(&f,&out)==0);
        assert(out.tx_capacity==entries-3 && out.step[2].value==entries && out.layout.region[0].bytes==entries*16);
        assert(matches(&f,&out)==0); count++;
    }
    printf("ALE actual DMA plan: %u exact ring layouts, inert MMIO sequence and fail-closed controls passed\n",count);
    return 0;
}
