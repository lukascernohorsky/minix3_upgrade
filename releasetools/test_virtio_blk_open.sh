#!/bin/sh
# Actual partition lookup/open functions, inert in-memory geometry only.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
cat > "$work/open.c" <<'C'
#include "host.h"
#include "virtio_blk.h"
#include <assert.h>
#define VIRTIO_BLK_BLOCK_SIZE 512
#define VIRTIO_BLK_NUM_THREADS 4
static struct virtio_device *blk_dev;
static struct virtio_blk_config blk_config;
static struct device part[DEV_PER_DRIVE], subpart[SUB_PER_DRIVE];
static int open_count, scans, workers=1, expansions, readonly, present=1;
static struct device *virtio_blk_part(devminor_t);
static struct blockdriver virtio_blk_dtab={.bdr_part=virtio_blk_part};
int virtio_guest_supports(struct virtio_device *dev,int feature) {
    assert(!dev && feature==VIRTIO_BLK_F_RO);return readonly;
}
void partition(struct blockdriver *d,int device,int style,int atapi) {
    assert(d==&virtio_blk_dtab && device==0 && style==P_PRIMARY && !atapi);
    assert(workers==1 && open_count==0 && d->bdr_part(0)->dv_size==4096);
    ++scans;
    if(present){part[1].dv_base=512;part[1].dv_size=2048;
        subpart[0].dv_base=512;subpart[0].dv_size=512;}
}
void blockdriver_mt_set_workers(device_id_t id,unsigned int count) {
    assert(!id && count==VIRTIO_BLK_NUM_THREADS && workers==1);
    workers=count;++expansions;
}
C
source=minix/drivers/storage/virtio_blk/virtio_blk.c
awk '/^virtio_blk_part\(/{print "static struct device *";p=1} p{print} p&&/^}$/{found=1;exit} END{if(!found)exit 1}' "$source" >> "$work/open.c"
awk '/^virtio_blk_open\(/{print "static int";p=1} p{print} p&&/^}$/{found=1;exit} END{if(!found)exit 1}' "$source" >> "$work/open.c"
cat >> "$work/open.c" <<'C'
int main(void) {
    blk_config.capacity=8;
    assert(virtio_blk_open(DEV_PER_DRIVE,0)==ENXIO && scans==0);
    assert(virtio_blk_open(MINOR_d0p0s0+SUB_PER_DRIVE,0)==ENXIO && scans==0);
    readonly=1;
    assert(virtio_blk_open(0,BDEV_W_BIT)==EACCES && scans==0 && expansions==0 && !open_count);
    readonly=0;
    assert(virtio_blk_open(2,0)==ENXIO && scans==1 && expansions==0 && !open_count && workers==1);
    assert(virtio_blk_open(MINOR_d0p0s0+1,0)==ENXIO && scans==2 && expansions==0 && !open_count);
    assert(virtio_blk_open(0,0)==OK && scans==3 && expansions==1 && open_count==1 && workers==4);
    assert(virtio_blk_open(1,0)==OK && open_count==2);
    assert(virtio_blk_open(MINOR_d0p0s0,0)==OK && open_count==3);
    assert(virtio_blk_open(2,0)==ENXIO && open_count==3);
    assert(virtio_blk_open(MINOR_d0p0s0+1,0)==ENXIO && open_count==3);
    readonly=1;assert(virtio_blk_open(1,BDEV_W_BIT)==EACCES && open_count==3);
    assert(scans==3 && expansions==1);
    /* Simulate a fully closed drive and an ordinary changed table. */
    open_count=0;workers=1;present=0;readonly=0;
    assert(virtio_blk_open(1,0)==ENXIO && scans==4 && expansions==1 && !open_count);
    assert(virtio_blk_open(MINOR_d0p0s0,0)==ENXIO && scans==5 && expansions==1 && !open_count);
    assert(virtio_blk_open(0,BDEV_W_BIT)==OK && scans==6 && expansions==2 && open_count==1);
    puts("PASS: actual VirtIO block open, absent primary/subpart refusal, no phantom open/worker, reopen and read-only");
}
C
san=
case ${VIRTIO_BLK_UBSAN:-0} in 0);; 1) san='-fsanitize=undefined -fno-sanitize-recover=all';; *) exit 2;; esac
${CC:-cc} -std=c17 -Wall -Wextra -Werror $san -Ireleasetools/virtio-blk-fixture \
    -Iminix/drivers/storage/virtio_blk "$work/open.c" -o "$work/open"
"$work/open"
