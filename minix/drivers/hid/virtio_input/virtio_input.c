/*
 * Native VirtIO input service, MINIX BSD license.
 * One modern PCI input device per service; existing input server receives
 * USB HID format events. No evdev ABI, multitouch or synthetic input.
 */
#include <minix/service.h>
#include <minix/inputdriver.h>
#include <minix/virtio.h>
#include "virtio_input_core.h"

#define DEVICE_ID 18
#define EVENT_QUEUE 0
#define STATUS_QUEUE 1
#define SLOTS 32U
#define EVENT_BYTES 8U
#define DMA_BYTES ((SLOTS+1)*EVENT_BYTES)
#define LED_WAIT 500U
#define ABS_EXTENT 65536U
#define EV_SYN 0
#define EV_KEY 1
#define EV_REL 2
#define EV_ABS 3
#define EV_LED 17
#define SYN_REPORT 0
#define SYN_DROPPED 3
#define BTN_LEFT 272
#define BTN_TOUCH 330
#define REL_WHEEL 8
#define HID_WHEEL 0x38

/* Linux evdev numeric codes to existing MINIX USB HID usages.
 * Only recognized, advertised keys are forwarded. */
static const uint16_t keymap[256]={
	[1]=INPUT_KEY_ESCAPE,[2]=INPUT_KEY_1,[3]=INPUT_KEY_2,
	[4]=INPUT_KEY_3,[5]=INPUT_KEY_4,[6]=INPUT_KEY_5,[7]=INPUT_KEY_6,
	[8]=INPUT_KEY_7,[9]=INPUT_KEY_8,[10]=INPUT_KEY_9,[11]=INPUT_KEY_0,
	[12]=INPUT_KEY_DASH,[13]=INPUT_KEY_EQUAL,[14]=INPUT_KEY_BACKSPACE,
	[15]=INPUT_KEY_TAB,[16]=INPUT_KEY_Q,[17]=INPUT_KEY_W,[18]=INPUT_KEY_E,
	[19]=INPUT_KEY_R,[20]=INPUT_KEY_T,[21]=INPUT_KEY_Y,[22]=INPUT_KEY_U,
	[23]=INPUT_KEY_I,[24]=INPUT_KEY_O,[25]=INPUT_KEY_P,
	[26]=INPUT_KEY_OPEN_BRACKET,[27]=INPUT_KEY_CLOSE_BRACKET,[28]=INPUT_KEY_ENTER,
	[29]=INPUT_KEY_LEFT_CTRL,[30]=INPUT_KEY_A,[31]=INPUT_KEY_S,[32]=INPUT_KEY_D,
	[33]=INPUT_KEY_F,[34]=INPUT_KEY_G,[35]=INPUT_KEY_H,[36]=INPUT_KEY_J,
	[37]=INPUT_KEY_K,[38]=INPUT_KEY_L,[39]=INPUT_KEY_SEMICOLON,
	[40]=INPUT_KEY_APOSTROPH,[41]=INPUT_KEY_GRAVE_ACCENT,[42]=INPUT_KEY_LEFT_SHIFT,
	[43]=INPUT_KEY_BACKSLASH,[44]=INPUT_KEY_Z,[45]=INPUT_KEY_X,[46]=INPUT_KEY_C,
	[47]=INPUT_KEY_V,[48]=INPUT_KEY_B,[49]=INPUT_KEY_N,[50]=INPUT_KEY_M,
	[51]=INPUT_KEY_COMMA,[52]=INPUT_KEY_PERIOD,[53]=INPUT_KEY_SLASH,
	[54]=INPUT_KEY_RIGHT_SHIFT,[55]=INPUT_KEY_KP_STAR,[56]=INPUT_KEY_LEFT_ALT,
	[57]=INPUT_KEY_SPACEBAR,[58]=INPUT_KEY_CAPS_LOCK,[59]=INPUT_KEY_F1,
	[60]=INPUT_KEY_F2,[61]=INPUT_KEY_F3,[62]=INPUT_KEY_F4,[63]=INPUT_KEY_F5,
	[64]=INPUT_KEY_F6,[65]=INPUT_KEY_F7,[66]=INPUT_KEY_F8,[67]=INPUT_KEY_F9,
	[68]=INPUT_KEY_F10,[69]=INPUT_KEY_NUM_LOCK,[70]=INPUT_KEY_SCROLL_LOCK,
	[71]=INPUT_KEY_KP_7,[72]=INPUT_KEY_KP_8,[73]=INPUT_KEY_KP_9,
	[74]=INPUT_KEY_KP_DASH,[75]=INPUT_KEY_KP_4,[76]=INPUT_KEY_KP_5,
	[77]=INPUT_KEY_KP_6,[78]=INPUT_KEY_KP_PLUS,[79]=INPUT_KEY_KP_1,
	[80]=INPUT_KEY_KP_2,[81]=INPUT_KEY_KP_3,[82]=INPUT_KEY_KP_0,
	[83]=INPUT_KEY_KP_PERIOD,[86]=INPUT_KEY_EUROPE_2,[87]=INPUT_KEY_F11,
	[88]=INPUT_KEY_F12,[96]=INPUT_KEY_KP_ENTER,[97]=INPUT_KEY_RIGHT_CTRL,
	[98]=INPUT_KEY_KP_SLASH,[99]=INPUT_KEY_PRINT_SCREEN,[100]=INPUT_KEY_RIGHT_ALT,
	[102]=INPUT_KEY_HOME,[103]=INPUT_KEY_UP_ARROW,[104]=INPUT_KEY_PAGE_UP,
	[105]=INPUT_KEY_LEFT_ARROW,[106]=INPUT_KEY_RIGHT_ARROW,[107]=INPUT_KEY_END,
	[108]=INPUT_KEY_DOWN_ARROW,[109]=INPUT_KEY_PAGE_DOWN,[110]=INPUT_KEY_INSERT,
	[111]=INPUT_KEY_DELETE,[117]=INPUT_KEY_KP_EQUAL,[119]=INPUT_KEY_PAUSE,
	[125]=INPUT_KEY_LEFT_GUI,[126]=INPUT_KEY_RIGHT_GUI,[127]=INPUT_KEY_APPLICATION,
	[183]=INPUT_KEY_F13,[184]=INPUT_KEY_F14,[185]=INPUT_KEY_F15,[186]=INPUT_KEY_F16,
	[187]=INPUT_KEY_F17,[188]=INPUT_KEY_F18,[189]=INPUT_KEY_F19,[190]=INPUT_KEY_F20,
	[191]=INPUT_KEY_F21,[192]=INPUT_KEY_F22,[193]=INPUT_KEY_F23,[194]=INPUT_KEY_F24
};
struct slot {int pending;};
static struct slot slots[SLOTS],led_cookie;
static struct virtio_device *device;
static uint8_t *dma;
static phys_bytes dma_phys;
static int queues,dropped;
static unsigned types,active;
static struct virtio_input_bitmap keys,rel,absbits,leds;
static struct virtio_input_axis axis[2];
static uint8_t pressed[256],buttons[8];
static unsigned abs_valid[2];
static clock_t alarm_ticks;

