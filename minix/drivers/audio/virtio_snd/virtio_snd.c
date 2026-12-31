/*
 * Native VirtIO sound PCM character service, MINIX BSD license.
 * Basic blocking signed 16-bit LE PCM at 48 kHz, one output/input stream.
 * No shared host buffers, mixer, compressed audio or unsupported features.
 */
#include <minix/service.h>
#include <minix/chardriver.h>
#include <minix/virtio.h>
#include <sys/ioc_sound.h>
#include "virtio_snd_core.h"

#define DEVICE_ID 25
#define CONTROL 0
#define EVENT 1
#define TX 2
#define RX 3
#define MAX_STREAMS 32U
#define CONTROL_BYTES 64U
#define EVENT_SLOTS 8U
#define EVENT_BYTES 8U
#define PERIOD_BYTES 3840U
#define PCM_BUFFER_BYTES (PERIOD_BYTES*4)
#define DATA_OFF 8U
#define STATUS_OFF (DATA_OFF+PERIOD_BYTES)
#define DMA_BYTES (STATUS_OFF+8U)
#define WAIT_POLLS 5000U
#define FORMAT_S16 5U
#define RATE_48000 7U
#define PCM_OK 0x8000U
#define EVT_XRUN 0x1101U
enum {
	PCM_INFO=0x100,PCM_SET_PARAMS=0x101,PCM_PREPARE=0x102,
	PCM_RELEASE=0x103,PCM_START=0x104,PCM_STOP=0x105
};
struct stream {
	int exists,prepared,started,xrun;
	uint32_t id;
	struct virtio_snd_pcm_metadata info;
	uint8_t *dma;phys_bytes pa;
	size_t cache_off,cache_len;
};
static struct stream pcm[2];
static struct virtio_device *device;
static uint8_t *control_tx,*control_rx,*event_dma;
static phys_bytes control_tx_pa,control_rx_pa,event_pa;
static int queues,opened,access_mode,paused;
static unsigned channels=2,num_events;
static struct {int pending;} event_slots[EVENT_SLOTS];
static int control_cookie,pcm_cookie;

