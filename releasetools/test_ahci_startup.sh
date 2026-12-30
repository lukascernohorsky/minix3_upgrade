#!/bin/sh
# Exercise real PCI bus-master control with an ordinary mock device.
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
src="$root/minix/drivers/storage/ahci/ahci.c"
awk '/^static int ahci_set_master\(/ { on=1 }
     on { print }
     on && /^}/ { exit }' "$src" > "$tmp/master.inc"
awk '/^static int port_activate\(/ { on=1 }
     on { print }
     on && /^}/ { exit }' "$src" > "$tmp/activate.inc"
cat > "$tmp/test.c" <<'EOT'
#include <stdint.h>
#include <assert.h>
#include <stdio.h>
typedef uint16_t u16_t;
#define PCI_CR 4
#define PCI_CR_MEM_EN 2
#define PCI_CR_MAST_EN 4
#define OK 0
#define EIO (-5)
static u16_t command;
static int ignore, writes;
static u16_t pci_attr_r16(int devind,int off)
{
	assert(devind==1 && off==PCI_CR);
	return command;
}
static void pci_attr_w16(int devind,int off,u16_t value)
{
	assert(devind==1 && off==PCI_CR);
	writes++;
	if (!ignore) command=value;
}
#include "master.inc"

typedef uint32_t u32_t;
#define AHCI_PORT_CMD 0
#define AHCI_PORT_IE 1
#define AHCI_PORT_CMD_ST (1U<<0)
#define AHCI_PORT_CMD_SUD (1U<<1)
#define AHCI_PORT_CMD_FRE (1U<<4)
#define AHCI_PORT_CMD_FR (1U<<14)
#define AHCI_PORT_CMD_CR (1U<<15)
#define AHCI_PORT_IE_PCE 0x40
#define BUILD_ARG(port,cmd) ((int)(port)+(cmd))
struct port_state { u32_t regs[2]; struct { int timer; } cmd_info[1]; };
static struct port_state port_state[1];
static int spinups, timers, ignore_fis;
static int ahci_spinup_timeout=10;
static u32_t port_read(struct port_state *ps,int reg)
{
	return ps->regs[reg];
}
static void port_write(struct port_state *ps,int reg,u32_t val)
{
	if (reg==AHCI_PORT_CMD && ignore_fis) val &= ~AHCI_PORT_CMD_FRE;
	ps->regs[reg]=val;
}
static void port_hardreset(struct port_state *ps)
{
	assert(command & PCI_CR_MAST_EN);
	assert(ps->regs[AHCI_PORT_CMD]&AHCI_PORT_CMD_FRE);
	spinups++;
}
static void port_timeout(int arg) { (void)arg; }
static void set_timer(int *timer,int timeout,void (*cb)(int),int arg)
{
	(void)timer; (void)timeout; (void)cb; (void)arg;
	assert(spinups==1);
	timers++;
}
#include "activate.inc"

int main(void)
{
	command=PCI_CR_MAST_EN|0x100;
	assert(ahci_set_master(1,0)==OK);
	assert(command==(0x100|PCI_CR_MEM_EN));
	assert(ahci_set_master(1,1)==OK);
	assert(command==(0x100|PCI_CR_MEM_EN|PCI_CR_MAST_EN));
	ignore=1;
	assert(ahci_set_master(1,0)==EIO);
	ignore=0;
	command=UINT16_MAX;
	int old=writes;
	assert(ahci_set_master(1,0)==EIO && writes==old);
	command=PCI_CR_MEM_EN|PCI_CR_MAST_EN;
	ignore_fis=1;
	assert(port_activate(port_state)==EIO && !spinups && !timers);
	ignore_fis=0;
	assert(port_activate(port_state)==OK && spinups==1 && timers==1);
	puts("AHCI bus-master readback and staged FIS activation fixtures passed");
}
EOT
${CC:-cc} -std=c99 -O1 -Wall -Wextra -Werror -fsanitize=undefined \
    -fno-sanitize-recover=all -I"$tmp" "$tmp/test.c" -o "$tmp/test"
"$tmp/test"
# Keep the setup ordering visible in qualification: preflight all ports and
# initialize backing memory before enabling master access.
awk '/^static void ahci_init\(/ { ininit=1 }
     ininit && /ahci_set_master\(devind, 0\)/ && !disable { disable=NR }
     ininit && /port engine still active after reset/ { preflight=NR }
     ininit && /port_prepare\(&port_state\[port\]\)/ { allocate=NR }
     ininit && /ahci_set_master\(devind, 1\)/ { enable=NR }
     ininit && /port_activate\(&port_state\[port\]\)/ { activate=NR }
     ininit && /^}/ { exit !(disable && disable < preflight && preflight < allocate && allocate < enable && enable < activate) }' "$src"
# The complete production initializer is too hardware-dependent to call
# here; independently enforce the sequencing in the actual source.
awk '
    /^static void ahci_init\(int devind\)$/ { active=1; next }
    active && /^}/ { active=0; done=1 }
    active && /if \(ahci_reset\(\) != OK\)/ { reset=NR }
    active && /panic\("AHCI setup control readback failed"\)/ { masked=NR }
    active && /sys_irqsetpolicy\(/ { registered=NR; nregister++ }
    active && /port_prepare\(/ { prepared=NR }
    active && /port_activate\(/ { activated=NR }
    active && /sys_irqenable\(/ { enabled=NR; nenable++ }
    active && /hba_write\(AHCI_HBA_GHC, ghc \| AHCI_HBA_GHC_AE \| AHCI_HBA_GHC_IE\)/ { delivered=NR }
    END {
        exit !(done && reset && reset<masked && masked<prepared &&
            prepared<activated && activated<registered && registered<enabled &&
            enabled<delivered && nregister==1 && nenable==1)
    }' "$src"
echo 'PASS: production IRQ registration and enable follow reset/masking and port preparation'
