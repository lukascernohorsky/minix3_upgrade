#!/bin/sh
# Exercise the driver's actual recovery and shutdown gating without hardware.
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
src="$root/minix/drivers/storage/ahci"
for fn in port_dma_unsafe port_stop port_disconnect port_restart port_disable_fis port_intr ahci_stop; do
    awk -v fn="$fn" '$0 ~ "^static (int|void) " fn "\\(" && $0 !~ /;$/ { on=1 }
        on { print }
        on && /^}/ { exit }' "$src/ahci.c" > "$tmp/$fn.inc"
done
cat > "$tmp/test.c" <<'EOT'
#include <stdint.h>
#include <stdio.h>
#include <assert.h>
#include <stddef.h>
#include <string.h>
#include "ahci_bounds.h"
typedef uint32_t u32_t;
#define OK 0
#define EIO (-5)
#define TRUE 1
#define SELF (-1)
#define PORTREG_DELAY 1
#define FLAG_DMA_UNSAFE 0x2000U
#define FLAG_BARRIER 0x40U
#define FLAG_BUSY 0x10U
#define AHCI_PORT_CMD 0
#define AHCI_PORT_IE 1
#define AHCI_PORT_IS 2
#define AHCI_PORT_TFD 3
#define AHCI_PORT_SERR 4
#define AHCI_PORT_CMD_CR (1U<<15)
#define AHCI_PORT_CMD_FR (1U<<14)
#define AHCI_PORT_CMD_FRE (1U<<4)
#define AHCI_PORT_CMD_ST (1U<<0)
#define AHCI_PORT_IS_RESTART (1U<<29)
#define AHCI_PORT_IS_PRCS (1U<<22)
#define AHCI_PORT_IS_PCS (1U<<6)
#define AHCI_PORT_IE_PCE AHCI_PORT_IS_PCS
#define NO_DEVICE (-1)
#define AHCI_PORT_IS_MASK (AHCI_PORT_IS_RESTART|AHCI_PORT_IS_PRCS|1U)
#define AHCI_PORT_SERR_DIAG_N (1U<<16)
#define AHCI_PORT_SERR_DIAG_X (1U<<26)
#define AHCI_PORT_TFD_STS_ERR 1U
#define AHCI_PORT_TFD_STS_DF 0x20U
#define AHCI_PORT_TFD_STS_BSY 0x80U
#define AHCI_PORT_TFD_STS_DRQ 0x08U
#define STATE_NO_PORT 0
#define STATE_SPIN_UP 1
#define STATE_NO_DEV 2
#define STATE_WAIT_DEV 3
#define STATE_WAIT_ID 4
#define STATE_BAD_DEV 5
#define STATE_GOOD_DEV 6
#define dprintf(...) ((void)0)
#define SPIN_UNTIL(condition, delay) do { (void)(condition); } while (0)
#define panic(...) assert(0)
struct port_state {
	unsigned state, flags, left;
	int device;
	unsigned pending;
	struct { int timer; } cmd_info[1];
	uint32_t regs[5];
	int stuck_cmd, stuck_fis;
};
static struct port_state port_state[2];
static struct { int nr_ports; void *base; size_t size; int hook_id, devind, irq_registered; } hba_state={2,0,0,0,0,1};
static int ahci_shutdown_started, ahci_device_checks;
static int fails, starts, frees, resets, successes, reset_failure, master_failure, irq_failure, irq_removed, last_fail_state;
static unsigned port_read(struct port_state *ps,int reg)
{
	return ps->regs[reg];
}
static void port_write(struct port_state *ps,int reg,u32_t value)
{
	if (reg==AHCI_PORT_CMD && !(value&AHCI_PORT_CMD_ST) && !ps->stuck_cmd)
		value &= ~AHCI_PORT_CMD_CR;
	if (reg==AHCI_PORT_CMD && !(value&AHCI_PORT_CMD_FRE) && !ps->stuck_fis)
		value &= ~AHCI_PORT_CMD_FR;
	ps->regs[reg]=value;
}
static const char *ahci_portname(struct port_state *ps)
{
	(void)ps; return "mock-port";
}
static void port_fail_cmds(struct port_state *ps)
{
	/* A request grant is released only with the command engine inactive. */
	assert(!(ps->regs[AHCI_PORT_CMD]&(AHCI_PORT_CMD_CR|AHCI_PORT_CMD_ST)));
	++fails; last_fail_state=ps->state; ps->pending=0;
}
static void port_start(struct port_state *ps) { (void)ps; ++starts; }
static void blockdriver_mt_set_workers(int device,int n) { (void)device; (void)n; }
static void port_hardreset(struct port_state *ps) { (void)ps; }
static void port_check_cmds(struct port_state *ps) { (void)ps; ++successes; }
static void port_id_check(struct port_state *ps,int success) { (void)ps; (void)success; }
static void cancel_timer(int *t) { (void)t; }
static void port_dev_check(struct port_state *ps) { (void)ps; }
static int ahci_reset(void) { ++resets; return reset_failure?EIO:OK; }
static int ahci_set_master(int devind,int enable) { (void)devind; assert(!enable); return master_failure?EIO:OK; }
static void port_free(struct port_state *ps)
{
	assert(resets==1 && !reset_failure && !hba_state.irq_registered);
	assert(!(ps->regs[AHCI_PORT_CMD] & (AHCI_PORT_CMD_CR|AHCI_PORT_CMD_ST|AHCI_PORT_CMD_FR|AHCI_PORT_CMD_FRE)));
	++frees;
}
static int vm_unmap_phys(int e,void *v,size_t n) { (void)e;(void)v;(void)n;assert(!hba_state.irq_registered);return OK; }
static int sys_irqrmpolicy(int *i) { (void)i;if(irq_failure)return EIO;++irq_removed;return OK; }
#include "port_dma_unsafe.inc"
#include "port_stop.inc"
#include "port_disconnect.inc"
#include "port_restart.inc"
#include "port_disable_fis.inc"
#include "port_intr.inc"
#include "ahci_stop.inc"
static void init(void)
{
	memset(port_state,0,sizeof(port_state));
	hba_state.irq_registered=1;
	for (int i=0;i<2;i++) {
		port_state[i].state=STATE_GOOD_DEV;
		port_state[i].regs[AHCI_PORT_CMD]=AHCI_PORT_CMD_ST|AHCI_PORT_CMD_CR|AHCI_PORT_CMD_FRE|AHCI_PORT_CMD_FR;
		port_state[i].pending=1;
		port_state[i].regs[AHCI_PORT_IE]=UINT32_MAX;
	}
	fails=starts=frees=resets=successes=reset_failure=master_failure=irq_failure=irq_removed=ahci_shutdown_started=last_fail_state=0;
}
int main(void)
{
	struct port_state *ps=port_state;
	init(); ps->stuck_cmd=1;
	port_restart(ps);
	assert(!fails && !starts && ps->pending==1);
	assert((ps->flags&(FLAG_DMA_UNSAFE|FLAG_BARRIER))==(FLAG_DMA_UNSAFE|FLAG_BARRIER));
	assert(port_disable_fis(ps)==EIO);
	init(); port_restart(ps); assert(fails==1 && starts==1 && !ps->pending);
	init(); ps->regs[AHCI_PORT_IS]=AHCI_PORT_IS_RESTART;
	port_intr(ps); assert(!successes && fails==1);
	init(); ps->regs[AHCI_PORT_IS]=1; ps->regs[AHCI_PORT_TFD]=AHCI_PORT_TFD_STS_ERR;
	port_intr(ps); assert(!successes && fails==1);
	init(); ps->regs[AHCI_PORT_IS]=1;
	port_intr(ps); assert(successes==1 && !fails);
	init(); ps->state=STATE_WAIT_ID; ps->regs[AHCI_PORT_IS]=AHCI_PORT_IS_PRCS|AHCI_PORT_IS_PCS;
	port_intr(ps); assert(!successes && fails==1 && ps->state==STATE_NO_DEV);
	assert(last_fail_state==STATE_WAIT_ID);
	init(); port_state[1].stuck_cmd=1;
	assert(ahci_stop()==EIO && frees==0 && resets==0);
	init(); port_state[1].stuck_fis=1;
	assert(ahci_stop()==EIO && frees==0 && resets==0);
	init(); reset_failure=1;
	assert(ahci_stop()==EIO && frees==0 && resets==1);
	init(); master_failure=1;
	assert(ahci_stop()==EIO && frees==0 && resets==1);
	init(); irq_failure=1;
	assert(ahci_stop()==EIO && frees==0 && resets==1 && !irq_removed);
	init(); assert(ahci_stop()==OK && frees==2 && resets==1 && irq_removed==1);
	init(); hba_state.irq_registered=0;
	assert(ahci_stop()==OK && frees==2 && resets==1 && irq_removed==0);
	puts("AHCI fatal completion, stop readback and two-phase shutdown fixtures passed");
	return 0;
}
EOT
${CC:-cc} -std=c99 -O1 -Wall -Wextra -Werror -fsanitize=undefined \
    -fno-sanitize-recover=all -I"$src" -I"$tmp" "$tmp/test.c" -o "$tmp/test"
"$tmp/test"
