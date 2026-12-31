/* Host PCI/DMA peer for actual 2D framebuffer service and char callbacks. */
#define main virtio_gpu_service_main
#include "../minix/drivers/video/virtio_gpu/virtio_gpu.c"
#undef main
static struct virtio_device mock_dev;
static unsigned ready,pending,allocated,resets,announced,terminated;
static unsigned fail_alloc,fail_flush,timeout,bad_fence,grant_fail,event;
static uint32_t visible;
static void *completion;static size_t used_len;
static uint64_t last_fence;
struct resource {uint32_t w,h;uint8_t *backing,*image;size_t bytes;int present,attached;};
static struct resource resources[16];
static unsigned transfers,flushes,detaches,unrefs;
static uint8_t grant_data[4096];

struct virtio_device *virtio_setup_device(unsigned id,const char *name,void *feat,int n,int dev,int skip){
	assert(id==16 && !strcmp(name,"virtio_gpu") && !feat && !n && dev==1 && !skip);
	assert(!ready && !pending && !allocated);
	last_fence=fence;return &mock_dev;
}
int virtio_is_modern(struct virtio_device *d){assert(d==&mock_dev);return 1;}
uint32_t virtio_sread32(struct virtio_device *d,int off){
	assert(d==&mock_dev);
	if(off==8)return 1;
	assert(off==0);return event;
}
void virtio_swrite32(struct virtio_device *d,int off,uint32_t v){
	assert(d==&mock_dev && off==4 && v==VIRTIO_GPU_DISPLAY_EVENT);event&=~v;
}
int virtio_alloc_queues(struct virtio_device *d,int n){assert(d==&mock_dev && n==2);return OK;}
void virtio_device_ready(struct virtio_device *d){assert(d==&mock_dev);ready=1;}
void virtio_irq_enable(struct virtio_device *d){assert(d==&mock_dev);}
int virtio_had_irq(struct virtio_device *d){assert(d==&mock_dev);return 1;}
void virtio_free_queues(struct virtio_device *d){
	assert(d==&mock_dev);ready=pending=0;visible=0;resets++;
	for(unsigned i=0;i<16;i++){free(resources[i].image);memset(&resources[i],0,sizeof(resources[i]));}
}
void virtio_free_device(struct virtio_device *d){assert(d==&mock_dev && !ready && !pending);}
void *alloc_contig(size_t n,int flags,phys_bytes *p){
	assert(flags==AC_ALIGN4K);if(fail_alloc && n>RESPONSE_BYTES)return NULL;
	void *buf=malloc(n);assert(buf);allocated++;*p=(uintptr_t)buf;return buf;
}
void free_contig(void *p,size_t n){
	assert(p && n && allocated);
	for(unsigned i=0;i<16;i++)assert(!resources[i].attached || resources[i].backing!=p);
	free(p);allocated--;
}
void micro_delay(unsigned us){assert(us==1000);}
void chardriver_announce(void){announced++;}
void chardriver_terminate(void){terminated++;}
int sys_safecopyfrom(endpoint_t ep,cp_grant_id_t g,size_t off,vir_bytes p,size_t n){
	assert(ep==17 && g==4 && off<=sizeof(grant_data) && n<=sizeof(grant_data)-off);
	if(grant_fail)return EACCES;
	memcpy((void*)p,grant_data+off,n);return OK;
}
int sys_safecopyto(endpoint_t ep,cp_grant_id_t g,size_t off,vir_bytes p,size_t n){
	assert(ep==17 && g==4 && off<=sizeof(grant_data) && n<=sizeof(grant_data)-off);
	if(grant_fail)return EACCES;
	memcpy(grant_data+off,(void*)p,n);return OK;
}

