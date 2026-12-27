/* Exact legacy media/open/partition/transfer callbacks, extracted service
 * state types, and ordinary in-memory transport mocks. No physical I/O. */
#include <assert.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#include "common.h"
#include "scsi.h"
#include "media_bounds.h"

#define UNUSED(x) x __attribute__((unused))
#define DEV_PER_DRIVE 5
#define MINOR_d0p0s0 128
#define URB_INVALID_EP (-1)
#define SECTOR_SIZE USB_STORAGE_SECTOR_SIZE
#define P_PRIMARY 1
#define SELF 0
#define GRANT_VALID(g) ((g)>0)
#ifndef ERESTART
#define ERESTART 999
#endif
typedef int32_t devminor_t;
typedef int32_t endpoint_t;
typedef int32_t cp_grant_id_t;
typedef uint64_t u64_t;
typedef uintptr_t vir_bytes;
typedef struct { vir_bytes iov_addr; unsigned long iov_size; } iovec_t;
struct device { uint64_t dv_base, dv_size; };
struct part_geom { uint64_t base,size; unsigned cylinders,heads,sectors; };
struct ddekit_usb_dev {int dummy;};
typedef struct {int ep_num,direction,type,max_packet_size,interval;} urb_ep_config;
#include "usb-storage-media-types.inc"
static mass_storage_state driver_state;
static int last_cbw_pending;
static uint64_t request_generation;
static int mass_storage_request_current(void);
static struct device *mass_storage_select(devminor_t);
static struct device *mass_storage_part(devminor_t);
static int mass_storage_test(void);
static int mass_storage_try_first_open(void);
static int mass_storage_get_endpoints(urb_ep_config *,urb_ep_config *);
static int mass_storage_send_scsi_cbw_out(int,scsi_transfer *);
static int mass_storage_send_scsi_data_in(void *,unsigned);
static int mass_storage_send_scsi_csw_in(void);
static ssize_t mass_storage_read(unsigned long,endpoint_t,iovec_t *,unsigned,unsigned long);
static ssize_t mass_storage_write(unsigned long,endpoint_t,iovec_t *,unsigned,unsigned long);
static void usb_driver_connect(struct ddekit_usb_dev *,unsigned);
static void usb_driver_disconnect(struct ddekit_usb_dev *);
static int mass_storage;
static void partition(int *,int,int,int);
#include "usb-storage-media.inc"

static struct ddekit_usb_dev a,b;
static uint32_t last_lba=4095,block_size=512;
static unsigned scans,reads,writes,command,change_during_test;
static unsigned long last_sector,last_bytes;
static int mass_storage_test(void)
{
    if(change_during_test) {change_during_test=0;usb_driver_disconnect(driver_state.cur_periph->dev);usb_driver_connect(&b,1);}
    return mass_storage_request_current()?0:EIO;
}
static int mass_storage_get_endpoints(urb_ep_config *in,urb_ep_config *out)
{assert(mass_storage_request_current());in->ep_num=1;out->ep_num=2;return 0;}
static int mass_storage_send_scsi_cbw_out(int cmd,scsi_transfer *UNUSED(t))
{assert(mass_storage_request_current());command=(unsigned)cmd;return 0;}
static int mass_storage_send_scsi_data_in(void *buf,unsigned len)
{
    uint8_t *p=buf;unsigned i;
    assert(mass_storage_request_current());memset(buf,0,len);
    if(command==SCSI_INQUIRY)assert(len==36);
    else {assert(command==SCSI_READ_CAPACITY && len==8);for(i=0;i<4;i++){p[i]=(uint8_t)(last_lba>>(24-8*i));p[4+i]=(uint8_t)(block_size>>(24-8*i));}}
    return 0;
}
static int mass_storage_send_scsi_csw_in(void) {return mass_storage_request_current()?0:EIO;}
static void partition(int *UNUSED(bp),int minor,int style,int atapi)
{
    struct device *p;
    assert(minor==0 && style==P_PRIMARY && atapi==0);++scans;
    p=mass_storage_part(1);p->dv_base=512;p->dv_size=2048;
    p=mass_storage_part(MINOR_d0p0s0);p->dv_base=1024;p->dv_size=512;
}
static ssize_t mass_storage_read(unsigned long lba,endpoint_t UNUSED(e),iovec_t *UNUSED(v),unsigned UNUSED(n),unsigned long bytes)
{++reads;last_sector=lba;last_bytes=bytes;return (ssize_t)bytes;}
static ssize_t mass_storage_write(unsigned long lba,endpoint_t UNUSED(e),iovec_t *UNUSED(v),unsigned UNUSED(n),unsigned long bytes)
{++writes;last_sector=lba;last_bytes=bytes;return (ssize_t)bytes;}

