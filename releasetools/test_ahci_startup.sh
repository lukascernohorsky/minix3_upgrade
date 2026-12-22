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
	puts("AHCI PCI bus-master readback fixture passed");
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
     ininit && /port_init\(&port_state\[port\]\)/ { allocate=NR }
     ininit && /ahci_set_master\(devind, 1\)/ { enable=NR }
     ininit && /^}/ { exit !(disable && disable < preflight && preflight < allocate && allocate < enable) }' "$src"
