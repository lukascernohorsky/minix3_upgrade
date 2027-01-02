/*	$NetBSD: bcopy.S,v 1.15 2005/02/09 18:15:16 christos Exp $	*/

#define BCOPY
#include "memcpy.S"

/* MINIX ELF objects do not require an executable stack. */
#if defined(__minix) || defined(__minix__)
.section .note.GNU-stack,"",@progbits
#endif
