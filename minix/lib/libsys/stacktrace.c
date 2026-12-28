/*
stacktrace.c

Created:	Jan 19, 1993 by Philip Homburg

Copyright 1995 Philip Homburg
*/

#include <stdio.h>
#include <stdint.h>
#include <string.h>
#include <minix/diagnostic_helpers.h>

/* Match the native pointer-width result from get_bp on both x86 models. */
typedef uintptr_t reg_t;

extern reg_t get_bp(void);

void util_stacktrace(void)
{
#if USE_SYSDEBUG
#if defined(__x86_64__) && defined(__LP64__)
	/* Native AMD64 services may be compiled with omitted frame pointers.
	 * RBP is then ordinary data, not a dereferenceable frame. Until a
	 * native unwinder with validated stack bounds is available, report
	 * the actual immediate caller only; never walk arbitrary memory. */
	uintptr_t pc=(uintptr_t)__builtin_extract_return_addr(
	    __builtin_return_address(0));
	printf("0x%lx (AMD64 full unwind unavailable)\n", (unsigned long)pc);
#else
	reg_t bp, pc, hbp;

	bp= get_bp();
	while(bp)
	{
		pc= ((reg_t *)bp)[1];
		hbp= ((reg_t *)bp)[0];
		printf("0x%lx ", (unsigned long) pc);
		if (hbp != 0 && hbp <= bp)
		{
			printf("0x%lx ", (unsigned long) -1);
			break;
		}
		bp= hbp;
	}
	printf("\n");
#endif /* native AMD64 */
#endif /* USE_SYSDEBUG */
}

