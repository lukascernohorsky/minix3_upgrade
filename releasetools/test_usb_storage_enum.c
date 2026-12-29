/* Exact legacy enumeration adapter, actual shared USB2 descriptor sources,
 * and inert control-transfer mock. No device or storage I/O. */
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "usb2.h"
#include "common.h"

#define URB_INVALID_EP (-1)
#define DDEKIT_USB_IN 1
#define DDEKIT_USB_OUT 0
#define DDEKIT_USB_TRANSFER_CTL 2
#define DDEKIT_USB_TRANSFER_BLK 3
#define URB_BUF_TYPE_DATA 0
#define URB_BUF_TYPE_SETUP 1
#define URB_SUBMIT_ALLOW_MISMATCH 1
#define UR_GET_DESCRIPTOR 6
#define UDESC_CONFIG 2
#define MAX_DESCRIPTORS_LEN 128

typedef struct { int ep_num,direction,type,max_packet_size,interval; } urb_ep_config;
struct device {void *dev; unsigned interfaces; uint64_t generation;};
static struct device dev={&dev,1,1};
static struct {struct device *cur_periph;} driver_state={&dev};
static void *mass_storage_sem;
struct usb_ctrlrequest {uint8_t bRequestType,bRequest;uint16_t wValue,wIndex,wLength;};
struct ddekit_usb_urb { void *data,*setup; uint32_t size,actual_length; };
static uint8_t fixture[1024];
static unsigned fixture_len, calls, transport_fail, change_generation;
static void init_urb(struct ddekit_usb_urb *u,void *d,urb_ep_config *p)
{
    assert(d==dev.dev && p->direction==DDEKIT_USB_IN && p->ep_num==0 && p->type==DDEKIT_USB_TRANSFER_CTL);
    memset(u,0,sizeof(*u));
}
static void attach_urb_data(struct ddekit_usb_urb *u,int type,void *p,unsigned n)
{
    if(type==URB_BUF_TYPE_SETUP) {assert(n==sizeof(struct usb_ctrlrequest));u->setup=p;}
    else {assert(type==URB_BUF_TYPE_DATA);u->data=p;u->size=n;}
}
static int blocking_urb_submit(struct ddekit_usb_urb *u,void *sem,int check)
{
    struct usb_ctrlrequest *q=u->setup; unsigned i;
    (void)sem; ++calls; assert(check==URB_SUBMIT_ALLOW_MISMATCH);
    assert(q->bRequestType==0x80 && q->bRequest==6 && q->wValue==0x0200 && !q->wIndex && q->wLength==128);
    for(i=0;i<u->size;i++) assert(((uint8_t*)u->data)[i]==0);
    if(transport_fail)return EXIT_FAILURE;
    memcpy(u->data,fixture,fixture_len>u->size?u->size:fixture_len);
    u->actual_length=fixture_len;
    if(change_generation) {++dev.generation;change_generation=0;}
    return EXIT_SUCCESS;
}
static int mass_storage_parse_descriptors(const uint8_t *, unsigned int, unsigned int, urb_ep_config *, urb_ep_config *);
#include "usb-storage-enum.inc"

