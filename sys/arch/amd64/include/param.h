#ifndef _AMD64_PARAM_H_
#define _AMD64_PARAM_H_

#if !defined(__x86_64__) || !defined(__LP64__)
#error "Native amd64 param requires the x86-64 LP64 data model"
#endif
#if defined(_KERNEL) || defined(_STANDALONE)
#error "Native amd64 kernel/standalone param ABI not qualified"
#endif

/*
 * Public userland machine parameters. Machine identity, page units and
 * stack alignment follow the AMD64 System V ABI and the pinned NetBSD 11
 * amd64 param.h reference. The disk conversion unit is the existing
 * MINIX i386 sys/param.h contract, not a physical disk sector guarantee.
 * Do not import NetBSD kernel virtual addresses, CPU limits, or VM layout.
 */
#define _MACHINE	amd64
#define MACHINE		"amd64"
#define _MACHINE_ARCH	x86_64
#define MACHINE_ARCH	"x86_64"
#define MID_MACHINE	MID_X86_64

#define ALIGNED_POINTER(p,t)	1
#define STACK_ALIGNBYTES	15

#define PGSHIFT		12
#define NBPG		(1 << PGSHIFT)
#define PGOFSET		(NBPG - 1)

#define DEV_BSHIFT	9
#define DEV_BSIZE	(1 << DEV_BSHIFT)

#endif /* _AMD64_PARAM_H_ */