int virtio_to_queue(struct virtio_device *d,int q,struct vumap_phys *v,size_t n,void *cookie){
	assert(d==&mock_dev && q==CONTROL && n==2 && ready && !pending);
	assert(!(v[0].vp_addr&1) && (v[1].vp_addr&1));
	const uint8_t *in=(const uint8_t *)(uintptr_t)v[0].vp_addr;
	uint8_t *out=(uint8_t *)(uintptr_t)(v[1].vp_addr&~(phys_bytes)1);
	unsigned op=get32(in),flags=get32(in+4),id;
	uint64_t f=get64(in+8);size_t body=v[0].vp_size-HEADER_BYTES;
	assert(!get32(in+16));
	completion=cookie;pending=1;if(timeout)return OK;
	if(op==GET_DISPLAY_INFO){
		assert(!flags && !f && !body && v[1].vp_size==RESPONSE_BYTES);
		put32(out,OK_DISPLAY_INFO);put32(out+32,640);put32(out+36,480);put32(out+40,1);
		used_len=RESPONSE_BYTES;return OK;
	}
	assert(flags==FENCE_FLAG && f==++last_fence && v[1].vp_size==HEADER_BYTES);
	put32(out,OK_NODATA);put32(out+4,FENCE_FLAG);put64(out+8,f+(bad_fence?1:0));
	in+=HEADER_BYTES;used_len=HEADER_BYTES;
	switch(op){
	case RESOURCE_CREATE_2D:
		id=get32(in);assert(id && id<16 && !resources[id].present && body==16 && get32(in+4)==FORMAT_B8G8R8X8);
		resources[id].present=1;resources[id].w=get32(in+8);resources[id].h=get32(in+12);
		resources[id].bytes=(size_t)resources[id].w*resources[id].h*4;
		resources[id].image=calloc(1,resources[id].bytes);assert(resources[id].image);break;
	case RESOURCE_ATTACH_BACKING:
		id=get32(in);assert(id<16 && resources[id].present && !resources[id].attached && body==24 &&
		    get32(in+4)==1 && get32(in+16)==resources[id].bytes);
		resources[id].backing=(uint8_t *)(uintptr_t)get64(in+8);
		resources[id].attached=1;break;
	case TRANSFER_TO_HOST_2D:
		id=get32(in+24);assert(id<16 && resources[id].attached && body==32 && !get32(in));
		{
			unsigned y=get32(in+4),w=get32(in+8),h=get32(in+12);
			size_t off=get64(in+16);
			assert(w==resources[id].w && h && y+h<=resources[id].h &&
			    off==(size_t)y*w*4 && off+(size_t)w*h*4<=resources[id].bytes);
			memcpy(resources[id].image+off,resources[id].backing+off,(size_t)w*h*4);
			transfers++;
		}break;
	case SET_SCANOUT:
		id=get32(in+20);assert(id<16 && body==24 && !get32(in+16));
		if(id)assert(resources[id].attached && get32(in+8)==resources[id].w && get32(in+12)==resources[id].h);
		visible=id;break;
	case RESOURCE_FLUSH:
		id=get32(in+16);assert(body==24 && id==visible && resources[id].attached);
		assert(get32(in+8)==resources[id].w && get32(in+4)+get32(in+12)<=resources[id].h);
		flushes++;if(fail_flush)put32(out,0x1200);break;
	case RESOURCE_DETACH_BACKING:
		id=get32(in);assert(id<16 && id!=visible && resources[id].attached && body==8);
		resources[id].attached=0;detaches++;break;
	case RESOURCE_UNREF:
		id=get32(in);assert(id<16 && id!=visible && resources[id].present && !resources[id].attached && body==8);
		free(resources[id].image);memset(&resources[id],0,sizeof(resources[id]));unrefs++;break;
	default:assert(!"unknown GPU command");
	}
	return OK;
}
int virtio_from_queue(struct virtio_device *d,int q,void **cookie,size_t *used){
	assert(d==&mock_dev && q==CONTROL && pending);
	if(timeout)return ENOENT;
	*cookie=completion;*used=used_len;pending=0;return OK;
}
static void start(void){assert(init(0,NULL)==OK && current && current->w==640 && visible==current->id);}
int main(void){
	struct fb_var_screeninfo v;struct fb_fix_screeninfo f;
	start();assert(announced==1 && allocated==3 && transfers==1 && flushes==1);
	assert(fb_open(1,0,17)==ENXIO && fb_open(0,0,17)==OK);
	assert(fb_ioctl(0,FBIOGET_VSCREENINFO,17,4,0,17,0)==OK);
	memcpy(&v,grant_data,sizeof(v));assert(v.xres==640 && v.yres==480 && v.bits_per_pixel==32 && v.red.offset==16);
	assert(fb_ioctl(0,FBIOGET_FSCREENINFO,17,4,0,17,0)==OK);
	memcpy(&f,grant_data,sizeof(f));assert(f.line_length==2560 && !f.mmio_start && !f.mmio_len);
	memset(grant_data,0x5a,20);
	assert(fb_write(0,2555,17,4,20,0,0)==20);
	assert(!memcmp(resources[visible].image+2555,grant_data,20));
	memset(grant_data,0,20);assert(fb_read(0,2555,17,4,20,0,0)==20 && grant_data[0]==0x5a);
	grant_fail=1;assert(fb_write(0,0,17,4,4,0,0)==EACCES);grant_fail=0;
	assert(fb_read(0,UINT64_MAX,17,4,1,0,0)==0);
	v.xres=v.xres_virtual=800;v.yres=v.yres_virtual=600;memcpy(grant_data,&v,sizeof(v));
	fail_alloc=1;assert(fb_ioctl(0,FBIOPUT_VSCREENINFO,17,4,0,17,0)==ENOMEM && current->w==640);
	fail_alloc=0;assert(fb_ioctl(0,FBIOPUT_VSCREENINFO,17,4,0,17,0)==OK && current->w==800);
	assert(detaches==1 && unrefs==1 && allocated==3 && visible==current->id);
	assert(fb_ioctl(0,FBIOPAN_DISPLAY,17,4,0,17,0)==OK);
	v.xres=v.xres_virtual=UINT32_MAX;memcpy(grant_data,&v,sizeof(v));
	assert(fb_ioctl(0,FBIOPUT_VSCREENINFO,17,4,0,17,0)==EINVAL && current->w==800);
	event=1;intr(0);assert(!event);
	assert(fb_close(0)==OK);signal_cb(SIGTERM);
	assert(!allocated && !device && !visible && detaches==2 && unrefs==2 && terminated==1);
	start();assert(fb_open(0,0,17)==OK);fail_flush=1;
	assert(fb_write(0,0,17,4,4,0,0)==EIO && !allocated && !device);fail_flush=0;assert(fb_close(0)==OK);
	start();assert(fb_open(0,0,17)==OK);bad_fence=1;
	assert(fb_write(0,0,17,4,4,0,0)==EIO && !allocated && !device);bad_fence=0;assert(fb_close(0)==OK);
	start();assert(fb_open(0,0,17)==OK);timeout=1;
	assert(fb_write(0,0,17,4,4,0,0)==ETIMEDOUT && !allocated && !device);timeout=0;assert(fb_close(0)==OK);
	assert(resets==4);
	puts("PASS: actual GPU driver create/attach, grant pixel transfer/flush, resolution, detach/unref, errors, fence and reset");
	return 0;
}
