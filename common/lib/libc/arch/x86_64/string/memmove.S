/*	$NetBSD: memmove.S,v 1.1 2005/12/20 19:28:51 christos Exp $	*/

#define MEMMOVE
#include "bcopy.S"

/* These routines never execute data on the stack. */
#ifdef __minix
.section .note.GNU-stack,"",@progbits
#endif
