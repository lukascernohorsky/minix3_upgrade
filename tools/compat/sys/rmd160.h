/*	$NetBSD: rmd160.h,v 1.1 2006/10/27 22:32:45 mrg Exp $	*/

#include "../../../sys/sys/rmd160.h"

/* fix-batch-au: RMD160_BLOCK_LENGTH (netbsd-11 sys/sys/rmd160.h) */
#ifndef RMD160_BLOCK_LENGTH
#define	RMD160_BLOCK_LENGTH	64
#endif
