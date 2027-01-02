/*
 * Native VirtIO GPU 2D framebuffer, MINIX BSD license.
 * One scanout; no 3D, cursor acceleration, MMIO or user DMA mapping.
 */
#include <minix/service.h>
#include <minix/chardriver.h>
#include <minix/virtio.h>
#include <minix/fb.h>
#include <sys/ioccom.h>
#include <sys/ioc_fb.h>
#include "virtio_gpu_core.h"

#define DEVICE_ID 16
#define CONTROL 0
#define COMMAND_BYTES 128U
#define RESPONSE_BYTES VIRTIO_GPU_DISPLAY_REPLY_BYTES
#define HEADER_BYTES 24U
#define MAX_DIM 2048U
#define MAX_FB_BYTES (8U*1024*1024)
#define WAIT_POLLS 5000U
#define FORMAT_B8G8R8X8 2U
#define FENCE_FLAG 1U
enum {
	GET_DISPLAY_INFO=0x100,RESOURCE_CREATE_2D=0x101,RESOURCE_UNREF=0x102,
	SET_SCANOUT=0x103,RESOURCE_FLUSH=0x104,TRANSFER_TO_HOST_2D=0x105,
	RESOURCE_ATTACH_BACKING=0x106,RESOURCE_DETACH_BACKING=0x107,
	OK_NODATA=0x1100,OK_DISPLAY_INFO=0x1101
};
struct frame {
	uint8_t *pixels;
	phys_bytes pa;
	uint32_t id,w,h,stride;
	size_t bytes;
};
static struct frame frame[2];
static struct frame *current;
static struct virtio_device *device;
static uint8_t *tx,*rx;
static phys_bytes tx_phys,rx_phys;
static int queues;
static uint32_t scanout,resource_id;
static uint64_t fence;
static unsigned opens;