static uint16_t get16(const uint8_t *p) {return (uint16_t)p[0]|(uint16_t)p[1]<<8;}
static uint32_t get32(const uint8_t *p) {return (uint32_t)get16(p)|(uint32_t)get16(p+2)<<16;}
static void put16(uint8_t *p,uint16_t v) {p[0]=(uint8_t)v;p[1]=(uint8_t)(v>>8);}
static void put32(uint8_t *p,uint32_t v) {put16(p,(uint16_t)v);put16(p+2,(uint16_t)(v>>16));}
static int32_t signed32(const uint8_t *p)
{
	uint32_t n=get32(p);
	return n<=INT32_MAX?(int32_t)n:(int32_t)(-(int64_t)(UINT32_MAX-n)-1);
}
static void release_all(void)
{
	for(unsigned i=0;i<sizeof(pressed);i++)if(pressed[i]) {
		inputdriver_send_event(0,INPUT_PAGE_KEY,keymap[i],INPUT_RELEASE,0);
		pressed[i]=0;
	}
	for(unsigned i=0;i<sizeof(buttons);i++)if(buttons[i]) {
		inputdriver_send_event(1,INPUT_PAGE_BUTTON,i+1,INPUT_RELEASE,0);
		buttons[i]=0;
	}
}
/* Metadata is specific to the currently negotiated device.  Do not
 * carry an old keyboard, axis, or SYN_DROPPED state across a restart. */
static void clear_capabilities(void)
{
	types=0;dropped=0;
	memset(&keys,0,sizeof(keys));
	memset(&rel,0,sizeof(rel));
	memset(&absbits,0,sizeof(absbits));
	memset(&leds,0,sizeof(leds));
	memset(axis,0,sizeof(axis));
	memset(abs_valid,0,sizeof(abs_valid));
}
static void stop_device(void)
{
	if(device) {
		if(queues)virtio_free_queues(device);
		virtio_free_device(device);device=NULL;
	}
	queues=0;
	if(dma){free_contig(dma,DMA_BYTES);dma=NULL;}
	memset(slots,0,sizeof(slots));active=0;
	(void)sys_setalarm(0,0);
	release_all();
	clear_capabilities();
}
static void fault(void)
{
	printf("virtio_input: malformed completion or queue error; reset\n");
	stop_device();
	inputdriver_terminate();
}
/* Select before reading, verify both snapshots including selector/subselect.
 * Configuration is consumed only during initialization. */
