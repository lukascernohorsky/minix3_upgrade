/* Exact production RRS decoder tests. Every page and mailbox is inert
 * CPU data; no real packets, DMA, hardware or network interface. */
#include <assert.h>
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "ale_rx_wire.h"
#define NOMINAL 196608U
#define BACKING 198144U
static uint8_t page_bytes[BACKING];
static uint8_t cmb[5]; /* deliberately unaligned sample */

static void put32(uint8_t *p, uint32_t v)
{
    unsigned int i;
    for (i=0;i<4;i++) p[i]=(uint8_t)(v>>(i*8U));
}
static void produce(uint32_t n) { put32(cmb+1,n); }
static uint32_t write_record(uint32_t off, uint16_t seq, uint32_t len, uint32_t flags)
{
    assert(off+16 <= BACKING);
    put32(page_bytes+off,0xa55a0000U|seq);
    put32(page_bytes+off+4,0xc0000000U|(len<<16)|0xabcdU);
    put32(page_bytes+off+8,flags);
    put32(page_bytes+off+12,0x12345678U);
    return off+16+len;
}
static uint32_t occupied(uint32_t n) { return ((16+n+31)/32)*32; }
static uint64_t start(struct ale_rx_flow *f,uint16_t seq)
{
    uint64_t ticket=0;
    assert(ale_rx_flow_init(f,seq)==0);
    assert(ale_rx_flow_prepare_page(f,0,&ticket)==0 && ticket==1);
    assert(ale_rx_flow_publish_verified(f,0,ticket)==0);
    return ticket;
}
static int peek(struct ale_rx_flow *f,uint32_t page,uint64_t t,struct ale_rx_wire_record *r)
{
    return ale_rx_flow_peek(f,page,t,page_bytes,sizeof(page_bytes),cmb+1,4,r);
}
static void test_exact(void)
{
    struct ale_rx_flow f,saved;
    struct ale_rx_wire_record r,before,wrong;
    uint64_t t=start(&f,65534), none=99;
    uint32_t end;
    static const uint8_t status[16]={0xfe,0xff,0x5a,0xa5,0xcd,0xab,0x40,0xc0,
        0x00,0x02,0x40,0x00,0x78,0x56,0x34,0x12};
    memcpy(page_bytes,status,sizeof(status)); produce(80);
    assert(peek(&f,0,t,&r)==0);
    assert(r.sequence==65534 && r.flags==(ALE_RX_WIRE_ERROR|ALE_RX_WIRE_IPCSUM_NOK));
    assert(r.checksum_raw==0xabcd && r.vlan_raw==0x1234 && r.disposition==ALE_RX_WIRE_DELIVER);
    assert(r.step.record.record_offset==0 && r.step.record.frame_offset==16 && r.step.record.frame_bytes==64);
    assert(r.step.record.frame_no_fcs_bytes==60 && r.step.record.occupied_bytes==96 && r.step.record.next_offset==96);
    assert(f.pair.pages[0].next_offset==0 && f.expected_sequence==65534 && f.pending_valid);
    memcpy(&saved,&f,sizeof(saved)); memcpy(&before,&r,sizeof(before));
    assert(peek(&f,0,t,&r)==EBUSY);
    assert(ale_rx_flow_select_next(&f)==EBUSY);
    assert(ale_rx_flow_recycle_verified(&f,0,t,&none)==EBUSY && none==99);
    wrong=r; wrong.flags^=1; assert(ale_rx_flow_retire(&f,&wrong)==EINVAL);
    wrong=r; wrong.step.record.frame_no_fcs_bytes++; assert(ale_rx_flow_retire(&f,&wrong)==EINVAL);
    wrong=r; wrong.ticket++; assert(ale_rx_flow_retire(&f,&wrong)==EINVAL);
    assert(!memcmp(&f,&saved,sizeof(f)) && !memcmp(&r,&before,sizeof(r)));
    assert(ale_rx_flow_retire(&f,&r)==0 && f.expected_sequence==65535 && !f.pending_valid);
    assert(!memcmp(page_bytes,status,sizeof(status)) && cmb[1]==80 && !cmb[2] && !cmb[3] && !cmb[4]);
    assert(f.pair.pages[0].next_offset==96);
    assert(ale_rx_flow_retire(&f,&r)==EINVAL);
    /* Raw producer may stop before alignment padding. Same sample is empty. */
    assert(peek(&f,0,t,&r)==EAGAIN);
    produce(79); assert(peek(&f,0,t,&r)==EIO);
    produce(111); assert(peek(&f,0,t,&r)==EAGAIN && f.pages[0].producer==111);
    produce(109); assert(peek(&f,0,t,&r)==EIO);
    end=write_record(96,65535,1522,0);
    produce(112); assert(peek(&f,0,t,&r)==EAGAIN && f.pages[0].producer==112);
    produce(end); assert(peek(&f,0,t,&r)==0 && r.step.record.frame_no_fcs_bytes==1518);
    assert(ale_rx_flow_retire(&f,&r)==0 && f.expected_sequence==0);
    end=write_record(f.pair.pages[0].next_offset,1,64,0);
    produce(end); memcpy(&saved,&f,sizeof(saved)); memcpy(&before,&r,sizeof(before));
    assert(peek(&f,0,t,&r)==EIO);
    assert(!memcmp(&f,&saved,sizeof(f)) && !memcmp(&r,&before,sizeof(r)));
    write_record(f.pair.pages[0].next_offset,0,64,0);
    assert(peek(&f,0,t,&r)==0);
    /* Corrupt a pending CPU copy so it claims more bytes than observed. */
    f.pending.step.record.frame_bytes=128; f.pending.step.record.frame_no_fcs_bytes=124;
    f.pending.step.record.occupied_bytes=160; f.pending.step.record.next_offset+=64;
    wrong=f.pending; memcpy(&saved,&f,sizeof(saved));
    assert(ale_rx_flow_retire(&f,&wrong)==EINVAL && !memcmp(&f,&saved,sizeof(f)));
}
static unsigned int test_lengths(void)
{
    struct ale_rx_flow f;
    struct ale_rx_wire_record r;
    uint64_t t;
    unsigned int n,align,tested=0;
    for(n=0;n<=1522;n++) for(align=0;align<2;align++) {
        uint32_t flags=n<64 ? ALE_RX_WIRE_RUNT|ALE_RX_WIRE_ERROR : 0;
        t=start(&f,7); write_record(0,7,n,flags);
        produce(align ? occupied(n):16+n);
        assert(peek(&f,0,t,&r)==0);
        assert(r.step.record.frame_bytes==n && r.step.record.occupied_bytes==occupied(n));
        assert(r.step.record.frame_no_fcs_bytes==(n<64?0:n-4));
        assert(r.disposition==(n<64?ALE_RX_WIRE_DROP_LINK_ERROR:ALE_RX_WIRE_DELIVER));
        assert(ale_rx_flow_retire(&f,&r)==0 && f.expected_sequence==8);
        assert(f.pair.pages[0].next_offset==occupied(n));
        assert(peek(&f,0,t,&r)==EAGAIN);
        tested++;
    }
    return tested;
}
static void test_status(void)
{
    const uint32_t fatal[]={ALE_RX_WIRE_CRC,ALE_RX_WIRE_CODE,ALE_RX_WIRE_DRIBBLE,
        ALE_RX_WIRE_RUNT,ALE_RX_WIRE_OFLOW,ALE_RX_WIRE_TRUNC};
    const uint32_t soft[]={ALE_RX_WIRE_IPCSUM_NOK,ALE_RX_WIRE_TCP_UDPCSUM_NOK,ALE_RX_WIRE_LENGTH_NOK};
    struct ale_rx_flow f,saved;
    struct ale_rx_wire_record r,before;
    uint64_t t;
    unsigned int i,j,n;
    for(i=0;i<sizeof(fatal)/sizeof(fatal[0]);i++) for(j=0;j<2;j++) for(n=0;n<=64;n+=64) {
        t=start(&f,0); produce(write_record(0,0,n,fatal[i]|(j?ALE_RX_WIRE_ERROR:0)));
        assert(peek(&f,0,t,&r)==0 && r.disposition==ALE_RX_WIRE_DROP_LINK_ERROR && !r.step.record.frame_no_fcs_bytes);
        assert(ale_rx_flow_retire(&f,&r)==0);
    }
    for(i=0;i<sizeof(soft)/sizeof(soft[0]);i++) {
        t=start(&f,0); produce(write_record(0,0,64,soft[i]|ALE_RX_WIRE_ERROR));
        assert(peek(&f,0,t,&r)==0 && r.disposition==ALE_RX_WIRE_DELIVER && r.step.record.frame_no_fcs_bytes==60);
    }
    t=start(&f,0); produce(write_record(0,0,64,ALE_RX_WIRE_VLAN));
    assert(peek(&f,0,t,&r)==0 && r.disposition==ALE_RX_WIRE_DROP_VLAN_METADATA && !r.step.record.frame_no_fcs_bytes);
    t=start(&f,0); produce(write_record(0,0,64,ALE_RX_WIRE_ERROR));
    assert(peek(&f,0,t,&r)==0 && r.disposition==ALE_RX_WIRE_DROP_UNKNOWN_ERROR);
    t=start(&f,0); memcpy(&saved,&f,sizeof(saved)); memset(&r,0x5a,sizeof(r)); memcpy(&before,&r,sizeof(before));
    produce(write_record(0,0,63,0)); assert(peek(&f,0,t,&r)==EIO);
    produce(write_record(0,0,3,ALE_RX_WIRE_ERROR|ALE_RX_WIRE_IPCSUM_NOK)); assert(peek(&f,0,t,&r)==EIO);
    produce(write_record(0,0,1523,ALE_RX_WIRE_TRUNC)); assert(peek(&f,0,t,&r)==EIO);
    produce(write_record(0,0,16383,0)); assert(peek(&f,0,t,&r)==EIO);
    produce(UINT32_MAX); assert(peek(&f,0,t,&r)==EIO);
    produce(BACKING+1); assert(peek(&f,0,t,&r)==EIO);
    produce(96); write_record(0,0,64,0);
    assert(ale_rx_flow_peek(&f,0,t,page_bytes,79,cmb+1,4,&r)==EAGAIN);
    assert(ale_rx_flow_peek(&f,0,t,page_bytes,BACKING+1,cmb+1,4,&r)==EINVAL);
    assert(ale_rx_flow_peek(&f,0,t,page_bytes,BACKING,cmb+1,3,&r)==EINVAL);
    assert(ale_rx_flow_peek(&f,0,t,page_bytes,BACKING,cmb+1,5,&r)==EINVAL);
    assert(!memcmp(&f,&saved,sizeof(saved)) && !memcmp(&r,&before,sizeof(r)));
}
/* Fill exactly to one alignment unit before nominal page end, then append
 * a final maximal frame spanning the backing tail. Consume against one
 * stable producer sample as the pinned driver does. */
