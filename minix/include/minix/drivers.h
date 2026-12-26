/* This is the master header for all hardware device drivers. */
#ifndef _INC_DRIVERS_H
#define _INC_DRIVERS_H

#include <minix/service.h>

/* Architecture-specific hardware declarations remain mandatory for actual
 * hardware driver compilation. Common services use service.h instead. */
#include <machine/interrupt.h>
#if defined(__i386__)
#include <machine/bios.h>
#include <machine/ports.h>
#endif

#endif