static int config(uint8_t select,uint8_t sub,uint8_t *p)
{
	uint8_t check[VIRTIO_INPUT_CONFIG_BYTES];
	virtio_swrite8(device,0,select);virtio_swrite8(device,1,sub);
	for(unsigned i=0;i<VIRTIO_INPUT_CONFIG_BYTES;i++)p[i]=virtio_sread8(device,i);
	for(unsigned i=0;i<VIRTIO_INPUT_CONFIG_BYTES;i++)check[i]=virtio_sread8(device,i);
	return !memcmp(p,check,sizeof(check)) && p[0]==select && p[1]==sub?OK:EIO;
}
static int bitmap(uint8_t type,struct virtio_input_bitmap *b)
{
	uint8_t p[VIRTIO_INPUT_CONFIG_BYTES];int r;
	if((r=config(VIRTIO_INPUT_BITS_SELECT,type,p))!=OK)return r;
	return virtio_input_bitmap_decode(p,sizeof(p),VIRTIO_INPUT_BITS_SELECT,type,b);
}
static int capabilities(void)
{
	uint8_t p[VIRTIO_INPUT_CONFIG_BYTES];int r;
	clear_capabilities();
	if((r=bitmap(EV_KEY,&keys))!=OK || (r=bitmap(EV_REL,&rel))!=OK ||
	   (r=bitmap(EV_ABS,&absbits))!=OK || (r=bitmap(EV_LED,&leds))!=OK)return r;
	for(unsigned i=0;i<sizeof(keymap)/sizeof(keymap[0]);i++)
		if(keymap[i] && virtio_input_bitmap_has(&keys,i))types|=INPUT_DEV_KBD;
	for(unsigned i=0;i<2;i++) {
		if(virtio_input_bitmap_has(&rel,i))types|=INPUT_DEV_MOUSE;
		if(virtio_input_bitmap_has(&absbits,i)) {
			if((r=config(VIRTIO_INPUT_ABS_SELECT,i,p))!=OK)return r;
			if((r=virtio_input_axis_decode(p,sizeof(p),i,&axis[i]))!=OK)
				return r;
			if(axis[i].minimum==axis[i].maximum)return ENOTSUP;
			abs_valid[i]=1;types|=INPUT_DEV_MOUSE;
		}
	}
	if(virtio_input_bitmap_has(&rel,REL_WHEEL))types|=INPUT_DEV_MOUSE;
	for(unsigned i=0;i<sizeof(buttons);i++)
		if(virtio_input_bitmap_has(&keys,BTN_LEFT+i))types|=INPUT_DEV_MOUSE;
	if(virtio_input_bitmap_has(&keys,BTN_TOUCH))types|=INPUT_DEV_MOUSE;
	return types?OK:ENOTSUP;
}
static void dispatch(const uint8_t *p)
{
	unsigned type=get16(p),code=get16(p+2);
	int32_t value=signed32(p+4);uint32_t coord;
	if(type==EV_SYN) {
		if(code==SYN_DROPPED){release_all();dropped=1;}
		else if(code==SYN_REPORT)dropped=0;
		return;
	}
	if(dropped)return;
	switch(type) {
	case EV_KEY:
		if(!virtio_input_bitmap_has(&keys,code) || value<0 || value>2)return;
		if(code<sizeof(keymap)/sizeof(keymap[0]) && keymap[code]) {
			/* Repeat is delivered as another press of an already held key. */
			if(value==2 && !pressed[code])return;
			if(value!=2 && pressed[code]==(value!=0))return;
			pressed[code]=value!=0;
			inputdriver_send_event(0,INPUT_PAGE_KEY,keymap[code],value?INPUT_PRESS:INPUT_RELEASE,0);
		} else if((code>=BTN_LEFT && code<BTN_LEFT+sizeof(buttons)) ||
		    (code==BTN_TOUCH && !virtio_input_bitmap_has(&keys,BTN_LEFT))) {
			unsigned index=code==BTN_TOUCH?0:code-BTN_LEFT;
			if(value>1 || buttons[index]==(value!=0))return;
			buttons[index]=value!=0;
			inputdriver_send_event(1,INPUT_PAGE_BUTTON,index+1,value,0);
		}
		break;
	case EV_REL:
		if(virtio_input_bitmap_has(&rel,code) && (code<2 || code==REL_WHEEL) && value)
			inputdriver_send_event(1,INPUT_PAGE_GD,code==REL_WHEEL?HID_WHEEL:INPUT_GD_X+code,value,INPUT_FLAG_REL);
		break;
	case EV_ABS:
		if(code<2 && abs_valid[code] &&
		    virtio_input_axis_project(&axis[code],value,ABS_EXTENT,&coord)==OK)
			inputdriver_send_event(1,INPUT_PAGE_GD,INPUT_GD_X+code,(int)coord,INPUT_FLAG_ABS);
		break;
	default:break;
	}
}
static int post_slot(unsigned i)
{
	struct vumap_phys v={(dma_phys+i*EVENT_BYTES)|1,EVENT_BYTES};
	int r;
	memset(dma+i*EVENT_BYTES,0,EVENT_BYTES);
	r=virtio_to_queue(device,EVENT_QUEUE,&v,1,&slots[i]);
	if(r==OK)slots[i].pending=1;
	return r;
}
static void drain(void)
{
	void *cookie;size_t len;unsigned i;
	if(!device)return;
	/* Bounded work per notification. Polling also recovers a coalesced IRQ. */
	for(unsigned k=0;k<active;k++) {
		if(virtio_from_queue(device,EVENT_QUEUE,&cookie,&len)!=OK)break;
		for(i=0;i<active && cookie!=&slots[i];i++){}
		if(i==active || !slots[i].pending || len!=EVENT_BYTES){fault();return;}
		slots[i].pending=0;
		dispatch(dma+i*EVENT_BYTES);
		if(post_slot(i)!=OK){fault();return;}
	}
}
static void intr(unsigned UNUSED(mask))
{
	if(!device)return;
	(void)virtio_had_irq(device);drain();
	if(device)virtio_irq_enable(device);
}
static void alarm_cb(clock_t UNUSED(stamp))
{
	if(!device)return;
	drain();
	if(device && sys_setalarm(alarm_ticks,0)!=OK)fault();
}
static int send_led(unsigned code,unsigned value)
{
	uint8_t *p=dma+SLOTS*EVENT_BYTES;
	struct vumap_phys v={dma_phys+SLOTS*EVENT_BYTES,EVENT_BYTES};
	void *cookie;size_t len;
	put16(p,EV_LED);put16(p+2,code);put32(p+4,value);
	if(virtio_to_queue(device,STATUS_QUEUE,&v,1,&led_cookie)!=OK)return EIO;
	for(unsigned i=0;i<LED_WAIT;i++) {
		if(virtio_from_queue(device,STATUS_QUEUE,&cookie,&len)==OK)
			return cookie==&led_cookie && !len?OK:EIO;
		micro_delay(1000);
	}
	return ETIMEDOUT;
}
static void setleds(unsigned mask)
{
	/* Linux LED_NUML/CAPSL/SCROLLL codes are 0,1,2. */
	if(!device || !(types&INPUT_DEV_KBD))return;
	for(unsigned i=0;i<3;i++)if(virtio_input_bitmap_has(&leds,i)) {
		if(send_led(i,!!(mask&(1U<<(INPUT_LED_NUMLOCK+i))))!=OK){fault();return;}
	}
	(void)virtio_had_irq(device);drain();
	if(device)virtio_irq_enable(device);
}
static struct inputdriver table={.idr_leds=setleds,.idr_intr=intr,.idr_alarm=alarm_cb};
static int init(int UNUSED(type),sef_init_info_t *UNUSED(info))
{
	long instance=0;int r;
	env_parse("instance","d",0,&instance,0,255);
	device=virtio_setup_device(DEVICE_ID,"virtio_input",NULL,0,1,(int)instance);
	if(!device)return ENODEV;
	if(!virtio_is_modern(device)){r=ENOTSUP;goto fail;}
	if((r=capabilities())!=OK)goto fail;
	if((r=virtio_alloc_queues(device,2))!=OK)goto fail;
	queues=1;
	dma=alloc_contig(DMA_BYTES,AC_ALIGN4K,&dma_phys);
	if(!dma){r=ENOMEM;goto fail;}
	if(dma_phys&1){r=EINVAL;goto fail;}
	virtio_device_ready(device);
	for(unsigned i=0;i<SLOTS;i++) {
		r=post_slot(i);
		if(r==EAGAIN)break;
		if(r!=OK)goto fail;
		active++;
	}
	if(!active){r=ENOSPC;goto fail;}
	alarm_ticks=MAX(1,sys_hz()/10);
	if((r=sys_setalarm(alarm_ticks,0))!=OK)goto fail;
	virtio_irq_enable(device);
	inputdriver_announce(types);
	printf("virtio_input: instance %ld ready, types %#x, %u event slots\n",instance,types,active);
	return OK;
fail:
	stop_device();return r;
}
static void signal_cb(int signo)
{
	if(signo==SIGTERM){stop_device();inputdriver_terminate();}
}
int main(int argc,char **argv)
{
	env_setargs(argc,argv);
	sef_setcb_init_fresh(init);
	sef_setcb_init_restart(init);
	sef_setcb_signal_handler(signal_cb);
	sef_startup();
	inputdriver_task(&table);
	stop_device();
	return OK;
}