static uint32_t get32(const uint8_t *p)
{
	return (uint32_t)p[0]|(uint32_t)p[1]<<8|(uint32_t)p[2]<<16|(uint32_t)p[3]<<24;
}
static uint64_t get64(const uint8_t *p)
{
	return (uint64_t)get32(p)|(uint64_t)get32(p+4)<<32;
}
static void put32(uint8_t *p,uint32_t v)
{
	for(unsigned i=0;i<4;i++)p[i]=(uint8_t)(v>>(i*8));
}
static void put64(uint8_t *p,uint64_t v)
{
	put32(p,(uint32_t)v);put32(p+4,(uint32_t)(v>>32));
}
static void free_frame(struct frame *f)
{
	if(f->pixels)free_contig(f->pixels,f->bytes);
	memset(f,0,sizeof(*f));
}
static void stop_device(void)
{
	if(device){
		if(queues)virtio_free_queues(device);
		virtio_free_device(device);device=NULL;
	}
	queues=0;
	free_frame(&frame[0]);free_frame(&frame[1]);current=NULL;
	if(tx){free_contig(tx,COMMAND_BYTES);tx=NULL;}
	if(rx){free_contig(rx,RESPONSE_BYTES);rx=NULL;}
}
static int fault(void)
{
	stop_device();return EIO;
}
static int prepare(unsigned op,size_t body,int fenced)
{
	if(!device)return EIO;
	if(body>COMMAND_BYTES-HEADER_BYTES || (fenced && fence==UINT64_MAX))return fault();
	memset(tx,0,HEADER_BYTES+body);put32(tx,op);
	if(fenced){put32(tx+4,FENCE_FLAG);put64(tx+8,++fence);}
	return OK;
}
static int execute(size_t body,unsigned expected,int fenced,size_t response_size)
{
	struct vumap_phys v[2];void *cookie;size_t len;int r;
	if(!device)return EIO;
	memset(rx,0,RESPONSE_BYTES);
	v[0]=(struct vumap_phys){tx_phys,HEADER_BYTES+body};
	v[1]=(struct vumap_phys){rx_phys|1,response_size};
	r=virtio_to_queue(device,CONTROL,v,2,&fence);
	if(r!=OK)return fault();
	for(unsigned i=0;i<WAIT_POLLS;i++){
		if(virtio_from_queue(device,CONTROL,&cookie,&len)==OK)goto completed;
		micro_delay(1000);
	}
	stop_device();return ETIMEDOUT;
completed:
	(void)virtio_had_irq(device);virtio_irq_enable(device);
	/* Fenced commands complete before backing storage can be reused. */
	if(cookie!=&fence || len!=response_size || get32(rx)!=expected ||
	    get32(rx+4)!=(fenced?FENCE_FLAG:0) ||
	    get64(rx+8)!=(fenced?fence:0) || get32(rx+16)!=0)
		return fault();
	return OK;
}
static void rect(uint8_t *p,uint32_t x,uint32_t y,uint32_t w,uint32_t h)
{
	put32(p,x);put32(p+4,y);put32(p+8,w);put32(p+12,h);
}
static int create_frame(struct frame *f)
{
	int r;
	if((r=prepare(RESOURCE_CREATE_2D,16,1))!=OK)return r;
	put32(tx+24,f->id);put32(tx+28,FORMAT_B8G8R8X8);
	put32(tx+32,f->w);put32(tx+36,f->h);
	if((r=execute(16,OK_NODATA,1,HEADER_BYTES))!=OK)return r;
	if((r=prepare(RESOURCE_ATTACH_BACKING,24,1))!=OK)return r;
	put32(tx+24,f->id);put32(tx+28,1);
	put64(tx+32,(uint64_t)f->pa);put32(tx+40,f->bytes);
	return execute(24,OK_NODATA,1,HEADER_BYTES);
}
static int transfer(struct frame *f,unsigned y,unsigned h)
{
	int r;
	if(!h || y>=f->h || h>f->h-y)return EINVAL;
	if((r=prepare(TRANSFER_TO_HOST_2D,32,1))!=OK)return r;
	rect(tx+24,0,y,f->w,h);put64(tx+40,(uint64_t)y*f->stride);put32(tx+48,f->id);
	return execute(32,OK_NODATA,1,HEADER_BYTES);
}
static int flush(struct frame *f,unsigned y,unsigned h)
{
	int r;
	if(!h || y>=f->h || h>f->h-y)return EINVAL;
	if((r=prepare(RESOURCE_FLUSH,24,1))!=OK)return r;
	rect(tx+24,0,y,f->w,h);put32(tx+40,f->id);
	return execute(24,OK_NODATA,1,HEADER_BYTES);
}
static int scan(struct frame *f)
{
	int r;
	if((r=prepare(SET_SCANOUT,24,1))!=OK)return r;
	if(f)rect(tx+24,0,0,f->w,f->h);
	put32(tx+40,scanout);put32(tx+44,f?f->id:0);
	return execute(24,OK_NODATA,1,HEADER_BYTES);
}
static int drop_frame(struct frame *f)
{
	int r;
	if(!f->pixels)return OK;
	if((r=prepare(RESOURCE_DETACH_BACKING,8,1))!=OK)return r;
	put32(tx+24,f->id);
	if((r=execute(8,OK_NODATA,1,HEADER_BYTES))!=OK)return r;
	if((r=prepare(RESOURCE_UNREF,8,1))!=OK)return r;
	put32(tx+24,f->id);
	if((r=execute(8,OK_NODATA,1,HEADER_BYTES))!=OK)return r;
	/* Device acknowledged detach and unref with fences. */
	free_frame(f);return OK;
}
static int mode_valid(uint32_t w,uint32_t h)
{
	return w && h && w<=MAX_DIM && h<=MAX_DIM &&
	    (uint64_t)w*h*4<=MAX_FB_BYTES;
}
static int mode_set(uint32_t w,uint32_t h)
{
	struct frame *next,*old=current;
	int r;
	if(!device)return EIO;
	if(!mode_valid(w,h))return EINVAL;
	if(old && old->w==w && old->h==h)return OK;
	next=old==&frame[0]?&frame[1]:&frame[0];
	if(next->pixels || resource_id==UINT32_MAX)return fault();
	next->w=w;next->h=h;next->stride=w*4;next->bytes=(size_t)next->stride*h;
	next->pixels=alloc_contig(next->bytes,AC_ALIGN4K,&next->pa);
	if(!next->pixels){memset(next,0,sizeof(*next));return ENOMEM;}
	next->id=++resource_id;
	memset(next->pixels,0,next->bytes);
	/* Allocation failure leaves old mode untouched; any protocol fault
	 * resets the device before either old or candidate backing is freed. */
	if((r=create_frame(next))!=OK ||
	    (r=transfer(next,0,next->h))!=OK ||
	    (r=scan(next))!=OK ||
	    (r=flush(next,0,next->h))!=OK)return r;
	current=next;
	if(old && (r=drop_frame(old))!=OK)return r;
	return OK;
}
static int fb_open(devminor_t minor,int UNUSED(access),endpoint_t UNUSED(user))
{
	if(minor)return ENXIO;
	if(!device || !current)return EIO;
	if(opens==UINT_MAX)return EBUSY;
	opens++;return OK;
}
static int fb_close(devminor_t minor)
{
	if(minor || !opens)return EINVAL;
	opens--;return OK;
}
static ssize_t fb_read(devminor_t minor,u64_t pos,endpoint_t ep,
    cp_grant_id_t grant,size_t bytes,int UNUSED(flags),cdev_id_t UNUSED(id))
{
	int r;
	if(minor || !opens)return ENXIO;
	if(!device || !current)return EIO;
	if(pos>=current->bytes || !bytes)return 0;
	bytes=MIN(bytes,current->bytes-(size_t)pos);
	r=sys_safecopyto(ep,grant,0,(vir_bytes)(current->pixels+(size_t)pos),bytes);
	return r==OK?(ssize_t)bytes:r;
}
static ssize_t fb_write(devminor_t minor,u64_t pos,endpoint_t ep,
    cp_grant_id_t grant,size_t bytes,int UNUSED(flags),cdev_id_t UNUSED(id))
{
	unsigned y,h;int r;
	if(minor || !opens)return ENXIO;
	if(!device || !current)return EIO;
	if(pos>=current->bytes || !bytes)return 0;
	bytes=MIN(bytes,current->bytes-(size_t)pos);
	r=sys_safecopyfrom(ep,grant,0,(vir_bytes)(current->pixels+(size_t)pos),bytes);
	if(r!=OK)return r;
	y=(unsigned)(pos/current->stride);
	h=(unsigned)((pos+bytes-1)/current->stride)-y+1;
	if((r=transfer(current,y,h))!=OK)return r;
	if((r=flush(current,y,h))!=OK)return r;
	return bytes;
}
static void var_info(struct fb_var_screeninfo *v)
{
	memset(v,0,sizeof(*v));
	v->xres=v->xres_virtual=current->w;v->yres=v->yres_virtual=current->h;
	v->bits_per_pixel=32;
	v->red.offset=16;v->red.length=8;
	v->green.offset=8;v->green.length=8;
	v->blue.offset=0;v->blue.length=8;
}
static int fb_ioctl(devminor_t minor,unsigned long req,endpoint_t ep,
    cp_grant_id_t grant,int UNUSED(flags),endpoint_t UNUSED(user),cdev_id_t UNUSED(id))
{
	struct fb_var_screeninfo v;struct fb_fix_screeninfo f;int r;
	if(minor || !opens)return ENXIO;
	if(!device || !current)return EIO;
	switch(req){
	case FBIOGET_VSCREENINFO:
		var_info(&v);return sys_safecopyto(ep,grant,0,(vir_bytes)&v,sizeof(v));
	case FBIOGET_FSCREENINFO:
		memset(&f,0,sizeof(f));memcpy(f.id,"virtio-gpu",sizeof("virtio-gpu"));
		f.line_length=current->stride;
		/* Do not expose physical or DMA addresses for user mmap. */
		f.mmio_start=0;f.mmio_len=0;
		return sys_safecopyto(ep,grant,0,(vir_bytes)&f,sizeof(f));
	case FBIOPUT_VSCREENINFO:
	case FBIOPAN_DISPLAY:
		r=sys_safecopyfrom(ep,grant,0,(vir_bytes)&v,sizeof(v));
		if(r!=OK)return r;
		if(v.xoffset || v.yoffset || v.bits_per_pixel!=32 ||
		    v.xres_virtual!=v.xres || v.yres_virtual!=v.yres)return EINVAL;
		if(req==FBIOPUT_VSCREENINFO)return mode_set(v.xres,v.yres);
		if(v.xres!=current->w || v.yres!=current->h)return EINVAL;
		if((r=transfer(current,0,current->h))!=OK)return r;
		return flush(current,0,current->h);
	default:return ENOTTY;
	}
}
static void intr(unsigned UNUSED(mask))
{
	if(!device)return;
	(void)virtio_had_irq(device);
	if(virtio_sread32(device,0)&VIRTIO_GPU_DISPLAY_EVENT){
		virtio_swrite32(device,4,VIRTIO_GPU_DISPLAY_EVENT);
		printf("virtio_gpu: display configuration changed (manual mode selection)\n");
	}
	virtio_irq_enable(device);
}
static struct chardriver table={
	.cdr_open=fb_open,.cdr_close=fb_close,.cdr_read=fb_read,.cdr_write=fb_write,
	.cdr_ioctl=fb_ioctl,.cdr_intr=intr
};
static int init(int UNUSED(type),sef_init_info_t *UNUSED(info))
{
	struct virtio_gpu_display_metadata display;
	uint32_t count,w,h;int r;
	device=virtio_setup_device(DEVICE_ID,"virtio_gpu",NULL,0,1,0);
	if(!device)return ENODEV;
	if(!virtio_is_modern(device)){r=ENOTSUP;goto fail;}
	count=virtio_sread32(device,8);
	if(!count || count>VIRTIO_GPU_MAX_SCANOUTS){r=ENODEV;goto fail;}
	if((r=virtio_alloc_queues(device,2))!=OK)goto fail;
	queues=1;
	tx=alloc_contig(COMMAND_BYTES,AC_ALIGN4K,&tx_phys);
	rx=alloc_contig(RESPONSE_BYTES,AC_ALIGN4K,&rx_phys);
	if(!tx || !rx){r=ENOMEM;goto fail;}
	if((tx_phys|rx_phys)&1){r=EINVAL;goto fail;}
	virtio_device_ready(device);virtio_irq_enable(device);
	if((r=prepare(GET_DISPLAY_INFO,0,0))!=OK ||
	    (r=execute(0,OK_DISPLAY_INFO,0,RESPONSE_BYTES))!=OK)goto fail;
	if((r=virtio_gpu_display_decode(rx,RESPONSE_BYTES,count,&display))!=OK)goto fail;
	for(scanout=0;scanout<count && !display.scanout[scanout].enabled;scanout++){}
	if(scanout==count){r=ENODEV;goto fail;}
	w=display.scanout[scanout].width;h=display.scanout[scanout].height;
	if(!mode_valid(w,h)){w=1024;h=768;}
	if((r=mode_set(w,h))!=OK)goto fail;
	chardriver_announce();
	printf("virtio_gpu: scanout %u %ux%u BGRX ready\n",scanout,w,h);
	return OK;
fail:
	stop_device();return r;
}
static void signal_cb(int signo)
{
	if(signo!=SIGTERM)return;
	if(device && current && scan(NULL)==OK)(void)drop_frame(current);
	stop_device();chardriver_terminate();
}
int main(void)
{
	sef_setcb_init_fresh(init);
	sef_setcb_init_restart(init);
	sef_setcb_signal_handler(signal_cb);
	sef_startup();
	chardriver_task(&table);
	stop_device();return OK;
}
