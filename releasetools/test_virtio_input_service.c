/* Host transport peer for actual VirtIO input service. */
#define main virtio_input_service_main
#include "../minix/drivers/hid/virtio_input/virtio_input.c"
#undef main
#define CAPACITY 4
struct posted {uint8_t *p;void *cookie;size_t len;int used,complete;};
static struct posted event[CAPACITY],status;
static struct virtio_device mock_dev;
static unsigned ready,reset_count,allocated,announced,terminated,kind=1,led_timeout;
static int config_error;
static unsigned freed, announce_count;
static size_t led_completion_len;
static int led_wrong_cookie;
static struct {int mouse;unsigned page,code;int value,flags;} output[64];
static unsigned outputs,led_updates;
void env_parse(const char *n,const char *f,int x,long *v,long min,long max) {
	assert(!strcmp(n,"instance") && !strcmp(f,"d") && !x && min==0 && max==255);*v=kind-1;
}
struct virtio_device *virtio_setup_device(unsigned id,const char *name,void *feat,int n,int dev,int skip) {
	assert(id==18 && !strcmp(name,"virtio_input") && !feat && !n && dev==1 && skip==(int)kind-1);
	return &mock_dev;
}
int virtio_is_modern(struct virtio_device *d) {assert(d==&mock_dev);return 1;}
int virtio_input_config_query(struct virtio_device *d,uint8_t selected,uint8_t subselected,uint8_t *out,size_t len) {
	uint8_t p[VIRTIO_INPUT_CONFIG_BYTES]={0};
	assert(d==&mock_dev && len==sizeof(p) && out);
	if(config_error)return config_error;
	p[0]=selected;p[1]=subselected;
	if(selected==VIRTIO_INPUT_BITS_SELECT) {
		if(subselected==EV_KEY) {
			p[2]=42;
			if(kind==1){p[8+30/8]|=1U<<(30%8);p[8+42/8]|=1U<<(42%8);}
			else if(kind==2||kind==3) p[8+BTN_LEFT/8]|=1U<<(BTN_LEFT%8);
		} else if(subselected==EV_LED && kind==1){p[2]=1;p[8]=7;}
		else if(subselected==EV_REL && kind==2){p[2]=2;p[8]=3;p[9]=1;}
		else if(subselected==EV_REL && kind==4){p[2]=2;p[9]=1;}
		else if(subselected==EV_ABS && kind==3){p[2]=1;p[8]=3;}
	} else if(selected==VIRTIO_INPUT_ABS_SELECT) {
		assert(kind==3 && (subselected==0||subselected==1));
		p[2]=20;put32(p+8,0);put32(p+12,32767);
	}
	memcpy(out,p,sizeof(p));return OK;
}
int virtio_alloc_queues(struct virtio_device *d,int n){assert(d==&mock_dev && n==2);return OK;}
void virtio_device_ready(struct virtio_device *d){assert(d==&mock_dev);ready=1;}
void virtio_irq_enable(struct virtio_device *d){assert(d==&mock_dev);}
int virtio_had_irq(struct virtio_device *d){assert(d==&mock_dev);return 1;}
void virtio_free_queues(struct virtio_device *d){
	assert(d==&mock_dev);ready=0;reset_count++;
	memset(event,0,sizeof(event));memset(&status,0,sizeof(status));
}
void virtio_free_device(struct virtio_device *d){assert(d==&mock_dev && !ready);freed++;}
void *alloc_contig(size_t n,int flags,phys_bytes *p){
	void *buf=malloc(n);assert(buf && flags==AC_ALIGN4K);*p=(uintptr_t)buf;allocated++;return buf;
}
void free_contig(void *p,size_t n){assert(!ready && n==DMA_BYTES && allocated);free(p);allocated--;}
int sys_setalarm(unsigned ticks,int abs){assert(!abs && (ticks==10||!ticks));return OK;}
unsigned sys_hz(void){return 100;}
void micro_delay(unsigned us){assert(us==1000);}
int virtio_to_queue(struct virtio_device *d,int q,struct vumap_phys *v,size_t n,void *cookie){
	assert(d==&mock_dev && ready && n==1 && v->vp_size==8);
	if(q==STATUS_QUEUE) {
		assert(!(v->vp_addr&1) && !status.used);
		uint8_t *p=(uint8_t *)(uintptr_t)v->vp_addr;
		assert(get16(p)==EV_LED && get16(p+2)<3 && get32(p+4)<=1);
		status=(struct posted){.p=p,.cookie=led_wrong_cookie?&status:cookie,
		    .len=led_completion_len,.used=1,.complete=!led_timeout};led_updates++;
		return OK;
	}
	assert(q==EVENT_QUEUE && v->vp_addr&1);
	for(unsigned i=0;i<CAPACITY;i++)if(!event[i].used) {
		event[i]=(struct posted){.p=(uint8_t *)(uintptr_t)(v->vp_addr&~(phys_bytes)1),.cookie=cookie,.used=1};
		return OK;
	}
	return EAGAIN;
}
int virtio_from_queue(struct virtio_device *d,int q,void **cookie,size_t *len){
	assert(d==&mock_dev && ready);
	if(q==STATUS_QUEUE) {
		if(!status.complete)return ENOENT;
		*cookie=status.cookie;*len=status.len;memset(&status,0,sizeof(status));return OK;
	}
	assert(q==EVENT_QUEUE);
	for(unsigned i=0;i<CAPACITY;i++)if(event[i].complete) {
		*cookie=event[i].cookie;*len=event[i].len;memset(&event[i],0,sizeof(event[i]));return OK;
	}
	return ENOENT;
}
void inputdriver_announce(unsigned t){announced=t;announce_count++;}
void inputdriver_terminate(void){terminated++;}
void inputdriver_send_event(int mouse,unsigned short page,unsigned short code,int value,int flags){
	assert(outputs<sizeof(output)/sizeof(output[0]));
	output[outputs++]=(typeof(output[0])){mouse,page,code,value,flags};
}
static void inject(unsigned type,unsigned code,int32_t value,size_t len,int polling){
	for(unsigned i=0;i<CAPACITY;i++)if(event[i].used && !event[i].complete){
		put16(event[i].p,type);put16(event[i].p+2,code);put32(event[i].p+4,(uint32_t)value);
		event[i].len=len;event[i].complete=1;
		if(polling)alarm_cb(0);else intr(1);
		return;
	}
	assert(!"no event receive descriptor");
}
static void setup(unsigned mode){
	kind=mode; /* Exercise the service state across successive init/stop calls. */
	assert(init(0,NULL)==OK && active==CAPACITY && allocated==1);
}
int main(void){
	setup(1);
	assert(announced==INPUT_DEV_KBD);
	inject(EV_KEY,30,1,8,0);inject(EV_KEY,30,2,8,1);inject(EV_KEY,30,0,8,0);
	assert(outputs==3 && output[0].code==INPUT_KEY_A && output[0].value==1 &&
	    output[1].value==1 && output[2].value==0);
	inject(EV_KEY,42,1,8,0);inject(EV_SYN,SYN_DROPPED,0,8,0);
	assert(outputs==5 && output[4].code==INPUT_KEY_LEFT_SHIFT && !output[4].value);
	inject(EV_KEY,30,1,8,0);assert(outputs==5);
	inject(EV_SYN,SYN_REPORT,0,8,0);inject(EV_KEY,30,1,8,0);assert(outputs==6);
	setleds(1U<<INPUT_LED_CAPSLOCK);assert(led_updates==3);
	inject(EV_SYN,SYN_DROPPED,0,8,0);
	stop_device();assert(outputs==7 && !output[6].value && !allocated);
	setup(2);assert(announced==INPUT_DEV_MOUSE);
	inject(EV_REL,0,-12,8,0);inject(EV_REL,1,8,8,0);inject(EV_REL,REL_WHEEL,-1,8,0);
	inject(EV_KEY,BTN_LEFT,1,8,0);inject(EV_KEY,BTN_LEFT,0,8,0);
	assert(outputs==12 && output[7].mouse && output[7].code==INPUT_GD_X &&
	    output[7].value==-12 && output[7].flags==INPUT_FLAG_REL &&
	    output[9].code==HID_WHEEL && output[10].page==INPUT_PAGE_BUTTON);
	stop_device();
	setup(3);assert(announced==INPUT_DEV_MOUSE);
	inject(EV_ABS,0,32767,8,0);inject(EV_ABS,1,0,8,1);
	assert(outputs==14 && output[12].value==65535 && output[12].flags==INPUT_FLAG_ABS && !output[13].value);
	inject(EV_ABS,0,-1,8,0);assert(outputs==14);
	inject(EV_ABS,1,5,7,0);assert(terminated==1 && !device && !allocated);
	setup(4);assert(announced==INPUT_DEV_MOUSE);
	inject(EV_REL,REL_WHEEL,2,8,0);
	inject(EV_REL,0,5,8,0);inject(EV_ABS,0,10,8,0);
	assert(outputs==15 && output[14].code==HID_WHEEL && output[14].value==2);
	stop_device();
	kind=5;assert(init(0,NULL)==ENOTSUP && !device && !allocated);
	setup(1);assert(announced==INPUT_DEV_KBD);
	led_timeout=1;setleds(0);assert(terminated==2 && !device && !allocated && reset_count==5);
	unsigned old_freed=freed, old_announced=announce_count, old_outputs=outputs;
	config_error=EIO;kind=1;assert(init(0,NULL)==EIO && !device && !allocated && !ready && reset_count==5);
	assert(freed==old_freed+1 && announce_count==old_announced && outputs==old_outputs);
	config_error=0;led_timeout=0;setup(1);stop_device();
	assert(!device && !allocated && !ready && announce_count==old_announced+1 && reset_count==6);
	/* Real QEMU reports the fixed consumed LED descriptor size. */
	setup(1);
	led_completion_len=EVENT_BYTES;
	unsigned old_led_updates=led_updates, old_terminated=terminated;
	setleds(1U<<INPUT_LED_CAPSLOCK);
	assert(device && allocated && ready && active==CAPACITY && !status.used);
	assert(led_updates==old_led_updates+3 && terminated==old_terminated);
	led_completion_len=0;
	setleds(0);
	assert(device && allocated && ready && active==CAPACITY && !status.used);
	assert(led_updates==old_led_updates+6 && terminated==old_terminated);
	old_outputs=outputs;
	inject(EV_KEY,30,1,EVENT_BYTES,0);inject(EV_KEY,30,0,EVENT_BYTES,1);
	assert(outputs==old_outputs+2 && output[old_outputs].code==INPUT_KEY_A &&
	    output[old_outputs].value==1 && output[old_outputs+1].value==0);
	stop_device();
	static const size_t bad_led_lengths[]={1,EVENT_BYTES-1,EVENT_BYTES+1,SIZE_MAX};
	for(unsigned i=0;i<sizeof(bad_led_lengths)/sizeof(bad_led_lengths[0]);i++) {
		setup(1);led_completion_len=bad_led_lengths[i];
		unsigned old_resets=reset_count;
		old_terminated=terminated;old_led_updates=led_updates;old_outputs=outputs;
		setleds(0);
		assert(!device && !allocated && !ready && !status.used);
		assert(reset_count==old_resets+1 && terminated==old_terminated+1);
		assert(led_updates==old_led_updates+1 && outputs==old_outputs);
	}
	for(unsigned i=0;i<2;i++) {
		setup(1);led_wrong_cookie=1;led_completion_len=i?EVENT_BYTES:0;
		unsigned old_resets=reset_count;
		old_terminated=terminated;old_led_updates=led_updates;old_outputs=outputs;
		setleds(0);
		assert(!device && !allocated && !ready && !status.used);
		assert(reset_count==old_resets+1 && terminated==old_terminated+1);
		assert(led_updates==old_led_updates+1 && outputs==old_outputs);
	}
	led_wrong_cookie=0;led_completion_len=EVENT_BYTES;
	setup(1);setleds(0);assert(device && ready && !status.used);stop_device();
	puts("PASS: actual input service keyboard/repeat, relative mouse, tablet, LED status 0/8, bounded rejection and recovery, drop recovery, fresh capabilities on restart, wheel-only input, timeout and reset");
	return 0;
}
