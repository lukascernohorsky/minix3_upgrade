/* Host wire peer for actual VirtIO PCM character service; no audio played. */
#include <stdint.h>
struct virtio_device;
uint8_t virtio_sread8(struct virtio_device *,int);
#define R_BIT 4
#define W_BIT 2
#define CDEV_NONBLOCK 1
#define main virtio_snd_service_main
#include "../minix/drivers/audio/virtio_snd/virtio_snd.c"
#undef main
#define ECAP 4
struct posted {uint8_t *p;void *cookie;size_t len;int pending,complete;};
static struct posted control_req,event_req[ECAP],data_req[2];
static struct virtio_device mock_dev;
static unsigned ready,allocated,resets,announced,terminated,grant_fail,bad_status,timeout,bad_event;
static unsigned configured[2],prepared[2],started[2],stop_count[2],release_count[2],period_count[2];
static uint8_t grant_data[PERIOD_BYTES],playback[PERIOD_BYTES];
static uint8_t *data_ptr[2],*status_ptr[2];

struct virtio_device *virtio_setup_device(unsigned id,const char *name,void *feat,int n,int dev,int skip){
	assert(id==25 && !strcmp(name,"virtio_snd") && !feat && !n && dev==1 && !skip);
	assert(!ready && !allocated);return &mock_dev;
}
int virtio_is_modern(struct virtio_device *d){assert(d==&mock_dev);return 1;}
uint8_t virtio_sread8(struct virtio_device *d,int off){assert(d==&mock_dev && off>=0 && off<12);return off==4?2:0;}
int virtio_alloc_queues(struct virtio_device *d,int n){assert(d==&mock_dev && n==4);return OK;}
void virtio_device_ready(struct virtio_device *d){assert(d==&mock_dev);ready=1;}
void virtio_irq_enable(struct virtio_device *d){assert(d==&mock_dev);}
int virtio_had_irq(struct virtio_device *d){assert(d==&mock_dev);return 1;}
void virtio_free_queues(struct virtio_device *d){
	assert(d==&mock_dev);ready=0;resets++;
	memset(&control_req,0,sizeof(control_req));memset(event_req,0,sizeof(event_req));
	memset(data_req,0,sizeof(data_req));memset(configured,0,sizeof(configured));
	memset(prepared,0,sizeof(prepared));memset(started,0,sizeof(started));
}
void virtio_free_device(struct virtio_device *d){assert(d==&mock_dev && !ready);}
void *alloc_contig(size_t n,int flags,phys_bytes *p){
	assert(flags==AC_ALIGN4K);void *buf=malloc(n);assert(buf);allocated++;*p=(uintptr_t)buf;return buf;
}
void free_contig(void *p,size_t n){assert(p && n && allocated && !ready);free(p);allocated--;}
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
static void finish_data(unsigned dir){
	assert(started[dir] && data_req[dir].pending && !data_req[dir].complete);
	if(timeout)return;
	if(dir)for(unsigned i=0;i<PERIOD_BYTES;i++)data_ptr[dir][i]=(uint8_t)(i^0xa5);
	else memcpy(playback,data_ptr[dir],PERIOD_BYTES);
	put32(status_ptr[dir],bad_status?0x8003:PCM_OK);put32(status_ptr[dir]+4,0);
	data_req[dir].complete=1;period_count[dir]++;
}
static uint8_t *address(struct vumap_phys v){return (uint8_t *)(uintptr_t)(v.vp_addr&~(phys_bytes)1);}
int virtio_to_queue(struct virtio_device *d,int q,struct vumap_phys *v,size_t n,void *cookie){
	assert(d==&mock_dev && ready);
	if(q==EVENT){
		assert(n==1 && (v[0].vp_addr&1) && v[0].vp_size==8);
		for(unsigned i=0;i<ECAP;i++)if(!event_req[i].pending){
			event_req[i]=(struct posted){.p=address(v[0]),.cookie=cookie,.pending=1};return OK;
		}
		return EAGAIN;
	}
	if(q==CONTROL){
		assert(n==2 && !(v[0].vp_addr&1) && (v[1].vp_addr&1) && !control_req.pending);
		const uint8_t *in=address(v[0]);uint8_t *out=address(v[1]);
		unsigned op=get32(in),id=get32(in+4);assert(id<2);
		control_req=(struct posted){.cookie=cookie,.pending=1,.complete=1,.len=v[1].vp_size};
		put32(out,PCM_OK);
		switch(op){
		case PCM_INFO:
			assert(v[0].vp_size==16 && get32(in+8)==1 && get32(in+12)==32 && v[1].vp_size==36);
			put32(out+12,1U<<FORMAT_S16);put32(out+20,1U<<RATE_48000);
			out[28]=id;out[29]=1;out[30]=2;break;
		case PCM_SET_PARAMS:
			assert(v[0].vp_size==24 && !prepared[id] && get32(in+8)==PCM_BUFFER_BYTES &&
			    get32(in+12)==PERIOD_BYTES && !get32(in+16) &&
			    (in[20]==1||in[20]==2) && in[21]==FORMAT_S16 && in[22]==RATE_48000);
			configured[id]=1;break;
		case PCM_PREPARE:
			assert(configured[id] && !prepared[id]);prepared[id]=1;break;
		case PCM_START:
			assert(prepared[id] && !started[id] && data_req[id].pending);
			started[id]=1;finish_data(id);break;
		case PCM_STOP:
			assert(started[id] && !data_req[id].pending);started[id]=0;stop_count[id]++;break;
		case PCM_RELEASE:
			assert(prepared[id] && !started[id] && !data_req[id].pending);
			prepared[id]=configured[id]=0;release_count[id]++;break;
		default:assert(!"unknown sound control");
		}
		return OK;
	}
	assert(q==TX||q==RX);unsigned dir=q==RX;
	assert(n==3 && !data_req[dir].pending && prepared[dir] && !(v[0].vp_addr&1) &&
	    !!(v[1].vp_addr&1)==dir && (v[2].vp_addr&1) &&
	    v[0].vp_size==4 && v[1].vp_size==PERIOD_BYTES && v[2].vp_size==8 &&
	    get32(address(v[0]))==dir);
	data_ptr[dir]=address(v[1]);status_ptr[dir]=address(v[2]);
	data_req[dir]=(struct posted){.cookie=cookie,.pending=1,.len=(dir?PERIOD_BYTES:0)+8};
	if(started[dir])finish_data(dir);
	return OK;
}
int virtio_from_queue(struct virtio_device *d,int q,void **cookie,size_t *len){
	assert(d==&mock_dev && ready);
	struct posted *p=NULL;
	if(q==CONTROL)p=&control_req;
	else if(q==EVENT){for(unsigned i=0;i<ECAP;i++)if(event_req[i].complete){p=&event_req[i];break;}}
	else {assert(q==TX||q==RX);p=&data_req[q==RX];}
	if(!p || !p->complete)return ENOENT;
	*cookie=p->cookie;*len=p->len;memset(p,0,sizeof(*p));return OK;
}
static void event_inject(unsigned code,unsigned id,size_t len){
	for(unsigned i=0;i<ECAP;i++)if(event_req[i].pending){
		put32(event_req[i].p,code);put32(event_req[i].p+4,id);
		event_req[i].complete=1;event_req[i].len=len;intr(0);return;
	}
	assert(!"missing event descriptor");
}
static void start(void){assert(init(0,NULL)==OK && allocated==5 && num_events==4);}
int main(void){
	start();assert(announced==1 && audio_open(0,R_BIT|W_BIT,17)==OK);
	assert(audio_open(0,W_BIT,17)==EBUSY && !period_count[1]);
	memset(grant_data,0x55,16);
	assert(audio_write(0,0,17,4,16,CDEV_NONBLOCK,0)==EAGAIN);
	assert(audio_write(0,0,17,4,3,0,0)==EINVAL);
	grant_fail=1;assert(audio_write(0,0,17,4,16,0,0)==EACCES);grant_fail=0;
	assert(audio_write(0,0,17,4,16,0,0)==16 && started[0] && !started[1]);
	assert(!memcmp(grant_data,playback,16) && playback[16]==0 && playback[PERIOD_BYTES-1]==0);
	event_inject(EVT_XRUN,0,8);
	memset(grant_data,0x77,16);
	assert(audio_write(0,0,17,4,16,0,0)==16 && stop_count[0]==1 && release_count[0]==1 && playback[0]==0x77);
	assert(audio_read(0,0,17,4,16,CDEV_NONBLOCK,0)==EAGAIN && !period_count[1]);
	assert(audio_read(0,0,17,4,16,0,0)==16 && started[1] && period_count[1]==1);
	for(unsigned i=0;i<16;i++)assert(grant_data[i]==(uint8_t)(i^0xa5));
	grant_fail=1;assert(audio_read(0,0,17,4,16,0,0)==EACCES);grant_fail=0;
	assert(audio_read(0,0,17,4,16,CDEV_NONBLOCK,0)==16 && period_count[1]==1);
	for(unsigned i=0;i<16;i++)assert(grant_data[i]==(uint8_t)((i+16)^0xa5));
	unsigned stereo=1;
	unsigned saved_stops=stop_count[0]+stop_count[1],saved_releases=release_count[0]+release_count[1];
	memcpy(grant_data,&stereo,sizeof(stereo));
	assert(audio_ioctl(0,DSPIOSTEREO,17,4,0,17,0)==OK);
	assert(started[0] && started[1] && channels==2);
	assert(stop_count[0]+stop_count[1]==saved_stops && release_count[0]+release_count[1]==saved_releases);
	assert(audio_read(0,0,17,4,16,CDEV_NONBLOCK,0)==16 && period_count[1]==1);
	for(unsigned i=0;i<16;i++)assert(grant_data[i]==(uint8_t)((i+32)^0xa5));
	stereo=0;memcpy(grant_data,&stereo,sizeof(stereo));
	assert(audio_ioctl(0,DSPIOSTEREO,17,4,0,17,0)==OK && channels==1);
	assert(!started[0] && !started[1] && !pcm[1].cache_len);
	assert(stop_count[0]+stop_count[1]==saved_stops+2 && release_count[0]+release_count[1]==saved_releases+2);
	assert(audio_read(0,0,17,4,16,CDEV_NONBLOCK,0)==EAGAIN);
	unsigned rate=44100;memcpy(grant_data,&rate,sizeof(rate));
	assert(audio_ioctl(0,DSPIORATE,17,4,0,17,0)==EINVAL);
	rate=48000;memcpy(grant_data,&rate,sizeof(rate));assert(audio_ioctl(0,DSPIORATE,17,4,0,17,0)==OK);
	assert(audio_ioctl(0,DSPIOPAUSE,17,4,0,17,0)==OK && !started[0] && !started[1]);
	assert(audio_write(0,0,17,4,16,0,0)==EAGAIN);
	assert(audio_ioctl(0,DSPIORESUME,17,4,0,17,0)==OK);
	assert(audio_close(0)==OK && !opened);
	assert(audio_open(0,W_BIT,17)==OK && audio_read(0,0,17,4,16,0,0)==EBADF);
	assert(audio_write(0,0,17,4,16,0,0)==16);
	signal_cb(SIGTERM);assert(!allocated && !device && terminated==1);
	start();assert(audio_open(0,W_BIT,17)==OK);bad_status=1;
	assert(audio_write(0,0,17,4,16,0,0)==EIO && !allocated && !device);bad_status=0;
	start();assert(audio_open(0,R_BIT,17)==OK);timeout=1;
	assert(audio_read(0,0,17,4,16,0,0)==ETIMEDOUT && !allocated && !device);timeout=0;
	start();bad_event=1;event_inject(EVT_XRUN,0,bad_event?7:8);assert(!allocated && !device && resets==4);
	puts("PASS: actual PCM service control, playback data, capture data, XRUN, cache, grant errors, stop/release, timeouts and reset");
	return 0;
}