static unsigned int fill_consume(struct ale_rx_flow *f,uint32_t label,uint64_t ticket,int overrun)
{
    struct ale_rx_wire_record r;
    uint16_t seq=f->expected_sequence;
    uint32_t off=0, len, end=0;
    unsigned int count=0;
    while(off<NOMINAL-32) {
        len=(NOMINAL-32-off>=1568)?1522:64;
        assert(off+occupied(len)<=NOMINAL-32);
        write_record(off,seq++,len,0); off+=occupied(len); count++;
    }
    assert(off==NOMINAL-32);
    len=overrun?64:1522;
    end=write_record(off,seq++,len,0); count++;
    assert(overrun || off+occupied(len)==BACKING);
    produce(overrun ? off+occupied(len)+1 : end);
    for(unsigned int i=0;i<count-1;i++) {
        assert(peek(f,label,ticket,&r)==0 && !r.step.record.page_end);
        assert(ale_rx_flow_retire(f,&r)==0);
    }
    if(overrun) {
        assert(peek(f,label,ticket,&r)==EIO && f->pair.pages[label].next_offset==NOMINAL-32);
        return count-1;
    }
    assert(peek(f,label,ticket,&r)==0 && r.step.record.page_end && r.step.record.next_offset==BACKING);
    assert(ale_rx_flow_retire(f,&r)==0 && f->expected_sequence==seq);
    assert(peek(f,label,ticket,&r)==ENOSPC);
    return count;
}
static void test_pages(void)
{
    struct ale_rx_flow f,saved;
    struct ale_rx_wire_record r,stale;
    uint64_t a,b,new_a=99,new_b=99;
    uint16_t seq;
    assert(ale_rx_flow_init(&f,65534)==0);
    assert(ale_rx_flow_prepare_page(&f,0,&a)==0 && a==1);
    assert(ale_rx_flow_prepare_page(&f,1,&b)==0 && b==2);
    assert(ale_rx_flow_prepare_page(&f,0,&new_a)==EINVAL && new_a==99);
    produce(write_record(0,65534,64,0));
    assert(peek(&f,0,a,&r)==EINVAL); /* not published */
    assert(ale_rx_flow_publish_verified(&f,0,a)==0);
    assert(ale_rx_flow_publish_verified(&f,0,a)==EINVAL);
    assert(peek(&f,1,b,&r)==EINVAL);
    assert(peek(&f,0,a,&stale)==0 && ale_rx_flow_retire(&f,&stale)==0);
    /* A fresh flow for deterministic full-page geometry. */
    assert(ale_rx_flow_init(&f,65534)==0);
    assert(ale_rx_flow_prepare_page(&f,0,&a)==0 && ale_rx_flow_prepare_page(&f,1,&b)==0);
    assert(ale_rx_flow_publish_verified(&f,0,a)==0);
    assert(fill_consume(&f,0,a,0)==132);
    seq=f.expected_sequence; assert(seq==(uint16_t)(65534U+132U));
    assert(ale_rx_flow_select_next(&f)==ENOSPC); /* next not published */
    assert(ale_rx_flow_recycle_verified(&f,0,a,&new_a)==EBUSY && new_a==99);
    assert(ale_rx_flow_publish_verified(&f,1,b)==0);
    assert(ale_rx_flow_select_next(&f)==0);
    assert(ale_rx_flow_recycle_verified(&f,0,b,&new_a)==EINVAL && new_a==99);
    assert(ale_rx_flow_recycle_verified(&f,0,a,&new_a)==0 && new_a==3);
    assert(ale_rx_flow_publish_verified(&f,0,a)==EINVAL);
    assert(ale_rx_flow_publish_verified(&f,0,new_a)==0);
    assert(fill_consume(&f,1,b,0)==132);
    assert(f.expected_sequence==(uint16_t)(seq+132U));
    assert(ale_rx_flow_select_next(&f)==0);
    assert(ale_rx_flow_recycle_verified(&f,1,b,&new_b)==0 && new_b==4);
    assert(ale_rx_flow_publish_verified(&f,1,new_b)==0);
    seq=f.expected_sequence; produce(write_record(0,seq,64,0));
    assert(peek(&f,0,a,&r)==EINVAL); /* stale generation, same page */
    produce(write_record(0,(uint16_t)(seq-1),64,0)); assert(peek(&f,0,new_a,&r)==EIO);
    produce(write_record(0,seq,64,0)); assert(peek(&f,0,new_a,&r)==0);
    assert(ale_rx_flow_retire(&f,&stale)==EINVAL); /* stale page ticket */
    assert(ale_rx_flow_retire(&f,&r)==0);
    /* A separately qualified full reset invalidates outstanding records,
     * preserves ticket progression, and resets the global sequence. */
    produce(write_record(f.pair.pages[0].next_offset,f.expected_sequence,64,0));
    assert(peek(&f,0,new_a,&stale)==0);
    assert(ale_rx_flow_reset_verified(&f,0)==0 && !f.pending_valid && f.expected_sequence==0);
    assert(ale_rx_flow_prepare_page(&f,0,&a)==0 && a==5);
    assert(ale_rx_flow_publish_verified(&f,0,new_a)==EINVAL);
    assert(ale_rx_flow_publish_verified(&f,0,a)==0);
    assert(ale_rx_flow_retire(&f,&stale)==EINVAL);
    produce(write_record(0,0,64,0)); assert(peek(&f,0,new_a,&r)==EINVAL);
    assert(fill_consume(&f,0,a,1)==131);
    assert(ale_rx_flow_select_next(&f)==EBUSY);
    f.next_ticket=UINT64_MAX; memcpy(&saved,&f,sizeof(saved));
    assert(ale_rx_flow_prepare_page(&f,1,&new_b)==EOVERFLOW && !memcmp(&f,&saved,sizeof(f)));
}
int main(void)
{
    unsigned int tested;
    test_exact(); tested=test_lengths(); test_status(); test_pages();
    printf("ALE actual RX wire: %u exact length/producer combinations, status and two-page lifecycle passed\n",tested);
    return 0;
}
