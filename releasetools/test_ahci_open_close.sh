#!/bin/sh
# Ordinary open/close result and lifecycle checks using the production callbacks.
# No live PCI, DMA, grants, or device access.
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
src="$root/minix/drivers/storage/ahci"
for name in ahci_open ahci_close; do
    awk -v name="$name" '$0 ~ "^static int " name "\\(.*\\)$" {on=1} on {print} on && /^}/ {exit}' \
        "$src/ahci.c" > "$work/$name.inc"
    test -s "$work/$name.inc"
done
cat > "$work/test.c" <<'C'
#include <assert.h>
#include <stdint.h>
#include <string.h>
#include <stdio.h>
#include "ahci_bounds.h"
#define OK 0
#define ENXIO (-6)
#define EACCES (-13)
#define EINVAL (-22)
#define EIO (-5)
#define FLAG_BUSY 1
#define FLAG_READONLY 2
#define FLAG_BARRIER 4
#define FLAG_ATAPI 8
#define FLAG_HAS_FLUSH 16
#define STATE_GOOD_DEV 2
#define STATE_NO_PORT 0
#define BDEV_W_BIT 2
#define DEV_PER_DRIVE 5
#define P_PRIMARY 1
#define MAX_TRANSFER (1U<<22)
#define dprintf(...) ((void)0)
typedef int devminor_t;
struct device { uint64_t dv_base, dv_size; };
struct port_state {
    unsigned flags, state, sector_size, queue_depth;
    int device, open_count, final_flush_pending;
    uint64_t lba_count;
    struct { int tid; } cmd_info[1];
    struct device part[5], subpart[16];
};
static struct port_state port_state[2];
static struct { int nr_ports; } hba_state = {2};
static int ahci_exiting, ahci_shutdown_started, ahci_dtab;
static int worker_count, flushes, flush_result, stops, stop_result, terminated;
static int partitions, partition_present, medium_result;
static struct port_state *ahci_get_port(devminor_t m) { (void)m; return &port_state[0]; }
static struct device *ahci_part(devminor_t m) { return &port_state[0].part[m]; }
static int blockdriver_mt_get_tid(void) { return 7; }
static void blockdriver_mt_set_workers(int dev, unsigned count) { assert(dev==0); worker_count=(int)count; }
static void port_wait(struct port_state *p) { p->flags &= ~FLAG_BUSY; }
static int atapi_check_medium(struct port_state *p, int command) { (void)p;(void)command;return medium_result; }
static void partition(int *tab,int dev,int type,int atapi) {
    (void)tab; (void)dev; (void)type; (void)atapi;
    partitions++;
    if (partition_present) {
        port_state[0].part[1].dv_base=512;
        port_state[0].part[1].dv_size=1024;
    }
}
static int gen_flush_wcache(struct port_state *p) { assert(p==port_state); flushes++; return flush_result; }
static int ahci_stop(void) { stops++; return stop_result; }
static void blockdriver_mt_terminate(void) { terminated++; }
#include "ahci_open.inc"
#include "ahci_close.inc"
static void reset(void) {
    memset(port_state,0,sizeof(port_state));
    port_state[0].state=STATE_GOOD_DEV;
    port_state[0].sector_size=512; port_state[0].lba_count=1000;
    port_state[0].queue_depth=4; port_state[0].flags=FLAG_HAS_FLUSH;
    worker_count=flushes=flush_result=stops=stop_result=terminated=partitions=0;
    ahci_exiting=ahci_shutdown_started=medium_result=partition_present=0;
}
int main(void) {
    struct port_state *p=port_state;
    reset();
    assert(ahci_open(1,0)==ENXIO && p->open_count==0 && worker_count==0);
    partition_present=1;
    assert(ahci_open(1,0)==OK && p->open_count==1 && worker_count==4);
    assert(partitions==2);
    assert(ahci_open(0,0)==OK && p->open_count==2 && partitions==2);
    assert(ahci_close(0)==OK && p->open_count==1 && flushes==0);
    assert(ahci_close(1)==OK && p->open_count==0 && flushes==1 && worker_count==1);
    assert(ahci_close(1)==EINVAL);
    reset(); p->flags|=FLAG_READONLY; assert(ahci_open(0,BDEV_W_BIT)==EACCES);
    reset(); p->flags=FLAG_ATAPI; assert(ahci_open(0,0)==OK);
    assert(ahci_close(0)==OK && flushes==0);
    reset(); assert(ahci_open(0,0)==OK); flush_result=EIO;
    assert(ahci_close(0)==EIO && p->open_count==1 && worker_count==4);
    assert(p->final_flush_pending && ahci_open(0,0)==EIO);
    p->flags |= FLAG_BARRIER;
    assert(ahci_close(0)==EIO && p->open_count==1 && flushes==1);
    p->flags &= ~FLAG_BARRIER;
    flush_result=OK;
    assert(ahci_close(0)==OK && p->open_count==0 && worker_count==1 && flushes==2);
    assert(!p->final_flush_pending);
    reset(); assert(ahci_open(0,0)==OK); ahci_exiting=1; flush_result=EIO;
    assert(ahci_close(0)==EIO && p->open_count==1 && !stops && !terminated);
    flush_result=OK;
    assert(ahci_close(0)==OK && p->open_count==0 && stops==1 && terminated==1);
    reset(); assert(ahci_open(0,0)==OK); ahci_exiting=1; stop_result=EIO;
    assert(ahci_close(0)==EIO && p->open_count==1 && worker_count==4 && stops==1 && terminated==0);
    stop_result=OK;
    assert(ahci_close(0)==OK && p->open_count==0 && stops==2 && terminated==1);
    reset(); assert(ahci_open(0,0)==OK); ahci_exiting=1;
    assert(ahci_open(0,0)==ENXIO);
    port_state[1].open_count=1;
    assert(ahci_close(0)==OK && p->open_count==0 && !stops && !terminated);
    puts("AHCI partition opening, final flush and ordinary shutdown checks passed");
    return 0;
}
C
${CC:-cc} -std=c99 -O1 -Wall -Wextra -Werror -Wno-unused-parameter \
    -fsanitize=undefined -fno-sanitize-recover=all -I"$src" -I"$work" "$work/test.c" -o "$work/test"
"$work/test"
