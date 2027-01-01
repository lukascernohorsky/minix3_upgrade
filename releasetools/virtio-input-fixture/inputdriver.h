#ifndef VIRTIO_INPUT_FIXTURE_H
#define VIRTIO_INPUT_FIXTURE_H
#include "virtio-rng-fixture/host.h"
#include <limits.h>
#include <time.h>
#define MAX(a,b) ((a)>(b)?(a):(b))
#define _SYSTEM
#include "../minix/include/minix/input.h"
#undef _SYSTEM
struct inputdriver {
	void (*idr_leds)(unsigned);
	void (*idr_intr)(unsigned);
	void (*idr_alarm)(clock_t);
	void (*idr_other)(message *,int);
};
void inputdriver_announce(unsigned);
void inputdriver_send_event(int,unsigned short,unsigned short,int,int);
void inputdriver_terminate(void);
void inputdriver_task(struct inputdriver *);
void env_parse(const char *,const char *,int,long *,long,long);
void env_setargs(int,char **);
int virtio_input_config_query(struct virtio_device *,uint8_t,uint8_t,uint8_t *,size_t);
void micro_delay(unsigned);
#endif
