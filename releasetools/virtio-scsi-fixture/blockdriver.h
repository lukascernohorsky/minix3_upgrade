#ifndef SCSI_FIXTURE_BLOCK_H
#define SCSI_FIXTURE_BLOCK_H
#include "virtio-rng-fixture/host.h"
#include <limits.h>
#define MIN(a,b) ((a)<(b)?(a):(b))
#define SELF (-4)
#define BDEV_FORCEWRITE 1
#define BLOCKDRIVER_TYPE_DISK 1
#define P_PRIMARY 1
#define DEV_PER_DRIVE 5
#define SUB_PER_DRIVE 16
#define MINOR_d0p0s0 128
#define NR_IOREQS 64
#define DIOCFLUSH 1
#define DIOCOPENCT 2
typedef unsigned devminor_t;
typedef uint64_t u64_t;
typedef struct { vir_bytes iov_addr, iov_size; } iovec_t;
struct device { u64_t dv_base, dv_size; };
struct blockdriver {
	int bdr_type;
	int (*bdr_open)(devminor_t,int);
	int (*bdr_close)(devminor_t);
	ssize_t (*bdr_transfer)(devminor_t,int,u64_t,endpoint_t,iovec_t *,unsigned,int);
	int (*bdr_ioctl)(devminor_t,unsigned long,endpoint_t,cp_grant_id_t,endpoint_t);
	struct device *(*bdr_part)(devminor_t);
	void (*bdr_intr)(unsigned);
};
void blockdriver_announce(int);
void blockdriver_terminate(void);
void blockdriver_task(struct blockdriver *);
void partition(struct blockdriver *,int,int,int);
int sys_safecopyto(endpoint_t,cp_grant_id_t,size_t,vir_bytes,size_t);
uint32_t virtio_sread32(struct virtio_device *,int);
uint16_t virtio_sread16(struct virtio_device *,int);
void micro_delay(unsigned);
void env_parse(const char *,const char *,int,long *,long,long);
void env_setargs(int,char **);
#endif
