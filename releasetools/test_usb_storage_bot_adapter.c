/* Exercise exact extracted production command/data/status adapter bodies
 * with DDEKit transport callbacks replaced by bounded local mocks. */
#include <assert.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include "common.h"
#include "scsi.h"

struct ddekit_usb_urb { void *buf; uint32_t size, actual_length; int direction; };
struct device { void *dev; int ep_out, ep_in; uint64_t generation; };
static struct device dev = {&dev, 0, 1, 1};
static struct { struct device *cur_periph; } driver_state = {&dev};
static void *mass_storage_sem;
#define URB_BUF_TYPE_DATA 0
#define URB_SUBMIT_CHECK_LEN 0
static unsigned calls, fail, short_data, change_generation;
static uint32_t residue, wire_tag;
static void init_urb(struct ddekit_usb_urb *u, void *d, int *ep)
{ (void)d; memset(u,0,sizeof(*u));u->direction=*ep; }
static void attach_urb_data(struct ddekit_usb_urb *u,int type,void *buf,unsigned len)
{ assert(type==0);u->buf=buf;u->size=len; }
static int blocking_urb_submit(struct ddekit_usb_urb *u,void *sem,int check)
{
    (void)sem; assert(check==0); ++calls;
    if (fail) {fail=0;return EXIT_FAILURE;}
    u->actual_length=u->size;
    if (change_generation) { ++dev.generation; change_generation=0; }
    if (u->size==31 && u->direction==0) {
        const mass_storage_cbw *c=u->buf; assert(c->dCBWSignature==CBW_SIGNATURE);wire_tag=c->dCBWTag;
    } else if (u->size==13 && u->direction==1) {
        mass_storage_csw *c=u->buf;
        c->dCSWSignature=CSW_SIGNATURE;c->dCSWTag=wire_tag;c->dCSWDataResidue=residue;c->bCSWStatus=0;
    } else if (short_data) {short_data=0;--u->actual_length;return EXIT_FAILURE;}
    return EXIT_SUCCESS;
}
#include "usb-storage-bot-adapter.inc"
int main(void)
{
    scsi_transfer t={7,512};
    unsigned char data[512]={0};
    unsigned before;
    request_generation=dev.generation;
    assert(mass_storage_send_scsi_csw_in()==EXIT_FAILURE && calls==0);
    assert(mass_storage_send_scsi_cbw_out(SCSI_TEST_UNIT_READY,NULL)==0);
    assert(mass_storage_send_scsi_csw_in()==0);
    before=calls;assert(mass_storage_send_scsi_csw_in()==EXIT_FAILURE && calls==before);
    assert(mass_storage_send_scsi_cbw_out(SCSI_READ,&t)==0);
    before=calls;assert(mass_storage_send_scsi_data_out(data,512)==EXIT_FAILURE && calls==before);
    assert(mass_storage_send_scsi_data_in(data,511)==EXIT_FAILURE && calls==before);
    assert(mass_storage_send_scsi_data_in(data,512)==0 && last_data_length==512);
    before=calls;assert(mass_storage_send_scsi_data_in(data,512)==EXIT_FAILURE && calls==before);
    residue=1;assert(mass_storage_send_scsi_csw_in()==EXIT_FAILURE);
    assert(mass_storage_send_scsi_cbw_out(SCSI_WRITE,&t)==0);
    assert(mass_storage_send_scsi_data_out(data,512)==0);residue=0;
    assert(mass_storage_send_scsi_csw_in()==0);
    assert(mass_storage_send_scsi_cbw_out(SCSI_READ_CAPACITY,NULL)==0);
    short_data=1;assert(mass_storage_send_scsi_data_in(data,8)==EXIT_FAILURE);
    before=calls;assert(mass_storage_send_scsi_csw_in()==EXIT_FAILURE && calls==before);
    assert(mass_storage_send_scsi_cbw_out(SCSI_READ_CAPACITY,NULL)==0);
    assert(mass_storage_send_scsi_csw_in()==EXIT_FAILURE); /* missing data */
    assert(mass_storage_send_scsi_cbw_out(SCSI_INQUIRY,NULL)==0);
    assert(mass_storage_send_scsi_data_in(data,36)==0);residue=4;
    assert(mass_storage_send_scsi_csw_in()==0); /* padded valid prefix */
    fail=1;assert(mass_storage_send_scsi_cbw_out(SCSI_TEST_UNIT_READY,NULL)==EXIT_FAILURE);
    before=calls;assert(mass_storage_send_scsi_csw_in()==EXIT_FAILURE && calls==before);
    request_generation=dev.generation; change_generation=1;
    assert(mass_storage_send_scsi_cbw_out(SCSI_TEST_UNIT_READY,NULL)==EXIT_FAILURE);
    before=calls;assert(mass_storage_send_scsi_csw_in()==EXIT_FAILURE && calls==before);
    request_generation=dev.generation; assert(mass_storage_send_scsi_cbw_out(SCSI_READ,&t)==0);
    change_generation=1;assert(mass_storage_send_scsi_data_in(data,512)==EXIT_FAILURE);
    before=calls;assert(mass_storage_send_scsi_csw_in()==EXIT_FAILURE && calls==before);
    request_generation=dev.generation;assert(mass_storage_send_scsi_cbw_out(SCSI_TEST_UNIT_READY,NULL)==0);
    change_generation=1;assert(mass_storage_send_scsi_csw_in()==EXIT_FAILURE);
    puts("USB storage exact service adapter: command/data/status order, short/failure/stale and residue passed");
    return 0;
}