int main(void)
{
    mass_storage_periph *p=&driver_state.periph[0];
    mass_storage_drive *d=&p->drives[0];
    iovec_t v={1,1024};
    struct part_geom g={0,UINT64_C(2097152),0,0,0};
    unsigned i,r,w;
    assert(MAX_DRIVES==1);
    assert(usb_storage_media_extent(512,512,0)==0);
    assert(usb_storage_media_extent(512,1024,0)==EINVAL);
    assert(usb_storage_media_extent(0,0,0)==EINVAL);
    assert(usb_storage_media_extent(513,0,512)==EINVAL);
    assert(usb_storage_media_extent(UINT64_MAX-511,UINT64_MAX-1023,1024)==EINVAL);
    assert(usb_storage_cylinders((uint64_t)UINT32_MAX*512)==2097151);
    assert(mass_storage_open(0,0)==ENXIO && mass_storage_part(0)==NULL);
    usb_driver_connect(&a,1);assert(p->dev==&a && p->generation==1);
    for(i=0;i<=255;i++) {
        struct device *dv=mass_storage_part((devminor_t)i);
        if(i==0)assert(dv==&d->disk);
        else if(i<5)assert(dv==&d->part[i-1]);
        else if(i>=128&&i<144)assert(dv==&d->subpart[i-128]);
        else assert(dv==NULL);
    }
    assert(mass_storage_part(-1)==NULL && mass_storage_part(INT32_MIN)==NULL && mass_storage_part(INT32_MAX)==NULL);
    assert(mass_storage_open(0,0)==0 && scans==1 && d->media_bytes==2097152 && d->open_ct==1);
    assert(mass_storage_open(5,0)==ENXIO && mass_storage_open(2,0)==ENXIO && d->open_ct==1);
    assert(mass_storage_open(1,0)==0 && d->open_ct==2 && scans==1);
    assert(mass_storage_open(128,0)==0 && d->open_ct==3);
    mass_storage_geometry(0,&g);assert(g.cylinders==2 && g.heads==64 && g.sectors==32);
    g.size=512;mass_storage_geometry(0,&g);assert(g.cylinders==0);
    g.size=UINT64_MAX;mass_storage_geometry(0,&g);assert(g.cylinders==0);
    assert(mass_storage_transfer(1,0,1536,SELF,&v,1,0)==512 && last_sector==4 && last_bytes==512);
    assert(mass_storage_transfer(128,1,0,SELF,&v,1,0)==512 && last_sector==2 && last_bytes==512);
    r=reads;w=writes;assert(mass_storage_transfer(2,0,0,SELF,&v,1,0)==0); /* valid empty partition EOF */
    assert(mass_storage_transfer(5,1,0,SELF,&v,1,0)==ENXIO);
    d->part[0].dv_base=2097152-512;d->part[0].dv_size=1024;
    assert(mass_storage_open(1,0)==ENXIO && mass_storage_transfer(1,1,0,SELF,&v,1,0)==ENXIO);
    d->part[0].dv_base=1;d->part[0].dv_size=512;
    assert(mass_storage_transfer(1,0,0,SELF,&v,1,0)==ENXIO);
    d->part[0].dv_base=512;d->part[0].dv_size=513;
    assert(mass_storage_transfer(1,0,0,SELF,&v,1,0)==ENXIO);
    d->disk.dv_size=2097152+512;assert(mass_storage_transfer(0,1,0,SELF,&v,1,0)==ENXIO);
    assert(reads==r && writes==w && d->media_bytes==2097152);
    usb_driver_disconnect(&b);assert(p->dev==&a && d->media_bytes==2097152);
    last_cbw_pending=1;usb_driver_disconnect(&a);
    assert(!p->dev && !last_cbw_pending && !d->media_bytes && !d->disk.dv_size && !d->subpart[0].dv_size && d->open_ct==3);
    assert(mass_storage_transfer(0,0,0,SELF,&v,1,0)==ENXIO);
    assert(mass_storage_close(128)==0 && d->open_ct==2);
    usb_driver_connect(&b,1);assert(p->dev==&b && p->generation==3);
    assert(mass_storage_open(0,0)==ENXIO && mass_storage_part(0)==NULL && scans==1);
    assert(mass_storage_transfer(0,1,0,SELF,&v,1,0)==ENXIO && writes==w);
    assert(mass_storage_close(1)==0 && mass_storage_close(0)==0 && !d->open_ct);
    assert(mass_storage_close(0)==ERESTART);
    last_lba=8191;assert(mass_storage_open(0,0)==0 && scans==2 && d->media_bytes==4194304 && d->open_ct==1);
    assert(mass_storage_close(0)==0);
    block_size=4096;assert(mass_storage_open(0,0)==EINVAL && !d->open_ct && !d->media_bytes && !d->disk.dv_size);
    block_size=512;last_lba=UINT32_MAX;assert(mass_storage_open(0,0)==EOVERFLOW && !d->media_bytes);
    last_lba=8191;change_during_test=1;assert(mass_storage_open(0,0)==EIO && !d->media_bytes && !d->open_ct);
    p->generation=UINT64_MAX;usb_driver_disconnect(p->dev);usb_driver_connect(&a,1);assert(!p->dev && p->generation==UINT64_MAX);
    puts("USB storage actual media callbacks: LUN0 minor mapping, immutable capacity, CHS, EOF, stale handles and attachment epochs passed");
    return 0;
}
