/*	$NetBSD: sha1.h,v 1.2 2013/03/12 01:52:55 christos Exp $	*/

/* We unconditionally use the NetBSD SHA1 in libnbcompat. */
#include "../../sys/sys/sha1.h"

/* fix-batch-au: SHA1_BLOCK_LENGTH (netbsd-11 sys/sys/sha1.h) */
#ifndef SHA1_BLOCK_LENGTH
#define	SHA1_BLOCK_LENGTH	64
#endif
