/* Utilities to generate a proper C stack.
 *
 * Author: Lionel A. Sambuc. 
 */

#ifndef _MINIX_SYSTEM
#define _MINIX_SYSTEM
#endif

#include <sys/cdefs.h>
#include "namespace.h"
#include <lib.h>

#include <unistd.h>
#include <string.h>
#include <stddef.h>
#include <stdint.h>
#include <sys/exec_elf.h>
#include <sys/exec.h>

/* Create a stack image that only needs to be patched up slightly by
 * the kernel to be used for the process to be executed.
 *
 * Every pointers are stored here as offset from the frame base, and
 * will be adapted as required for the new process address space.
 *
 * The following parameters are passed by register to either __start
 * for static binaries, or _rtld_start for dynamic ones:
 *     *fct, *ObjEntry, *ps_string
 *
 * The following stack layout is expected by _rtld():
 *
 * | XXXXXXXXXX | 0x0000_00000
 * |  ...       |
 * |  ...       | Top of the stack
 * | argc       |
 * | *argv1     | points to the first char of the argv1
 * |  ...       |
 * | *argvN     |
 * | NULL       |
 * | *env1      | 
 * |  ...       |
 * | *envN      |
 * | NULL       |
 * | ElfAuxV1   |
 * |  ...       |
 * | ElfAuxVX   |
 * | AuxExecName| fully resolve executable name, as an ASCIIZ string,
 *                at most PMEF_EXECNAMELEN1 long.
 * 
 * Here we put first the strings, then word-align, then ps_strings, to
 * comply with the expected layout of NetBSD. This seems to matter for
 * the NetBSD ps command, so let's make sure we are compatible...
 *
 * | strings    | Maybe followed by some padding to word-align.
 * | **argv     | \
 * | argc       |  +---> ps_string structure content.
 * | **env      |  |
 * | envc       | /
 * | sigcode    | On NetBSD, there may be a compatibility stub here,
 * +------------+    for native code, it is not present.
 *   Stack Base , 0xF000_0000, descending stack.
 */

/* The minimum size of the frame is composed of:
 * argc, the NULL terminator for argv as well as one for
 * environ, the ELF Aux vectors, executable name and the
 * ps_strings struct. */
#if defined(__x86_64__)
#define STACK_FRAME_ALIGN ((size_t)16)
#define STACK_ARGC_BYTES sizeof(void *)
#else
#define STACK_FRAME_ALIGN sizeof(void *)
#define STACK_ARGC_BYTES sizeof(int)
#endif

#define STACK_MIN_SZ \
( \
	STACK_ARGC_BYTES + sizeof(void *) * 2 + \
	sizeof(AuxInfo) * PMEF_AUXVECTORS + PMEF_EXECNAMELEN1 + \
	sizeof(struct ps_strings) \
)

/***************************************************************************** 
 * Computes stack size, argc, envc, for a given set of path, argv, envp.     *
 *****************************************************************************/
#ifndef MINIX_BOOT_STACK_ONLY
void minix_stack_params(const char *path, char * const *argv, char * const *envp,
	size_t *stack_size,  char *overflow, int *argc, int *envc)
{
	char * const *p;
	size_t const min_size = STACK_MIN_SZ;

	*stack_size = min_size;	/* Size of the new initial stack. */
	*overflow = 0;		/* No overflow yet. */
	*argc = 0;		/* Argument count. */
	*envc = 0;		/* Environment count */

	/* Compute and add the size required to store argv and env. */
	for (p = argv; *p != NULL; p++) {
		size_t const n = sizeof(*p) + strlen(*p) + 1;
		*stack_size += n;
		if (*stack_size < n) {
			*overflow = 1;
		}
		(*argc)++;
	}

	for (p = envp; p && *p != NULL; p++) {
		size_t const n = sizeof(*p) + strlen(*p) + 1;
		*stack_size += n;
		if (*stack_size < n) {
			*overflow = 1;
		}
		(*envc)++;
	}

	/* Compute the aligned frame size. */
	*stack_size = (*stack_size + STACK_FRAME_ALIGN - 1) &
		 ~(STACK_FRAME_ALIGN - 1);

	if (*stack_size < min_size) {
		/* This is possible only in case of overflow. */
		*overflow = 1;
	}
}

#endif /* MINIX_BOOT_STACK_ONLY */

/*****************************************************************************
 * Generate a stack in the buffer frame, ready to be used.                   *
 *****************************************************************************/
