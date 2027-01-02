#ifndef VIRTIO_GPU_FIXTURE_H
#define VIRTIO_GPU_FIXTURE_H
#include "virtio-rng-fixture/host.h"
#include <limits.h>
#include <time.h>
#define MIN(a,b) ((a)<(b)?(a):(b))
typedef unsigned devminor_t;
typedef uint64_t u64_t;
typedef uint16_t u16_t;
int sys_safecopyto(endpoint_t,cp_grant_id_t,size_t,vir_bytes,size_t);
uint32_t virtio_sread32(struct virtio_device *,int);
void virtio_swrite32(struct virtio_device *,int,uint32_t);
void micro_delay(unsigned);
#endif
