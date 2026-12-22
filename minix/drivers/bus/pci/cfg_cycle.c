#include "cfg_cycle.h"
#include <errno.h>

int
pci_cfg_cycle(const struct pci_cfg_io *io, unsigned bus, unsigned dev,
	unsigned func, unsigned offset, unsigned width, int write,
	uint32_t *value)
{
	uint32_t selected, temporary = UINT32_MAX;
	unsigned port;
	int result, cleanup;
	if (!io || !io->select || !value || bus > 255 || dev > 31 ||
	    func > 7 || (width != 1 && width != 2 && width != 4) ||
	    offset > 256 - width || (offset & (width - 1)) ||
	    (write ? !io->write : !io->read))
		return EINVAL;
	port = 0xcfc + (offset & 3);
	selected = UINT32_C(0x80000000) | (bus << 16) | (dev << 11) |
	    (func << 8) | (offset & ~3U);
	result = io->select(io->ctx, selected);
	if (result == 0) {
		if (write)
			result = io->write(io->ctx, port, width, *value);
		else
			result = io->read(io->ctx, port, width, &temporary);
	}
	cleanup = io->select(io->ctx, 0);
	if (result == 0)
		result = cleanup;
	if (result == 0 && !write)
		*value = temporary & (width == 1 ? 0xffU :
		    width == 2 ? 0xffffU : UINT32_MAX);
	return result;
}
