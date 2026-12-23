#!/usr/bin/env python3
"""Exercise the actual libvirtio transport with fake PCI, port I/O and VM."""
from pathlib import Path
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
LIB = ROOT / "minix/lib/libvirtio"
STUB = r"""
#ifndef TEST_STUB_H
#define TEST_STUB_H
#include <stdint.h>
#include <stddef.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include <assert.h>
#include <setjmp.h>
typedef uint8_t u8_t;
typedef uint16_t u16_t;
typedef uint32_t u32_t;
typedef uint64_t u64_t;
typedef int32_t i32_t;
typedef unsigned long phys_bytes;
struct vumap_phys { phys_bytes vp_addr; size_t vp_size; };
#define OK 0
#define MAPVEC_NR 64
#define AC_ALIGN4K 1
#define PAGE_SIZE 4096
#define PCI_SUBDID 0x2e
#define PCI_BAR 0x10
#define PCI_ILR 0x3c
#define PCI_CR 4
#define PCI_CR_MEM_EN 2
#define PCI_CR_IO_EN 1
#define PCI_CR_MAST_EN 4
#define SELF 0
#define __insn_barrier() __asm__ volatile("" ::: "memory")
static jmp_buf panic_env;
static int expecting_panic;
#define panic(...) do { if (expecting_panic) longjmp(panic_env,1); abort(); } while(0)
struct allocation { void *p; size_t size; };
static struct allocation allocations[128];
static unsigned nlive, attempts, fail_on, frees, delay_calls;
static unsigned irq_set, irq_removed, irq_status, reset_stuck, irq_remove_fail;
static unsigned config_reads, legacy_bar_size=0x40;
static u32_t host_features, guest_features;
static u16_t selected, queue_sizes[4] = {4,4,0,0};
static unsigned serial, port = 0xc000;
static int modern_mode, bad_modern_bar;
static uint8_t pci_cfg[256];
static uint8_t *mapped;
static unsigned maps, unmaps;
static void store32(uint8_t *p,uint32_t v) {
    for(unsigned i=0;i<4;i++) p[i]=(uint8_t)(v>>(i*8));
}
static void cap(unsigned pos,unsigned next,unsigned type,uint32_t off,uint32_t len) {
    pci_cfg[pos]=9; pci_cfg[pos+1]=next; pci_cfg[pos+2]=type==2?20:16;
    pci_cfg[pos+3]=type; pci_cfg[pos+4]=4;
    store32(pci_cfg+pos+8,off);store32(pci_cfg+pos+12,len);
}
static void modern_config(void) {
    memset(pci_cfg,0,sizeof(pci_cfg));
    pci_cfg[0]=0xf4;pci_cfg[1]=0x1a;pci_cfg[2]=0x42;pci_cfg[3]=0x10;
    pci_cfg[4]=6;pci_cfg[6]=0x10;pci_cfg[0x34]=0x40;pci_cfg[0x3c]=11;
    cap(0x40,0x50,1,0,56);cap(0x50,0x64,2,0x1000,0x100);store32(pci_cfg+0x60,4);
    cap(0x64,0x74,3,0x100,1);cap(0x74,0,4,0x200,64);
    modern_mode=1;
}

static void *alloc_contig(size_t n, unsigned flags, phys_bytes *phys) {
    (void)flags;
    if (++attempts == fail_on) return NULL;
    assert(n > 0 && nlive < 128);
    void *p;
    assert(posix_memalign(&p,4096,n) == 0);
    allocations[nlive++] = (struct allocation){p,n};
    if (phys) *phys = 0x100000 + (serial++ * 0x10000);
    return p;
}
static void free_contig(void *p,size_t n) {
    for (unsigned i=0; i<nlive; i++) if (allocations[i].p==p) {
        assert(allocations[i].size==n);
        allocations[i]=allocations[--nlive]; frees++; free(p); return;
    }
    abort();
}
static void pci_init(void) {}
static int pci_first_dev(int *i,u16_t *vid,u16_t *did) {
    *i=0; *vid=0x1af4; *did=modern_mode?0x1042:0x1001; return 1;
}
static int pci_next_dev(int *i,u16_t *vid,u16_t *did) {
    (void)i; (void)vid; (void)did; return 0;
}
static u16_t pci_attr_r16(int i,int r) {
    (void)i; return modern_mode?(pci_cfg[r]|(uint16_t)pci_cfg[r+1]<<8):2;
}
static u8_t pci_attr_r8(int i,int r) { (void)i; return modern_mode?pci_cfg[r]:11; }
static void pci_reserve(int i) { (void)i; }
static void pci_attr_w16(int i,int r,u16_t value) {
    (void)i; pci_cfg[r]=(uint8_t)value; pci_cfg[r+1]=(uint8_t)(value>>8);
}
static void *vm_map_phys(int who,void *base,size_t size) {
    (void)who; assert(modern_mode && !mapped && (uintptr_t)base==0x10000000 && size==0x4000);
    assert(!(pci_cfg[4]&4)); /* busmaster is off before mapping */
    mapped=calloc(1,size);assert(mapped);
    store32(mapped+4,1); /* selector-indexed features: both words fake bit 0 */
    mapped[0x12]=1;mapped[0x18]=4;mapped[0x1e]=3;
    store32(mapped+0x200,1000);maps++;return mapped;
}
static int vm_unmap_phys(int who,void *base,size_t size) {
    (void)who; assert(base==mapped && size==0x4000 && !(pci_cfg[4]&4));
    free(mapped);mapped=NULL;unmaps++;return OK;
}
static int pci_get_bar(int i,int r,u32_t *base,u32_t *size,int *io) {
    (void)i;
    if(modern_mode) {
        if(r!=PCI_BAR+16 || bad_modern_bar) return 1;
        *base=0x10000000; *size=0x4000; *io=0; return OK;
    }
    (void)r; *base=port; *size=legacy_bar_size; *io=1; return OK;
}
static int micro_delay(u32_t n) { assert(n==10000); delay_calls++; return OK; }
static int sys_irqsetpolicy(int irq,int policy,int *hook) {
    (void)irq; (void)policy; *hook=1; irq_set++; return OK;
}
static int sys_irqrmpolicy(int *hook) { assert(*hook==1); if (irq_remove_fail) return 1; irq_removed++; return OK; }
static int sys_irqenable(int *hook) { (void)hook; return OK; }
static int sys_irqdisable(int *hook) { (void)hook; return OK; }
static int sys_inb(int p,u32_t *r) {
    if(p >= (int)port+0x14) config_reads++;
    *r = p==(int)port+0x12 ? irq_status : 0; return OK;
}
static int sys_inw(int p,u32_t *r) {
    *r = p==(int)port+0xc ? queue_sizes[selected] : 0; return OK;
}
static int sys_inl(int p,u32_t *r) {
    *r = p==(int)port ? host_features : 0; return OK;
}
static int sys_outb(int p,u32_t val) {
    if (p==(int)port+0x12 && !(val==0 && reset_stuck)) irq_status=val;
    return OK;
}
static int sys_outw(int p,u32_t val) {
    if (p==(int)port+0xe) { assert(val<4); selected=val; } return OK;
}
static int sys_outl(int p,u32_t val) {
    if (p==(int)port+4) guest_features=val; return OK;
}
#endif
"""
FIXTURE = r"""
#include "virtio.c"
static struct virtio_device *device(void) {
    return virtio_setup_device(2,"fixture",NULL,0,1,0);
}
static void clean(struct virtio_device *d) {
    if (d->queues) virtio_free_queues(d);
    virtio_free_device(d);
    assert(nlive==0);
}
static void expect_panic_on_completion(struct virtio_device *d) {
    void *data;
    expecting_panic=1;
    if (setjmp(panic_env)==0) {
        virtio_from_queue(d,0,&data,NULL);
        abort();
    }
    expecting_panic=0;
}
int main(void) {
    struct virtio_feature f[]={{"unsupported",3,0,1},{"bit31",31,0,1}};
    assert(!is_matching_device(2,0x1af4,0x1042,2));
    assert(is_matching_device(2,0x1af4,0x1001,2));
    host_features=UINT32_C(1)<<31;
    struct virtio_device *d=virtio_setup_device(2,"features",f,2,1,0);
    assert(d && irq_status==3 && !d->indirect_supported);
    assert(guest_features == (UINT32_C(1)<<31));
    assert(f[0].host_support==0 && f[1].host_support==1);
    assert(virtio_alloc_queues(d,0)==EINVAL);
    queue_sizes[1]=0;
    assert(virtio_alloc_queues(d,2)==EINVAL && !d->queues && nlive==0);
    assert(d->num_queues==0 && irq_status==0);
    clean(d);
    queue_sizes[1]=4;
    for (unsigned fail=1; fail<=4; fail++) {
        d=device(); assert(d);
        attempts=0; fail_on=fail;
        assert(virtio_alloc_queues(d,2)==ENOMEM && !d->queues && nlive==0);
        fail_on=0; clean(d);
    }
    d=device(); assert(d);
    assert(virtio_alloc_queues(d,2)==OK && nlive==4);
    assert(virtio_alloc_queues(d,2)==EBUSY);
    virtio_device_ready(d);
    assert(irq_status==7 && irq_set==1);
    virtio_reset_device(d);
    assert(irq_removed==1 && irq_status==0);
    clean(d);
    assert(irq_removed==1);

    /* A failed IRQ cleanup cannot skip transport reset. */
    d=device(); assert(d && virtio_alloc_queues(d,1)==OK);
    virtio_device_ready(d);
    irq_remove_fail=1;
    expecting_panic=1;
    if (setjmp(panic_env)==0) {
        virtio_reset_device(d);
        abort();
    }
    expecting_panic=0;
    assert(irq_status==0 && !(pci_cfg[4]&4) && d->irq_registered);
    irq_remove_fail=0;
    clean(d);

    /* The optional legacy config area is bounded by the BAR. */
    legacy_bar_size=0x14;
    d=device(); assert(d);
    u8_t mac[6]={1,2,3,4,5,6};
    config_reads=0;
    assert(virtio_config_mac(d,mac)==EINVAL && config_reads==0);
    assert(mac[0]==1 && mac[5]==6);
    clean(d);
    legacy_bar_size=0x40;
    d=device(); assert(d);
    assert(virtio_config_mac(d,mac)==OK && config_reads==6);
    clean(d);

    d=device(); assert(d && virtio_alloc_queues(d,1)==OK);
    reset_stuck=1; delay_calls=0;
    expecting_panic=1;
    if (setjmp(panic_env)==0) {
        virtio_free_queues(d);
        abort();
    }
    expecting_panic=0;
    assert(delay_calls==100 && nlive==2 && d->queues!=NULL);
    reset_stuck=0;
    clean(d);

    d=device(); assert(d && virtio_alloc_queues(d,1)==OK);
    virtio_device_ready(d);
    struct virtio_queue *q=&d->queues[0];
    struct vumap_phys buffer={0x200000,32};
    int tokens[4]={1,2,3,4};
    void *data;
    for(unsigned i=0;i<4;i++) {
        assert(virtio_to_queue(d,0,&buffer,1,&tokens[i])==0);
        q->vring.used->ring[i]=(struct vring_used_elem){i,32};
    }
    assert(q->free_num==0);
    assert(virtio_to_queue(d,0,&buffer,1,&tokens[0])==EAGAIN);
    assert(q->free_num==0 && q->vring.avail->idx==4);
    q->vring.used->idx=4;
    for(unsigned i=0;i<4;i++) {
        assert(virtio_from_queue(d,0,&data,NULL)==0 && data==&tokens[i]);
    }
    assert(q->last_used==4 && q->free_num==4);
    assert(virtio_from_queue(d,0,&data,NULL)==-1);
    q->last_used=65534; q->vring.used->idx=65534;
    for(unsigned i=0;i<2;i++) {
        unsigned head=q->free_head;
        assert(virtio_to_queue(d,0,&buffer,1,&tokens[i])==0);
        q->vring.used->ring[(65534+i)%4]=(struct vring_used_elem){head,32};
    }
    q->vring.used->idx=0;
    assert(virtio_from_queue(d,0,&data,NULL)==0 && data==&tokens[0]);
    assert(virtio_from_queue(d,0,&data,NULL)==0 && data==&tokens[1]);
    assert(q->last_used==0 && q->free_num==4);
    unsigned head=q->free_head;
    assert(virtio_to_queue(d,0,&buffer,1,&tokens[0])==0);
    q->vring.used->ring[0]=(struct vring_used_elem){4,0};
    q->vring.used->idx=1;
    expect_panic_on_completion(d);
    assert(irq_status==0 && !(pci_cfg[4]&4));
    assert(q->last_used==0 && q->free_num==3);
    q->vring.used->ring[0].id=head;
    q->vring.desc[head].flags=VRING_DESC_F_NEXT;
    q->vring.desc[head].next=head;
    expect_panic_on_completion(d);
    assert(irq_status==0 && !(pci_cfg[4]&4));
    assert(q->last_used==0 && q->free_num==3);
    clean(d);

    host_features=(UINT32_C(1)<<VIRTIO_RING_F_INDIRECT_DESC);
    attempts=0; fail_on=1;
    assert(device()==NULL && nlive==0); /* no memset(NULL) */
    fail_on=0;
    d=device(); assert(d && d->indirect_supported && guest_features==host_features);
    assert(virtio_alloc_queues(d,1)==OK);
    struct vumap_phys buffers[4]={buffer,buffer,buffer,buffer};
    q=&d->queues[0]; head=q->free_head;
    assert(virtio_to_queue(d,0,buffers,4,&tokens[0])==0);
    assert(q->vring.desc[head].flags==VRING_DESC_F_INDIRECT && q->free_num==3);
    assert(virtio_to_queue(d,0,buffers,4,&tokens[1])==EAGAIN && q->free_num==3);
    assert(virtio_to_queue(d,0,buffers,3,&tokens[1])==0 && q->free_num==0);
    q->vring.used->ring[0]=(struct vring_used_elem){head,4};
    q->vring.used->idx=1;
    assert(virtio_from_queue(d,0,&data,NULL)==0 && data==&tokens[0]);
    assert(q->free_num==1 && d->indirect[0].in_use==0);
    clean(d);
    /* Actual PCI discovery/MMIO mapping path for modern-only hardware.
     * Bad BAR cannot fall back to the legacy port interface.
     */
    modern_config();bad_modern_bar=1;
    assert(device()==NULL && maps==0 && !(pci_cfg[4]&4));
    modern_config();bad_modern_bar=0;
    d=device();assert(d && virtio_is_modern(d) && maps==1 && mapped);
    assert(virtio_sread64(d,0)==1000 && mapped[0x14]==11);
    assert(virtio_alloc_queues(d,1)==OK && mapped[0x1c]==1);
    virtio_device_ready(d);
    assert(mapped[0x14]==15 && (pci_cfg[4]&4) && !(pci_cfg[5]&4));
    mapped[0x100c]=0xff;mapped[0x100d]=0xff;
    assert(virtio_to_queue(d,0,&buffer,1,&tokens[0])==OK);
    assert(mapped[0x100c]==0 && mapped[0x100d]==0);
    q=&d->queues[0];q->vring.used->ring[0]=(struct vring_used_elem){0,32};
    q->vring.used->idx=1;mapped[0x100]=1;
    assert(virtio_had_irq(d)&&virtio_from_queue(d,0,&data,NULL)==0 && data==&tokens[0]);
    clean(d);assert(!mapped && unmaps==1 && !(pci_cfg[4]&4) && (pci_cfg[5]&4));
    puts("VirtIO queue, reset, allocation, negotiation and malformed completion fixtures passed");
    return 0;
}
"""

