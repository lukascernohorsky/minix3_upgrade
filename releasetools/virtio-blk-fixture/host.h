/* Host-only test boundary; no production headers or ABI are replaced. */
#ifndef VIRTIO_BLK_FIXTURE_H
#define VIRTIO_BLK_FIXTURE_H
#include <stdint.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <limits.h>
#include <errno.h>
#include <signal.h>
#include <sys/types.h>
typedef unsigned char u8_t;
typedef uint16_t u16_t;
typedef uint32_t u32_t;
typedef uint64_t u64_t;
typedef uintptr_t vir_bytes, phys_bytes;
typedef int endpoint_t, devminor_t, device_id_t, thread_id_t;
typedef int32_t cp_grant_id_t;
typedef struct { cp_grant_id_t iov_grant; vir_bytes iov_size; } iovec_s_t;
typedef iovec_s_t iovec_t;
typedef void sef_init_info_t;
struct vumap_vir { union { vir_bytes vv_addr; cp_grant_id_t vv_grant; }; size_t vv_size; };
struct vumap_phys { phys_bytes vp_addr; size_t vp_size; };
struct device { u64_t dv_base, dv_size; };
struct part_geom { unsigned cylinders, heads, sectors; };
struct blockdriver {
 int bdr_type;
 int (*bdr_open)(devminor_t,int);
 int (*bdr_close)(devminor_t);
 ssize_t (*bdr_transfer)(devminor_t,int,u64_t,endpoint_t,iovec_t *,unsigned,int);
 int (*bdr_ioctl)(devminor_t,unsigned long,endpoint_t,cp_grant_id_t,endpoint_t);
 struct device *(*bdr_part)(devminor_t);
 void (*bdr_geometry)(devminor_t,struct part_geom *);
 void (*bdr_intr)(unsigned);
 int (*bdr_device)(devminor_t,device_id_t *);
};
#define OK 0
#define SELF (-2)
#define NR_IOREQS 64
#define DEV_PER_DRIVE 5
#define SUB_PER_DRIVE 16
#define MINOR_d0p0s0 128
#define BDEV_W_BIT 2
#define BLOCKDRIVER_TYPE_DISK 1
#define P_PRIMARY 0
#define AC_ALIGN4K 1
#define VUA_READ 1
#define VUA_WRITE 2
#define DIOCOPENCT 1
#define DIOCFLUSH 2
#define UNUSED(x) x __attribute__((unused))
struct virtio_device;
struct virtio_feature {const char *name; u8_t bit,host_support,guest_support;};
int sys_vumap(endpoint_t,struct vumap_vir *,int,size_t,int,struct vumap_phys *,int *);
int sys_safecopyto(endpoint_t,cp_grant_id_t,size_t,vir_bytes,size_t);
void panic(const char *,...) __attribute__((noreturn));
void *alloc_contig(size_t,int,phys_bytes *);
void free_contig(void *,size_t);
void partition(struct blockdriver *,int,int,int);
void blockdriver_mt_set_workers(device_id_t,unsigned int);
thread_id_t blockdriver_mt_get_tid(void);
void blockdriver_mt_sleep(void);
void blockdriver_mt_wakeup(thread_id_t);
void blockdriver_mt_terminate(void);
void blockdriver_mt_task(struct blockdriver *);
void blockdriver_mt_support_lu(void);
void blockdriver_announce(int);
void env_parse(const char *,const char *,int,long *,long,long);
void env_setargs(int,char **);
void sef_setcb_init_fresh(int (*)(int,sef_init_info_t *));
void sef_setcb_signal_handler(void (*)(int));
void sef_startup(void);
struct virtio_device *virtio_setup_device(u16_t,const char *,struct virtio_feature *,int,int,int);
int virtio_guest_supports(struct virtio_device *,int);
int virtio_to_queue(struct virtio_device *,int,struct vumap_phys *,size_t,void *);
int virtio_from_queue(struct virtio_device *,int,void **,size_t *);
int virtio_had_irq(struct virtio_device *);
void virtio_irq_enable(struct virtio_device *);
void virtio_device_ready(struct virtio_device *);
void virtio_reset_device(struct virtio_device *);
void virtio_free_queues(struct virtio_device *);
void virtio_free_device(struct virtio_device *);
int virtio_alloc_queues(struct virtio_device *,int);
u8_t virtio_sread8(struct virtio_device *,int);
u16_t virtio_sread16(struct virtio_device *,int);
u32_t virtio_sread32(struct virtio_device *,int);
u64_t virtio_sread64(struct virtio_device *,int);
#endif
