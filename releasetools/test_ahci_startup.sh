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
# Execute the actual mapping routine with an inert controller port mask.
awk '/^static int ahci_set_mapping\(u32_t mask\)$/ { on=1 }
     on { print }
     on && /^}/ { exit }' "$src" > "$tmp/mapping.inc"
test -s "$tmp/mapping.inc"
cat > "$tmp/mapping.c" <<'EOT'
#include <assert.h>
#include <ctype.h>
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "ahci_bounds.h"
typedef uint32_t u32_t;
#define NR_PORTS 32
#define MAX_DRIVES 8
#define NO_DEVICE (-1)
#define NO_PORT (-1)
#define OK 0
static int ahci_instance, ahci_map[MAX_DRIVES];
static struct { int device; } port_state[NR_PORTS];
static const char *setting, *key_expected="ahci0_map";
static int param_status;
static int env_get_param(const char *key,char *value,int max_len)
{
	assert(!strcmp(key,key_expected));
	if (param_status != OK) return param_status;
	assert(setting);
	if (strlen(setting)+1>(size_t)max_len) return E2BIG;
	strcpy(value,setting);
	return OK;
}
#include "mapping.inc"
static void check(const int *wanted)
{
	for (int i=0;i<MAX_DRIVES;i++) assert(ahci_map[i]==wanted[i]);
	for (int p=0;p<NR_PORTS;p++) {
		int d=NO_DEVICE;
		for (int i=0;i<MAX_DRIVES;i++)
			if (wanted[i]==p) {
				assert(d==NO_DEVICE);
				d=i;
			}
		assert(port_state[p].device==d);
	}
}
static void reject(const char *value,u32_t mask,int expected)
{
	int old_map[MAX_DRIVES], old_reverse[NR_PORTS];
	memcpy(old_map,ahci_map,sizeof old_map);
	for (int i=0;i<NR_PORTS;i++) old_reverse[i]=port_state[i].device;
	setting=value;
	assert(ahci_set_mapping(mask)==expected);
	assert(!memcmp(ahci_map,old_map,sizeof old_map));
	for (int i=0;i<NR_PORTS;i++) assert(port_state[i].device==old_reverse[i]);
}
int main(void)
{
	const u32_t sparse=ahci_bit(0)|ahci_bit(4)|ahci_bit(31);
	const int def[MAX_DRIVES]={0,4,31,-1,-1,-1,-1,-1};
	const int reverse[MAX_DRIVES]={31,0,4,-1,-1,-1,-1,-1};
	const int empty[MAX_DRIVES]={-1,-1,-1,-1,-1,-1,-1,-1};
	const int first8[MAX_DRIVES]={0,1,2,3,4,5,6,7};
	param_status=ESRCH;
	assert(ahci_set_mapping(sparse)==OK); check(def);
	assert(ahci_set_mapping(UINT32_MAX)==OK); check(first8);
	param_status=OK;
	setting=" 0x1f , 0 , 04 ";
	assert(ahci_set_mapping(sparse)==OK); check(reverse);
	const char *invalid[]={"0,0","0,4,0","32","99999999999999999999999999",
	    "-1","+0","3","0,3","garbage","0:4","0,,4","0,","0 4","0,4,31,",NULL};
	for (const char **p=invalid; *p; p++)
		reject(*p,sparse,EINVAL);
	reject("0,1,2,3,4,5,6,7,8",UINT32_MAX,EINVAL);
	setting="0,1,2,3,4,5,6,7";
	assert(ahci_set_mapping(UINT32_MAX)==OK); check(first8);
	param_status=EIO; reject(NULL,sparse,EIO);
	param_status=E2BIG; reject(NULL,sparse,E2BIG);
	param_status=OK;
	char too_long[256]; memset(too_long,'1',sizeof too_long-1); too_long[sizeof too_long-1]=0;
	reject(too_long,sparse,E2BIG);
	setting=""; assert(ahci_set_mapping(sparse)==OK); check(empty);
	ahci_instance=255; key_expected="ahci255_map"; setting="31,0,4";
	assert(ahci_set_mapping(sparse)==OK); check(reverse);
	param_status=ESRCH;
	assert(ahci_set_mapping(0)==OK); check(empty);
	puts("PASS: actual AHCI device/port mapping is unique, complete, and unchanged on invalid settings");
}
EOT
${CC:-cc} -std=c99 -O1 -Wall -Wextra -Werror -fsanitize=undefined \
    -fno-sanitize-recover=all -I"$tmp" -I"$(dirname "$src")" "$tmp/mapping.c" -o "$tmp/mapping"
"$tmp/mapping"
# Keep the setup ordering visible in qualification: validate the map and
# preflight all ports before initializing backing memory/master access.
awk '/^static void ahci_init\(/ { ininit=1 }
     ininit && /ahci_set_master\(devind, 0\)/ && !disable { disable=NR }
     ininit && /ahci_set_mapping\(mask\)/ { mapping=NR }
     ininit && /port engine still active after reset/ { preflight=NR }
     ininit && /port_prepare\(&port_state\[port\]\)/ { allocate=NR }
     ininit && /ahci_set_master\(devind, 1\)/ { enable=NR }
     ininit && /port_activate\(&port_state\[port\]\)/ { activate=NR }
     ininit && /^}/ { exit !(disable && disable < mapping && mapping < preflight && preflight < allocate && allocate < enable && enable < activate) }' "$src"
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
