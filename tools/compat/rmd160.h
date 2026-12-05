/*	$NetBSD: rmd160.h,v 1.4 2013/02/07 20:30:29 christos Exp $	*/

/* We unconditionally use the NetBSD rmd160 in libnbcompat. */
#include "nbtool_config.h"
#include "../../sys/sys/rmd160.h"

/* fix-batch-au: RMD160_BLOCK_LENGTH (netbsd-11 sys/sys/rmd160.h) */
#ifndef RMD160_BLOCK_LENGTH
#define	RMD160_BLOCK_LENGTH	64
#endif