static uint32_t get32(const uint8_t *p)
{
	return (uint32_t)p[0]|(uint32_t)p[1]<<8|(uint32_t)p[2]<<16|(uint32_t)p[3]<<24;
}
static void put32(uint8_t *p,uint32_t v)
{
	for(unsigned i=0;i<4;i++)p[i]=(uint8_t)(v>>(i*8));
}
static void stop_device(void)
{
	if(device){
		if(queues)virtio_free_queues(device);
		virtio_free_device(device);device=NULL;
	}
	queues=0;
	for(unsigned i=0;i<2;i++){
		if(pcm[i].dma){free_contig(pcm[i].dma,DMA_BYTES);pcm[i].dma=NULL;}
		pcm[i].prepared=pcm[i].started=0;pcm[i].cache_len=pcm[i].cache_off=0;
	}
	if(control_tx){free_contig(control_tx,CONTROL_BYTES);control_tx=NULL;}
	if(control_rx){free_contig(control_rx,CONTROL_BYTES);control_rx=NULL;}
	if(event_dma){free_contig(event_dma,EVENT_SLOTS*EVENT_BYTES);event_dma=NULL;}
	memset(event_slots,0,sizeof(event_slots));num_events=0;
}
static int fault(void)
{
	stop_device();return EIO;
}
static int wait_used(unsigned q,void *expected,size_t expected_len)
{
	void *cookie;size_t len;
	for(unsigned i=0;i<WAIT_POLLS;i++){
		if(virtio_from_queue(device,q,&cookie,&len)==OK){
			(void)virtio_had_irq(device);virtio_irq_enable(device);
			if(cookie!=expected || len!=expected_len)return fault();
			return OK;
		}
		micro_delay(1000);
	}
	stop_device();return ETIMEDOUT;
}
static int post_event(unsigned i)
{
	struct vumap_phys v={(event_pa+i*EVENT_BYTES)|1,EVENT_BYTES};
	int r;
	memset(event_dma+i*EVENT_BYTES,0,EVENT_BYTES);
	r=virtio_to_queue(device,EVENT,&v,1,&event_slots[i]);
	if(r==OK)event_slots[i].pending=1;
	return r;
}
static int drain_events(void)
{
	void *cookie;size_t len;unsigned i;
	if(!device)return EIO;
	for(unsigned k=0;k<num_events;k++){
		if(virtio_from_queue(device,EVENT,&cookie,&len)!=OK)break;
		for(i=0;i<num_events && cookie!=&event_slots[i];i++){}
		if(i==num_events || !event_slots[i].pending || len!=EVENT_BYTES)return fault();
		event_slots[i].pending=0;
		const uint8_t *p=event_dma+i*EVENT_BYTES;
		if(get32(p)==EVT_XRUN){
			for(unsigned j=0;j<2;j++)
				if(pcm[j].exists && pcm[j].id==get32(p+4))pcm[j].xrun=1;
		}
		if(post_event(i)!=OK)return fault();
	}
	return OK;
}
static int control(unsigned bytes,unsigned response)
{
	struct vumap_phys v[2];int r;
	if(!device)return EIO;
	memset(control_rx,0,CONTROL_BYTES);
	v[0]=(struct vumap_phys){control_tx_pa,bytes};
	v[1]=(struct vumap_phys){control_rx_pa|1,response};
	if(virtio_to_queue(device,CONTROL,v,2,&control_cookie)!=OK)return fault();
	if((r=wait_used(CONTROL,&control_cookie,response))!=OK)return r;
	if(get32(control_rx)!=PCM_OK)return fault();
	return drain_events();
}
static int ctl_stream(struct stream *s,unsigned op)
{
	memset(control_tx,0,8);put32(control_tx,op);put32(control_tx+4,s->id);
	return control(8,4);
}
static int query_streams(void)
{
	uint8_t cfg[VIRTIO_SND_CONFIG_BYTES],check[VIRTIO_SND_CONFIG_BYTES];
	struct virtio_snd_config_metadata c;struct virtio_snd_pcm_metadata info;
	struct virtio_snd_pcm_geometry geometry;int r;
	for(unsigned i=0;i<sizeof(cfg);i++)cfg[i]=virtio_sread8(device,i);
	for(unsigned i=0;i<sizeof(check);i++)check[i]=virtio_sread8(device,i);
	if(memcmp(cfg,check,sizeof(cfg)) ||
	    virtio_snd_config_decode(cfg,sizeof(cfg),&c)!=OK ||
	    !c.streams || c.streams>MAX_STREAMS)return ENOTSUP;
	for(unsigned i=0;i<c.streams;i++){
		memset(control_tx,0,16);put32(control_tx,PCM_INFO);put32(control_tx+4,i);
		put32(control_tx+8,1);put32(control_tx+12,VIRTIO_SND_PCM_INFO_BYTES);
		if((r=control(16,4+VIRTIO_SND_PCM_INFO_BYTES))!=OK)return r;
		if(virtio_snd_pcm_decode(control_rx+4,VIRTIO_SND_PCM_INFO_BYTES,&info)!=OK)return fault();
		if(pcm[info.direction].exists)continue;
		if(virtio_snd_pcm_geometry(&info,2,FORMAT_S16,RATE_48000,&geometry)!=OK &&
		    virtio_snd_pcm_geometry(&info,1,FORMAT_S16,RATE_48000,&geometry)!=OK)continue;
		pcm[info.direction].exists=1;pcm[info.direction].id=i;
		pcm[info.direction].info=info;
	}
	return pcm[0].exists || pcm[1].exists?OK:ENODEV;
}
static int channel_supported(unsigned ch,int access)
{
	struct virtio_snd_pcm_geometry g;
	for(unsigned dir=0;dir<2;dir++){
		if(!(access&(dir==VIRTIO_SND_DIRECTION_OUTPUT?W_BIT:R_BIT)))continue;
		if(!pcm[dir].exists ||
		    virtio_snd_pcm_geometry(&pcm[dir].info,ch,FORMAT_S16,RATE_48000,&g)!=OK)
			return 0;
	}
	return 1;
}
static int prepare_stream(struct stream *s)
{
	int r;
	if(s->prepared)return OK;
	memset(control_tx,0,24);
	put32(control_tx,PCM_SET_PARAMS);put32(control_tx+4,s->id);
	put32(control_tx+8,PCM_BUFFER_BYTES);put32(control_tx+12,PERIOD_BYTES);
	/* Stream features=0, requested linear PCM only. */
	control_tx[20]=channels;control_tx[21]=FORMAT_S16;control_tx[22]=RATE_48000;
	if((r=control(24,4))!=OK || (r=ctl_stream(s,PCM_PREPARE))!=OK)return r;
	s->prepared=1;s->xrun=0;return OK;
}
static int close_stream(struct stream *s)
{
	int r;
	if(!device || !s->prepared)return OK;
	if(s->started && (r=ctl_stream(s,PCM_STOP))!=OK)return r;
	s->started=0;
	if((r=ctl_stream(s,PCM_RELEASE))!=OK)return r;
	s->prepared=0;s->xrun=0;s->cache_off=s->cache_len=0;
	memset(s->dma,0,DMA_BYTES);
	return OK;
}
static int period(struct stream *s,int capture)
{
	struct vumap_phys v[3];int r;unsigned q=capture?RX:TX;
	if(!device)return EIO;
	if(s->xrun && (r=close_stream(s))!=OK)return r;
	if((r=prepare_stream(s))!=OK)return r;
	put32(s->dma,s->id);
	memset(s->dma+STATUS_OFF,0,8);
	if(capture)memset(s->dma+DATA_OFF,0,PERIOD_BYTES);
	v[0]=(struct vumap_phys){s->pa,4};
	v[1]=(struct vumap_phys){(s->pa+DATA_OFF)|(capture?1:0),PERIOD_BYTES};
	v[2]=(struct vumap_phys){(s->pa+STATUS_OFF)|1,8};
	/* Post a full period before START, so the first transfer is ready.
	 * The control queue and PCM queue are independent. */
	if(virtio_to_queue(device,q,v,3,&pcm_cookie)!=OK)return fault();
	if(!s->started){
		if((r=ctl_stream(s,PCM_START))!=OK)return r;
		s->started=1;
	}
	if((r=wait_used(q,&pcm_cookie,(capture?PERIOD_BYTES:0)+8))!=OK)return r;
	if(get32(s->dma+STATUS_OFF)!=PCM_OK ||
	    get32(s->dma+STATUS_OFF+4)>PCM_BUFFER_BYTES)return fault();
	if((r=drain_events())!=OK)return r;
	return OK;
}
static int audio_open(devminor_t minor,int access,endpoint_t UNUSED(user))
{
	if(minor)return ENXIO;
	if(!device)return EIO;
	if(opened)return EBUSY;
	if(!(access&(R_BIT|W_BIT)))return EINVAL;
	if(!channel_supported(2,access) && !channel_supported(1,access))return ENOTSUP;
	channels=channel_supported(2,access)?2:1;
	access_mode=access;opened=1;paused=0;
	return OK;
}
static int reset_streams(void)
{
	int r;
	for(unsigned i=0;i<2;i++)if((r=close_stream(&pcm[i]))!=OK)return r;
	return device?OK:EIO;
}
static int audio_close(devminor_t minor)
{
	int r;
	if(minor || !opened)return EINVAL;
	r=reset_streams();
	opened=0;access_mode=0;paused=0;
	return r;
}
static ssize_t audio_write(devminor_t minor,u64_t UNUSED(pos),endpoint_t ep,
    cp_grant_id_t grant,size_t bytes,int flags,cdev_id_t UNUSED(id))
{
	struct stream *s=&pcm[VIRTIO_SND_DIRECTION_OUTPUT];int r;
	if(minor || !opened || !(access_mode&W_BIT))return EBADF;
	if(!device)return EIO;
	if(!bytes)return 0;
	if(paused || (flags&CDEV_NONBLOCK))return EAGAIN;
	if(bytes%(channels*2))return EINVAL;
	bytes=MIN(bytes,PERIOD_BYTES);
	/* Recover a previous XRUN before copying new user bytes. */
	if(s->xrun && (r=close_stream(s))!=OK)return r;
	memset(s->dma+DATA_OFF,0,PERIOD_BYTES);
	if((r=sys_safecopyfrom(ep,grant,0,(vir_bytes)(s->dma+DATA_OFF),bytes))!=OK)return r;
	if((r=period(s,0))!=OK)return r;
	return bytes;
}
static ssize_t audio_read(devminor_t minor,u64_t UNUSED(pos),endpoint_t ep,
    cp_grant_id_t grant,size_t bytes,int flags,cdev_id_t UNUSED(id))
{
	struct stream *s=&pcm[VIRTIO_SND_DIRECTION_INPUT];int r;
	if(minor || !opened || !(access_mode&R_BIT))return EBADF;
	if(!device)return EIO;
	if(!bytes)return 0;
	if(paused)return EAGAIN;
	if(bytes%(channels*2))return EINVAL;
	if(!s->cache_len){
		if(flags&CDEV_NONBLOCK)return EAGAIN;
		if((r=period(s,1))!=OK)return r;
		s->cache_off=0;s->cache_len=PERIOD_BYTES;
	}
	bytes=MIN(bytes,s->cache_len);
	r=sys_safecopyto(ep,grant,0,(vir_bytes)(s->dma+DATA_OFF+s->cache_off),bytes);
	if(r!=OK)return r;
	s->cache_off+=bytes;s->cache_len-=bytes;
	return bytes;
}
static int audio_ioctl(devminor_t minor,unsigned long req,endpoint_t ep,
    cp_grant_id_t grant,int UNUSED(flags),endpoint_t UNUSED(user),cdev_id_t UNUSED(id))
{
	unsigned v;int r;
	if(minor || !opened)return EBADF;
	if(!device)return EIO;
	switch(req){
	case DSPIORESET:return reset_streams();
	case DSPIOPAUSE:
		if((r=reset_streams())!=OK)return r;
		paused=1;return OK;
	case DSPIORESUME:paused=0;return OK;
	case DSPIOMAX:v=PERIOD_BYTES;break;
	case DSPIORATE:case DSPIOSIZE:case DSPIOBITS:case DSPIOSIGN:case DSPIOSTEREO:
		if((r=sys_safecopyfrom(ep,grant,0,(vir_bytes)&v,sizeof(v)))!=OK)return r;
		if(req==DSPIORATE)return v==48000?OK:EINVAL;
		if(req==DSPIOSIZE)return v==PERIOD_BYTES?OK:EINVAL;
		if(req==DSPIOBITS)return v==16?OK:EINVAL;
		if(req==DSPIOSIGN)return v==1?OK:EINVAL;
		if(v>1 || !channel_supported(v+1,access_mode))return EINVAL;
		/* Reapplying the current format must not discard pending capture. */
		if(channels==v+1)return OK;
		if((r=reset_streams())!=OK)return r;
		channels=v+1;return OK;
	default:return ENOTTY;
	}
	return sys_safecopyto(ep,grant,0,(vir_bytes)&v,sizeof(v));
}
static void intr(unsigned UNUSED(mask))
{
	if(!device)return;
	(void)virtio_had_irq(device);
	if(drain_events()==OK)virtio_irq_enable(device);
}
static struct chardriver table={
	.cdr_open=audio_open,.cdr_close=audio_close,.cdr_read=audio_read,
	.cdr_write=audio_write,.cdr_ioctl=audio_ioctl,.cdr_intr=intr
};
static int init(int UNUSED(type),sef_init_info_t *UNUSED(info))
{
	int r;
	memset(pcm,0,sizeof(pcm));opened=access_mode=paused=0;
	device=virtio_setup_device(DEVICE_ID,"virtio_snd",NULL,0,1,0);
	if(!device)return ENODEV;
	if(!virtio_is_modern(device)){r=ENOTSUP;goto fail;}
	if((r=virtio_alloc_queues(device,4))!=OK)goto fail;
	queues=1;
	control_tx=alloc_contig(CONTROL_BYTES,AC_ALIGN4K,&control_tx_pa);
	control_rx=alloc_contig(CONTROL_BYTES,AC_ALIGN4K,&control_rx_pa);
	event_dma=alloc_contig(EVENT_SLOTS*EVENT_BYTES,AC_ALIGN4K,&event_pa);
	if(!control_tx || !control_rx || !event_dma){r=ENOMEM;goto fail;}
	if((control_tx_pa|control_rx_pa|event_pa)&1){r=EINVAL;goto fail;}
	virtio_device_ready(device);virtio_irq_enable(device);
	for(unsigned i=0;i<EVENT_SLOTS;i++){
		r=post_event(i);if(r==EAGAIN)break;
		if(r!=OK)goto fail;
		num_events++;
	}
	if(!num_events){r=ENOSPC;goto fail;}
	if((r=query_streams())!=OK)goto fail;
	for(unsigned i=0;i<2;i++)if(pcm[i].exists){
		pcm[i].dma=alloc_contig(DMA_BYTES,AC_ALIGN4K,&pcm[i].pa);
		if(!pcm[i].dma){r=ENOMEM;goto fail;}
		if(pcm[i].pa&1){r=EINVAL;goto fail;}
		memset(pcm[i].dma,0,DMA_BYTES);
	}
	chardriver_announce();
	printf("virtio_snd: PCM 48000 S16, playback %d capture %d\n",pcm[0].exists,pcm[1].exists);
	return OK;
fail:
	stop_device();return r;
}
static void signal_cb(int signo)
{
	if(signo==SIGTERM){(void)reset_streams();stop_device();chardriver_terminate();}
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