#if defined(__x86_64__)
static void stack_fill_at(vir_bytes top, int argc, char * const *argv,
#else
void minix_stack_fill(const char *path, int argc, char * const *argv,
#endif
	int envc, char * const *envp, size_t stack_size, char *frame,
	minix_stack_ptr_t *vsp, struct ps_strings **psp)
{
	char * const *p;

	/* Frame pointers (a.k.a stack pointer within the buffer in current
	 * address space.) */
	char *fp;	/* byte aligned */
	char **fpw;	/* word aligned */

	size_t const min_size = STACK_MIN_SZ;

	/* Virtual address of the stack pointer, in new memory space. */
#if defined(__x86_64__)
	*vsp = top - stack_size;
#else
	*vsp = minix_get_user_sp() - stack_size;
#endif

	/* RS and static exec do not populate the reserved ELF auxiliary
	 * vectors.  AT_NULL is zero: clear the complete frame so crt0 sees
	 * a terminated vector and we never copy stale heap data to a child.
	 */
	memset(frame, 0, stack_size);

	/* Fill in the frame now. */
	fpw = (char **) frame;
	*fpw++ = (char *)(vir_bytes)(unsigned)argc;

	/* The strings themselves are stored after the aux vectors,
	 * cf. top comment. */
	fp = frame + (min_size - sizeof(struct ps_strings)) + 
		(envc + argc) * sizeof(char *);
	
	/* Fill in argv and the environment, as well as copy the strings
	 * themselves. */
	for (p = argv; *p != NULL; p++) {
		size_t const n = strlen(*p) + 1;
		*fpw++= (char *)(*vsp + (fp - frame));
		memcpy(fp, *p, n);
		fp += n;
	}
	*fpw++ = NULL;

	for (p = envp; p && *p != NULL; p++) {
		size_t const n = strlen(*p) + 1;
		*fpw++= (char *)(*vsp + (fp - frame));
		memcpy(fp, *p, n);
		fp += n;
	}
	*fpw++ = NULL;

	/* Padding, because of the stack alignement. */
	while ((size_t)fp % sizeof(void *)) *fp++= 0;

	/* Fill in the ps_string struct*/
	*psp = (struct ps_strings *) fp;

	(*psp)->ps_argvstr = (char **)(*vsp + STACK_ARGC_BYTES);
	(*psp)->ps_nargvstr = argc;
#if defined(__x86_64__)
	(*psp)->ps_envstr = (char **)(*vsp + ((size_t)argc + 2) * sizeof(void *));
#else
	(*psp)->ps_envstr = (*psp)->ps_argvstr + argc + 1;
#endif
	(*psp)->ps_nenvstr = envc;
}

#if defined(__x86_64__)
#ifndef MINIX_BOOT_STACK_ONLY
void
minix_stack_fill(const char *path, int argc, char * const *argv,
    int envc, char * const *envp, size_t stack_size, char *frame,
    minix_stack_ptr_t *vsp, struct ps_strings **psp)
{
    (void)path;
    stack_fill_at(minix_get_user_sp(), argc, argv, envc, envp,
        stack_size, frame, vsp, psp);
}

#endif /* MINIX_BOOT_STACK_ONLY */

/* Measure trusted, NULL-terminated vectors without reading strings past
 * the available frame budget. The builder uses the same layout as execve. */
static int
stack_vector_budget(char * const *vec, size_t *bytes, size_t limit,
    int *count)
{
    for (; vec && *vec; ++vec) {
        if (*count == INT_MAX || limit - *bytes <= sizeof(char *))
            return E2BIG;
        size_t remain = limit - *bytes - sizeof(char *);
        size_t n = 0;
        while (n < remain && (*vec)[n] != '\0') ++n;
        if (n == remain) return E2BIG;
        *bytes += sizeof(char *) + n + 1;
        ++*count;
    }
    return 0;
}

int
minix_stack_build_at(char * const *argv, char * const *envp,
    vir_bytes low, vir_bytes top, char *frame, size_t capacity,
    minix_stack_ptr_t *vsp, size_t *size, vir_bytes *psaddr)
{
    if (!argv || !argv[0] || !frame || !vsp || !size || !psaddr ||
        ((uintptr_t)frame & (STACK_FRAME_ALIGN - 1)) ||
        low >= top || top > (UINT64_C(1) << 47) ||
        (top & (STACK_FRAME_ALIGN - 1)))
        return EINVAL;
    size_t limit = capacity;
    if (top - low < limit) limit = top - low;
    limit &= ~(STACK_FRAME_ALIGN - 1);
    /* Keep signed argc+envc and all layout offsets representable. */
    if (limit > INT_MAX) limit = INT_MAX & ~(STACK_FRAME_ALIGN - 1);
    size_t bytes = STACK_MIN_SZ;
    int argc = 0, envc = 0;
    if (limit < bytes ||
        stack_vector_budget(argv, &bytes, limit, &argc) != 0 ||
        stack_vector_budget(envp, &bytes, limit, &envc) != 0)
        return E2BIG;
    bytes = (bytes + STACK_FRAME_ALIGN - 1) & ~(STACK_FRAME_ALIGN - 1);
    minix_stack_ptr_t sp;
    struct ps_strings *ps;
    stack_fill_at(top, argc, argv, envc, envp, bytes, frame, &sp, &ps);
    *vsp = sp;
    *size = bytes;
    *psaddr = sp + (vir_bytes)((char *)ps - frame);
    return 0;
}
#endif
