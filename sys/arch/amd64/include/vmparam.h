#ifndef _AMD64_VMPARAM_H_
#define _AMD64_VMPARAM_H_

#if !defined(__x86_64__) || !defined(__LP64__)
#error "Native amd64 vmparam requires the x86-64 LP64 data model"
#endif
#if defined(_KERNEL) || defined(_STANDALONE)
#error "Native amd64 kernel/standalone VM layout not qualified"
#endif

/*
 * Public userland page units only, derived from the native machine
 * parameter contract. No kernel address layout or VM backend.
 */
#include <machine/param.h>
#define PAGE_SHIFT PGSHIFT
#define PAGE_SIZE NBPG
#define PAGE_MASK PGOFSET

#endif /* _AMD64_VMPARAM_H_ */
