#ifndef VIRTIO_9P_FIXTURE_H
#define VIRTIO_9P_FIXTURE_H
#include "virtio-rng-fixture/host.h"
#include <limits.h>
#include <sys/stat.h>
#include <sys/statvfs.h>
/* MINIX-specific flag absent from the host statvfs ABI. */
#ifndef ST_NOTRUNC
#define ST_NOTRUNC 0x40000000UL
#endif
#include <dirent.h>
#define MIN(a,b) ((a)<(b)?(a):(b))
#define REQ_RDONLY 001
#define REQ_ISROOT 002
#define RES_64BIT 004
struct virtio_feature { const char *name; int bit, host, guest; };
int virtio_guest_supports(struct virtio_device *, int);
uint16_t virtio_sread16(struct virtio_device *, int);
uint8_t virtio_sread8(struct virtio_device *, int);
void micro_delay(unsigned);
#include "../minix/include/minix/fsdriver.h"
#endif
