#ifndef _AMD64_MACHTYPES_H_
#define _AMD64_MACHTYPES_H_

#include <sys/cdefs.h>
#include <sys/featuretest.h>
#include <machine/ansi.h>
#include <machine/int_types.h>

/* Data-model declarations only; no unimplemented kernel feature flags. */
typedef long __register_t;
typedef long register_t;
#define PRIxREGISTER "lx"

#if defined(_NETBSD_SOURCE)
typedef unsigned long paddr_t;
typedef unsigned long psize_t;
typedef unsigned long vaddr_t;
typedef unsigned long vsize_t;
#define PRIxPADDR "lx"
#define PRIxPSIZE "lx"
#define PRIuPSIZE "lu"
#define PRIxVADDR "lx"
#define PRIxVSIZE "lx"
#define PRIuVSIZE "lu"
#endif

typedef int pmc_evid_t;
typedef __uint64_t pmc_ctr_t;
typedef unsigned char __cpu_simple_lock_nv_t;

#endif
