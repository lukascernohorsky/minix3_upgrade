#ifndef RNG_FIXTURE_HOST_H
#define RNG_FIXTURE_HOST_H
#include <assert.h>
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <signal.h>
#include <sys/types.h>
#define UNUSED(x) x __attribute__((unused))
#define OK 0
#define ANY -1
#define HARDWARE -2
#define CLOCK -3
#define SENDREC 3
#define NOTIFY 4
#define IPC_STATUS_CALL(s) ((s)&63)
#define IPC_STATUS_FLAGS_TEST(s,f) (((s)>>16)&(f))
#define IPC_FLG_MSG_FROM_KERNEL 1
#define is_ipc_notify(s) (IPC_STATUS_CALL(s)==NOTIFY)
#define RANDOM_VIRTIO_MIX 0x1B00
#define RANDOM_VIRTIO_MAX 256
#define AC_ALIGN4K 1
#define GRANT_VALID(g) ((g)>=0)
#define CPF_READ 1
#define RANDOM_SOURCES 16
typedef unsigned short rand_t;
typedef uint8_t u8_t;
typedef uint32_t u32_t;
typedef uintptr_t vir_bytes, phys_bytes;
typedef int endpoint_t, cp_grant_id_t, sef_init_info_t;
typedef struct { int m_source, m_type, m1_i1, m1_i2; } message;
struct virtio_device { int unused; };
struct vumap_phys { phys_bytes vp_addr; size_t vp_size; };
struct virtio_device *virtio_setup_device(unsigned, const char *, void *, int, int, int);
int virtio_alloc_queues(struct virtio_device *, int);
void virtio_free_queues(struct virtio_device *);
void virtio_free_device(struct virtio_device *);
void virtio_device_ready(struct virtio_device *);
void virtio_irq_enable(struct virtio_device *);
int virtio_had_irq(struct virtio_device *);
int virtio_is_modern(struct virtio_device *);
int virtio_to_queue(struct virtio_device *, int, struct vumap_phys *, size_t, void *);
int virtio_from_queue(struct virtio_device *, int, void **, size_t *);
void *alloc_contig(size_t, int, phys_bytes *);
void free_contig(void *, size_t);
void *explicit_memset(void *, int, size_t);
int ds_retrieve_label_endpt(const char *, endpoint_t *);
int cpf_grant_direct(endpoint_t, vir_bytes, size_t, int);
int cpf_revoke(int);
int ipc_sendrec(endpoint_t, message *);
int ipc_sendnb(endpoint_t, message *);
int sys_safecopyfrom(endpoint_t, cp_grant_id_t, size_t, vir_bytes, size_t);
int sys_setalarm(unsigned, int);
unsigned sys_hz(void);
void sef_setcb_init_fresh(int (*)(int, sef_init_info_t *));
void sef_setcb_init_restart(int (*)(int, sef_init_info_t *));
void sef_setcb_signal_handler(void (*)(int));
void sef_startup(void);
int sef_receive_status(int, message *, int *);
#define panic(...) abort()
#endif
