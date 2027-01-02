/*	$NetBSD: memmove.S,v 1.1 2005/12/20 19:28:49 christos Exp $	*/

#define MEMMOVE
#include "memcpy.S"

/* MINIX ELF objects do not require an executable stack. */
#if defined(__minix) || defined(__minix__)
.section .note.GNU-stack,"",@progbits
#endif