static unsigned n;
static void start(unsigned count)
{
    static const uint8_t conf[]={9,2,0,0,0,1,0,0x80,50};
    memcpy(fixture,conf,sizeof(conf));fixture[4]=(uint8_t)count;n=9;
}
static void interface(unsigned number,unsigned alt,unsigned endpoints,unsigned cls,unsigned subclass,unsigned protocol)
{
    const uint8_t b[]={9,4,(uint8_t)number,(uint8_t)alt,(uint8_t)endpoints,(uint8_t)cls,(uint8_t)subclass,(uint8_t)protocol,0};
    memcpy(fixture+n,b,sizeof(b));n+=sizeof(b);
}
static void endpoint(unsigned addr,unsigned attr,unsigned packet)
{
    const uint8_t b[]={7,5,(uint8_t)addr,(uint8_t)attr,(uint8_t)packet,(uint8_t)(packet>>8),7};
    memcpy(fixture+n,b,sizeof(b));n+=sizeof(b);
}
static void finish(void) {fixture[2]=(uint8_t)n;fixture[3]=(uint8_t)(n>>8);fixture_len=n;}
static void standard(unsigned in,unsigned out,unsigned pi,unsigned po)
{start(1);interface(0,0,2,8,6,0x50);endpoint(in,2,pi);endpoint(out,2,po);finish();}
static void rejected(urb_ep_config *a,urb_ep_config *b)
{assert(a->ep_num==-1 && b->ep_num==-1 && !a->type && !b->type && !a->max_packet_size && !b->max_packet_size);}
static void parse(unsigned claim,int valid,unsigned in,unsigned out,unsigned pi,unsigned po)
{
    urb_ep_config a={1,1,3,512,7},b={2,0,3,512,7};
    if(!valid) {assert(mass_storage_parse_descriptors(fixture,fixture_len,claim,&a,&b)!=0);rejected(&a,&b);return;}
    assert(mass_storage_parse_descriptors(fixture,fixture_len,claim,&a,&b)==0);
    assert(a.ep_num==(int)in && a.direction==1 && a.type==3 && a.max_packet_size==(int)pi && a.interval==7);
    assert(b.ep_num==(int)out && b.direction==0 && b.type==3 && b.max_packet_size==(int)po && b.interval==7);
}
int main(void)
{
    static const unsigned packets[]={8,16,32,64,512};
    static const unsigned invalid[]={0,1,7,9,65,128,256,1024,0x0840};
    unsigned i,j,good_len;
    urb_ep_config a,b;
    request_generation=dev.generation;
    for(i=0;i<5;i++) {
        standard(0x81,2,packets[i],packets[i]);parse(1,1,1,2,packets[i],packets[i]);
    }
    for(i=0;i<4;i++)for(j=0;j<4;j++) {
        standard(0x8f,15,packets[i],packets[j]);parse(1,1,15,15,packets[i],packets[j]);
    }
    standard(0x81,2,512,64);parse(1,0,0,0,0,0);
    for(i=0;i<sizeof(invalid)/sizeof(invalid[0]);i++) {
        standard(0x81,2,invalid[i],64);parse(1,0,0,0,0,0);
        standard(0x81,2,64,invalid[i]);parse(1,0,0,0,0,0);
    }
    standard(0x80,2,64,64);parse(1,0,0,0,0,0);
    standard(0x91,2,64,64);parse(1,0,0,0,0,0);
    standard(0x81,0,64,64);parse(1,0,0,0,0,0);
    standard(0x81,0x82,64,64);parse(1,0,0,0,0,0);
    standard(1,2,64,64);parse(1,0,0,0,0,0);
    standard(0x81,2,64,64);parse(0,0,0,0,0,0);parse(2,0,0,0,0,0);parse(3,0,0,0,0,0);
    fixture[5]=2;parse(1,0,0,0,0,0);
    standard(0x81,2,64,64);fixture[14]=3;parse(1,0,0,0,0,0);
    standard(0x81,2,64,64);fixture[15]=5;parse(1,0,0,0,0,0);
    standard(0x81,2,64,64);fixture[16]=0x62;parse(1,0,0,0,0,0);
    standard(0x81,2,64,64);fixture[21]=3;parse(1,0,0,0,0,0);
    start(2);interface(0,0,1,8,6,0x50);endpoint(0x81,2,64);interface(1,0,1,8,6,0x50);endpoint(2,2,64);finish();
    parse(3,0,0,0,0,0);parse(1,0,0,0,0,0);parse(2,0,0,0,0,0);
    start(1);interface(0,0,1,8,6,0x50);endpoint(0x81,2,64);interface(0,1,1,8,6,0x50);endpoint(2,2,64);finish();parse(1,0,0,0,0,0);
    start(1);interface(0,0,0,8,6,0x50);interface(0,1,2,8,6,0x50);endpoint(0x81,2,64);endpoint(2,2,64);finish();parse(1,0,0,0,0,0);
    start(2);interface(0,0,0,3,1,1);interface(1,0,2,8,6,0x50);endpoint(0x85,2,64);endpoint(4,2,64);interface(1,1,2,8,6,0x50);endpoint(0x86,2,64);endpoint(7,2,64);finish();
    parse(2,1,5,4,64,64);parse(1,0,0,0,0,0);parse(3,0,0,0,0,0);
    start(32);for(i=0;i<31;i++)interface(i,0,0,3,1,1);interface(31,0,2,8,6,0x50);endpoint(0x81,2,64);endpoint(2,2,64);finish();
    parse(UINT32_C(0x80000000),1,1,2,64,64);parse(1,0,0,0,0,0);
    standard(0x81,2,64,64);good_len=fixture_len;
    for(i=0;i<good_len;i++) {fixture_len=i;parse(1,0,0,0,0,0);}
    fixture_len=good_len;fixture[n++]=1;finish();parse(1,0,0,0,0,0);
    standard(0x81,2,64,64);assert(mass_storage_get_endpoints(&a,&b)==0 && a.ep_num==1 && b.ep_num==2);
    transport_fail=1;assert(mass_storage_get_endpoints(&a,&b)!=0);rejected(&a,&b);transport_fail=0;
    fixture_len=129;assert(mass_storage_get_endpoints(&a,&b)!=0);rejected(&a,&b);
    standard(0x81,2,64,64);fixture[n]=97;fixture[n+1]=0x24;memset(fixture+n+2,0,95);n+=97;finish();
    assert(fixture_len==129 && mass_storage_get_endpoints(&a,&b)!=0);rejected(&a,&b);
    standard(0x81,2,64,64);dev.dev=NULL;i=calls;assert(mass_storage_get_endpoints(&a,&b)!=0 && calls==i);rejected(&a,&b);dev.dev=&dev;
    dev.interfaces=2;assert(mass_storage_get_endpoints(&a,&b)!=0);rejected(&a,&b);
    dev.interfaces=1;change_generation=1;assert(mass_storage_get_endpoints(&a,&b)!=0);rejected(&a,&b);
    puts("USB storage exact enumeration adapter: claimed default BOT pair, packet sizes, all truncations and atomic failure passed");
    return 0;
}
