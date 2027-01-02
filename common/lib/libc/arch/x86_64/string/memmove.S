/*	$NetBSD: memmove.S,v 1.1 2005/12/20 19:28:51 christos Exp $	*/

#define MEMMOVE
#include "bcopy.S"

/* These routines never execute data on the stack. */
#if defined(__minix) || defined(__minix__)
.section .note.GNU-stack,"",@progbits
#endif