with tempfile.TemporaryDirectory() as tmp:
    path = Path(tmp)
    (path / "stub.h").write_text(STUB)
    for name in ("machine/pci.h", "machine/vmparam.h", "minix/syslib.h", "minix/sysutil.h", "minix/vm.h"):
        p = path / name
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text('#include "stub.h"\n')
    (path / "fixture.c").write_text('#include "stub.h"\n' + FIXTURE)
    subprocess.run(["cc", "-std=gnu99", "-O1", "-g", "-fsanitize=undefined",
                    "-fno-sanitize-recover=all", "-I", str(path),
                    "-I", str(LIB), "-I", str(ROOT / "minix/include"),
                    str(path / "fixture.c"), str(LIB / "virtio_modern.c"),
                    str(LIB / "virtio_pci.c"), "-o", str(path / "fixture")], check=True)
    subprocess.run([str(path / "fixture")], check=True)

# These application buffers are referenced by live descriptor chains. The
# transport reset must precede their release, not just vring release.
for name, signature, reset, release in (
    ("storage/virtio_blk/virtio_blk.c", "virtio_blk_cleanup(void)\n{",
     "virtio_reset_device(blk_dev)", "virtio_blk_free_requests()"),
    ("net/virtio_net/virtio_net.c", "virtio_net_stop(void)\n{",
     "virtio_reset_device(net_dev)", "free_contig(data_vir"),
):
    text = (ROOT / "minix/drivers" / name).read_text().split(signature, 1)[1]
    assert text.index(reset) < text.index(release)
