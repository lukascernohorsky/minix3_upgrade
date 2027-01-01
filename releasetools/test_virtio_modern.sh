#!/bin/sh
# Exercise real modern transport C code against a simulated PCI register bank.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
cat > "$tmp/test.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "virtio_modern.h"
#include "virtio_input_core.h"

struct fake {
    uint8_t mem[0x1200];
    uint32_t offered[2], accepted[2], feature_sel, guest_sel;
    uint16_t queue, max[2], enable[2], notify[2];
    uint64_t address[2][3];
    unsigned delay_calls, writes, kicks;
    uint16_t kicked_queue;
    uint32_t kicked_offset;
    int reject, stuck, generation_changes;
    int input_mode, fail_read, fail_write, ignore_sub, fail_status, input_absent;
    unsigned input_limit;
    unsigned input_reads, input_writes;
};
static int read_reg(void *ctx,unsigned bar,uint32_t off,unsigned width,uint32_t *v)
{
    struct fake *f=ctx;
    assert(bar==4 && off+width<=sizeof(f->mem));
    assert(width==1||width==2||width==4);
    if(f->input_mode && off>=0x200 && off<0x288) {
        unsigned idx=off-0x200;
        assert(idx+width<=f->input_limit);
        assert(idx<3 || (idx>=8 && idx+width<=8U+f->mem[0x202]));
        assert(width==(idx>=8 && f->mem[0x200]==VIRTIO_INPUT_ABS_SELECT?4U:1U));
        f->input_reads++;
        if(f->fail_read) return EIO;
        *v=0;if(!f->input_absent)for(unsigned i=0;i<width;i++) *v|=(uint32_t)f->mem[off+i]<<(8*i);
        if(f->generation_changes){if(f->generation_changes>0)f->generation_changes--;f->mem[0x15]++;}
        if(f->fail_status)f->mem[0x14]=64;
        return 0;
    }
    if(off==0x04 && width==4) *v=f->offered[f->feature_sel];
    else if(off==0x12 && width==2) *v=2;
    else if(off==0x18 && width==2) *v=f->max[f->queue];
    else if(off==0x1c && width==2) *v=f->enable[f->queue];
    else if(off==0x1e && width==2) *v=f->notify[f->queue];
    else {
        *v=0;
        for(unsigned i=0;i<width;i++) *v|=(uint32_t)f->mem[off+i]<<(8*i);
        if(off>=0x200 && off<0x240 && f->generation_changes) {
            if(f->generation_changes>0) f->generation_changes--;
            f->mem[0x15]++;
        }
    }
    return 0;
}
static int write_reg(void *ctx,unsigned bar,uint32_t off,unsigned width,uint32_t v)
{
    struct fake *f=ctx;
    assert(bar==4 && off+width<=sizeof(f->mem));
    f->writes++;
    if(f->input_mode && off>=0x200 && off<0x288) {
        assert(width==1 && (off==0x200||off==0x201));
        assert(off-0x200+width<=f->input_limit);f->input_writes++;
        if(f->fail_write)return EIO;
        if(!f->ignore_sub || off!=0x201)f->mem[off]=(uint8_t)v;
        return 0;
    }
    if(off==0x00 && width==4) {assert(v<=1);f->feature_sel=v;}
    else if(off==0x08 && width==4) {assert(v<=1);f->guest_sel=v;}
    else if(off==0x0c && width==4) f->accepted[f->guest_sel]=v;
    else if(off==0x14 && width==1) {
        if(v==0 && f->stuck) return 0;
        if(v==0) {f->enable[0]=f->enable[1]=0;f->accepted[0]=f->accepted[1]=0;}
        if(f->reject && (v&8)) v&=~8U;
        f->mem[off]=(uint8_t)v;
    } else if(off==0x16 && width==2) {assert(v<2);f->queue=v;}
    else if(off==0x18 && width==2) f->max[f->queue]=(uint16_t)v;
    else if(off==0x1c && width==2) f->enable[f->queue]=(uint16_t)v;
    else if(off>=0x20 && off<0x38 && width==4) {
        unsigned index=(off-0x20)/8;
        if((off-0x20)%8==0) f->address[f->queue][index]=(f->address[f->queue][index]&UINT64_C(0xffffffff00000000))|v;
        else f->address[f->queue][index]=(f->address[f->queue][index]&UINT64_C(0xffffffff))|((uint64_t)v<<32);
    } else if(off>=0x1000 && width==2) {
        f->kicks++; f->kicked_queue=(uint16_t)v; f->kicked_offset=off;
    } else assert(!"unexpected write");
    return 0;
}
static void delay(void *ctx,unsigned micros)
{
    struct fake *f=ctx; assert(micros==10000);f->delay_calls++;
}
static void setup(struct virtio_modern *t,struct fake *f)
{
    memset(t,0,sizeof(*t));memset(f,0,sizeof(*f));
    t->layout.common=(struct virtio_pci_region){0,56,4};
    t->layout.notify=(struct virtio_pci_region){0x1000,0x100,4};
    t->layout.isr=(struct virtio_pci_region){0x100,1,4};
    t->layout.device=(struct virtio_pci_region){0x200,64,4};
    t->layout.notify_multiplier=4;
    t->io=(struct virtio_modern_io){f,read_reg,write_reg,delay};
    f->max[0]=f->max[1]=256;f->notify[0]=3;f->notify[1]=7;
    f->offered[0]=(1U<<28)|(1U<<9);
    f->offered[1]=3; /* version 1 + ACCESS_PLATFORM (not negotiated) */
}
static void input_config(void)
{
    struct virtio_modern t;struct fake f;
    uint8_t out[VIRTIO_INPUT_CONFIG_BYTES], original[VIRTIO_INPUT_CONFIG_BYTES];
    setup(&t,&f);f.input_mode=1;t.layout.device.length=f.input_limit=11;
    f.mem[0x14]=11;f.mem[0x202]=3;
    memset(f.mem+0x203,0xff,VIRTIO_INPUT_CONFIG_BYTES-3);
    f.mem[0x208]=0x12;f.mem[0x209]=0x34;f.mem[0x20a]=0x56;
    memset(out,0xa5,sizeof(out));
    f.generation_changes=1;
    assert(virtio_modern_input_config_query(&t,VIRTIO_INPUT_BITS_SELECT,1,out,sizeof(out))==0);
    assert(out[0]==VIRTIO_INPUT_BITS_SELECT&&out[1]==1&&out[2]==3&&out[8]==0x12&&out[10]==0x56);
    for(unsigned i=3;i<8;i++)assert(!out[i]);
    for(unsigned i=11;i<sizeof(out);i++)assert(!out[i]);
    assert(f.input_writes==2&&f.input_reads==24);
    t.layout.device.length=f.input_limit=8;
    f.mem[0x202]=0;
    assert(virtio_modern_input_config_query(&t,VIRTIO_INPUT_BITS_SELECT,17,out,sizeof(out))==0&&out[2]==0);
    f.input_absent=1;
    assert(virtio_modern_input_config_query(&t,VIRTIO_INPUT_BITS_SELECT,2,out,sizeof(out))==0&&out[0]==VIRTIO_INPUT_BITS_SELECT&&out[1]==2&&out[2]==0);
    assert(virtio_modern_input_config_query(&t,VIRTIO_INPUT_ABS_SELECT,0,out,sizeof(out))==0&&out[0]==VIRTIO_INPUT_ABS_SELECT&&out[1]==0&&out[2]==0);
    f.input_absent=0;
    for(unsigned i=3;i<sizeof(out);i++)assert(!out[i]);
    t.layout.device.length=f.input_limit=28;
    f.mem[0x202]=20;
    for(unsigned i=0;i<20;i++)f.mem[0x208+i]=(uint8_t)(i+1);
    assert(virtio_modern_input_config_query(&t,VIRTIO_INPUT_ABS_SELECT,0,out,sizeof(out))==0);
    for(unsigned i=0;i<20;i++)assert(out[8+i]==i+1);
    for(unsigned i=28;i<sizeof(out);i++)assert(!out[i]);
    memcpy(original,out,sizeof(out));
    unsigned writes=f.input_writes;
    assert(virtio_modern_input_config_query(&t,0x01,0,out,sizeof(out))==EINVAL);
    assert(virtio_modern_input_config_query(&t,VIRTIO_INPUT_ABS_SELECT,2,out,sizeof(out))==EINVAL);
    assert(virtio_modern_input_config_query(&t,VIRTIO_INPUT_BITS_SELECT,4,out,sizeof(out))==EINVAL);
    assert(virtio_modern_input_config_query(&t,VIRTIO_INPUT_BITS_SELECT,1,out,3)==EINVAL);
    t.layout.device.length=f.input_limit=7;
    assert(virtio_modern_input_config_query(&t,VIRTIO_INPUT_BITS_SELECT,1,out,sizeof(out))==EINVAL);
    t.layout.device.length=f.input_limit=136;f.mem[0x14]=15;
    assert(virtio_modern_input_config_query(&t,VIRTIO_INPUT_BITS_SELECT,1,out,sizeof(out))==EINVAL);
    assert(f.input_writes==writes&&!memcmp(out,original,sizeof(out)));
    f.mem[0x14]=11;f.mem[0x202]=3;
    t.layout.device.length=f.input_limit=10;
    unsigned reads=f.input_reads;
    assert(virtio_modern_input_config_query(&t,VIRTIO_INPUT_BITS_SELECT,1,out,sizeof(out))==EINVAL);
    assert(f.input_reads==reads+3&&!memcmp(out,original,sizeof(out)));
    t.layout.device.length=f.input_limit=27;f.mem[0x202]=20;
    reads=f.input_reads;
    assert(virtio_modern_input_config_query(&t,VIRTIO_INPUT_ABS_SELECT,0,out,sizeof(out))==EINVAL);
    assert(f.input_reads==reads+3&&!memcmp(out,original,sizeof(out)));
    t.layout.device.length=f.input_limit=136;f.mem[0x202]=129;
    assert(virtio_modern_input_config_query(&t,VIRTIO_INPUT_BITS_SELECT,1,out,sizeof(out))==EINVAL);
    f.mem[0x202]=19;
    assert(virtio_modern_input_config_query(&t,VIRTIO_INPUT_ABS_SELECT,0,out,sizeof(out))==EINVAL);
    f.mem[0x202]=0;f.ignore_sub=1;
    assert(virtio_modern_input_config_query(&t,VIRTIO_INPUT_BITS_SELECT,17,out,sizeof(out))==EIO);
    f.mem[0x202]=1;
    assert(virtio_modern_input_config_query(&t,VIRTIO_INPUT_BITS_SELECT,17,out,sizeof(out))==EIO);
    f.ignore_sub=0;f.fail_read=1;
    assert(virtio_modern_input_config_query(&t,VIRTIO_INPUT_BITS_SELECT,1,out,sizeof(out))==EIO);
    f.fail_read=0;f.fail_write=1;
    assert(virtio_modern_input_config_query(&t,VIRTIO_INPUT_BITS_SELECT,1,out,sizeof(out))==EIO);
    f.fail_write=0;f.generation_changes=-1;
    assert(virtio_modern_input_config_query(&t,VIRTIO_INPUT_BITS_SELECT,1,out,sizeof(out))==EAGAIN);
    f.generation_changes=0;f.fail_status=1;
    assert(virtio_modern_input_config_query(&t,VIRTIO_INPUT_BITS_SELECT,1,out,sizeof(out))==EIO);
    assert(!memcmp(out,original,sizeof(out)));
    puts("Typed modern Input config snapshots, short region, absent selectors, field widths and error cleanup passed");
}
int main(void)
{
    struct virtio_modern t;struct fake f;
    uint32_t offered=0,selected=0,notify=0;
    uint16_t size=0;uint8_t isr=0,mac[6];
    uint64_t cap=0;
    setup(&t,&f);
    assert(virtio_modern_reset(&t)==0);
    assert(virtio_modern_negotiate(&t,(1U<<28)|(1U<<5),&offered,&selected)==0);
    assert(offered==((1U<<28)|(1U<<9))&&selected==(1U<<28));
    assert(f.accepted[0]==selected&&f.accepted[1]==1&&f.mem[0x14]==11);
    assert(virtio_modern_queue_size(&t,2,&size)==ENODEV);
    assert(virtio_modern_queue_size(&t,0,&size)==0&&size==256);
    assert(virtio_modern_queue_setup(&t,0,128,0x1001,0x2000,0x3000,&notify)==EINVAL);
    assert(virtio_modern_queue_setup(&t,0,128,UINT64_C(0x100001000),0x2000,0x3000,&notify)==0);
    assert(f.address[0][0]==UINT64_C(0x100001000)&&f.address[0][1]==0x2000&&f.address[0][2]==0x3000);
    assert(f.max[0]==128&&f.enable[0]==1&&notify==0x100c);
    assert(virtio_modern_queue_setup(&t,0,128,0x1000,0x2000,0x3000,&notify)==EINVAL);
    f.notify[1]=64; /* first byte outside BAR region */
    assert(virtio_modern_queue_size(&t,1,&size)==EINVAL);
    f.notify[1]=7;
    assert(virtio_modern_queue_setup(&t,1,256,0x4000,0x5000,0x6000,&notify)==0&&notify==0x101c);
    assert(virtio_modern_ready(&t)==0&&f.mem[0x14]==15);
    assert(virtio_modern_notify(&t,notify,1)==0&&f.kicks==1&&f.kicked_queue==1&&f.kicked_offset==0x101c);
    assert(virtio_modern_notify(&t,0x1100,1)==EINVAL&&f.kicks==1);
    f.mem[0x100]=1;assert(virtio_modern_isr(&t,&isr)==0&&isr==1);
    for(unsigned i=0;i<8;i++) f.mem[0x200+i]=(uint8_t)(i+1);
    f.generation_changes=1;
    assert(virtio_modern_config_read(&t,0,8,&cap)==0&&cap==UINT64_C(0x0807060504030201));
    assert(virtio_modern_config_read(&t,60,8,&cap)==EINVAL);
    assert(virtio_modern_config_mac(&t,mac)==0&&mac[0]==1&&mac[5]==6);
    f.generation_changes=-1;
    assert(virtio_modern_config_read(&t,0,8,&cap)==EAGAIN);
    f.stuck=1;assert(virtio_modern_reset(&t)==ETIMEDOUT&&f.delay_calls==100);
    f.stuck=0;assert(virtio_modern_reset(&t)==0&&!f.enable[0]&&!f.enable[1]);

    setup(&t,&f);f.offered[1]=0;
    assert(virtio_modern_negotiate(&t,0,&offered,&selected)==ENOTSUP);
    setup(&t,&f);f.reject=1;
    assert(virtio_modern_negotiate(&t,0,&offered,&selected)==ENOTSUP);
    setup(&t,&f);f.max[0]=0;
    assert(virtio_modern_queue_size(&t,0,&size)==EINVAL);
    input_config();
    puts("Modern VirtIO negotiation, queue, notify, config and reset fixtures passed");
    return 0;
}
C
lib=minix/lib/libvirtio
cc -std=c99 -Wall -Wextra -Werror -fsanitize=undefined \
    -fno-sanitize-recover=all -I"$lib" "$tmp/test.c" \
    "$lib/virtio_modern.c" "$lib/virtio_pci.c" -o "$tmp/test"
"$tmp/test"
