/* Exact production service routines, with fake port I/O and IDENTIFY data. */
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <errno.h>
#include "ata_taskfile.h"
#include "ata-registers.inc"
typedef uint64_t u64_t;
typedef uint16_t u16_t;
#define OK 0
#define ERR (-1)
#define SELF 0
#define SECTOR_SIZE 512
#define panic(...) do { fprintf(stderr, __VA_ARGS__); abort(); } while (0)
typedef struct { unsigned port, value; } pvb_pair_t;
#define pv_set(p,a,b) do { (p).port=(a); (p).value=(b); } while (0)
struct wini { unsigned state, ldhpref, lba48, dma, cylinders, heads, sectors, base_cmd, base_ctl, w_status; struct { uint64_t dv_size; } part[1]; };
static struct wini device;
static struct wini *w_wn=&device;
static uint8_t tmp_buf[512], identity[512];
static int wakeup_ticks=100, w_identify_wakeup_ticks=10, w_testing, w_command, dma_poisoned;
static unsigned count_simple, count_dma, count_legacy, count_ports, selected, count_alarm, count_ident;
static pvb_pair_t ports[12];
static struct command legacy;
static unsigned simple_commands[8];
enum identify_result { ID_ABSENT = -1, ID_REJECTED, ID_READY };
static enum identify_result id_first=ID_READY;
static enum identify_result w_identify_data(void) { return count_ident++ ? ID_READY : id_first; }
static int com_simple(struct command *c) { assert(count_simple<8); simple_commands[count_simple++]=c->command; return OK; }
static int sys_insw(unsigned p,int e,void *buf,unsigned n) { assert(p==device.base_cmd && e==SELF && n==512); memcpy(buf,identity,n); return OK; }
static void check_dma(struct wini *w) { count_dma++; w->dma=1; }
static int w_reset(void) { return OK; }
static const char *w_name(void) { return "fixture"; }
static int com_out(struct command *c) { count_legacy++; legacy=*c; return OK; }
static int w_waitfor(unsigned a,unsigned b) { assert(a==STATUS_BSY && b==0); return 1; }
static int sys_outb(unsigned p,unsigned v) { assert(p==device.base_cmd+REG_LDH); selected=v; return OK; }
static void sys_setalarm(int t,int a) { assert(t==wakeup_ticks && !a); count_alarm++; }
static int sys_voutb(pvb_pair_t *p,unsigned n) { assert(n<=12); count_ports=n; memcpy(ports,p,n*sizeof(*p)); return OK; }
#include "ata-specify.inc"
#include "ata-identify.inc"
#include "ata-ext.inc"
#include "ata-transfer.inc"
static void put(unsigned word,uint64_t value,unsigned n) { unsigned i; for(i=0;i<2*n;i++) identity[word*2+i]=(uint8_t)(value>>(8*i)); }
static void reset(void) {
	memset(&device,0,sizeof(device)); memset(identity,0,sizeof(identity));
	device.ldhpref=0xa0; device.base_cmd=0x1f0; device.base_ctl=0x3f6;
	count_simple=count_dma=count_legacy=count_ports=selected=count_alarm=count_ident=0;
	id_first=ID_READY; w_testing=0; wakeup_ticks=100;
}
int main(void) {
	unsigned i;
	const unsigned offsets[12]={0,1,2,3,4,5,1,2,3,4,5,7};
	const unsigned values[12]={0,0,1,0x56,0x34,0x12,0,0,0xbc,0x9a,0x78,0x25};
	reset(); put(0,0x40,1); put(49,0x200,1); put(83,0x4400,1); put(106,0x6003,1); put(100,ATA_TF_LBA48_COUNT,4);
	assert(w_identify()==OK && device.part[0].dv_size==ATA_TF_LBA48_COUNT*512);
	assert(device.lba48 && device.ldhpref==0xe0 && count_simple==1 && simple_commands[0]==ATA_IDENTIFY && count_dma==1);
	assert(!w_testing && wakeup_ticks==100 && (device.state&(SMART|IDENTIFIED|INITIALIZED))==(SMART|IDENTIFIED|INITIALIZED));
	assert(do_transfer(&device,256,UINT64_C(0x123456789abc),0,1)==OK);
	assert(count_ports==12 && selected==0xe0 && count_alarm==1 && w_command==0x25);
	for(i=0;i<12;i++) assert(ports[i].port==(i?device.base_cmd:device.base_ctl)+offsets[i] && ports[i].value==values[i]);
	count_ports=count_alarm=selected=0;
	assert(do_transfer(&device,2,ATA_TF_LBA48_COUNT-1,0,0)==EIO && !count_ports && !count_alarm && !selected);
	assert(do_transfer(&device,1,1,1,0)==OK && count_legacy==1 && legacy.command==0x30);
	device.lba48=0; device.part[0].dv_size=ATA_TF_LBA28_COUNT*512;
	assert(do_transfer(&device,2,ATA_TF_LBA28_COUNT-1,0,0)==EIO && count_legacy==1 && !count_ports);
	reset(); put(0,0x40,1); put(49,0x200,1); put(83,0x4400,1); put(106,0x5000,1); put(117,2048,2); put(100,ATA_TF_LBA48_COUNT,4);
	assert(w_identify()==ERR && !count_dma && device.part[0].dv_size==0 && !device.state && !w_testing && wakeup_ticks==100);
	reset(); put(0,0x40,1); put(1,100,1); put(3,4,1); put(6,17,1);
	assert(w_identify()==OK && device.part[0].dv_size==6800*512 && count_simple==2 && simple_commands[1]==CMD_SPECIFY);
	reset(); id_first=ID_REJECTED;
	assert(w_identify()==OK && (device.state&ATAPI) && count_simple==2 && simple_commands[1]==ATAPI_IDENTIFY && count_dma==1);
	reset(); id_first=ID_ABSENT;
	assert(w_identify()==ERR && count_simple==1 && !count_dma && !w_testing);
	puts("ATA production service: exact IDENTIFY, CHS/ATAPI and high/low I/O sequence passed"); return 0;
}
