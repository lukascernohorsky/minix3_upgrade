/*
 * Native amd64 MINIX userland CPU observation helpers.
 * MINIX BSD license. The legacy feature numbers retain their i386 meanings.
 * No interrupt, invocation or kernel entry mechanism is selected here.
 */
#include <sys/types.h>
#include <stdint.h>
#include <minix/cpu_helpers.h>
#include <minix/cpufeature.h>
#include <x86/specialreg.h>

void
_cpuid(u32_t *eax, u32_t *ebx, u32_t *ecx, u32_t *edx)
{
	u32_t a = *eax, b, c = *ecx, d;

	__asm__ volatile ("cpuid" : "+a"(a), "=b"(b), "+c"(c), "=d"(d));
	*eax = a;
	*ebx = b;
	*ecx = c;
	*edx = d;
}

static int
leaf1(u32_t *a, u32_t *b, u32_t *c, u32_t *d)
{
	*a = *b = *c = *d = 0;
	_cpuid(a, b, c, d);
	if (*a < 1)
		return 0;
	*a = 1;
	*b = *c = *d = 0;
	_cpuid(a, b, c, d);
	return 1;
}

/* Return the historical processor-class label, not a CPU model string. */
int
getprocessor(void)
{
	u32_t a, b, c, d, family;

	if (!leaf1(&a, &b, &c, &d))
		return 586;
	family = (a >> 8) & 15U;
	if (family == 15U)
		family = 6;
	return (int)(family * 100U + 86U);
}

int
_cpufeature(int feature)
{
	u32_t a, b, c, d;
	const u32_t sse_edx = CPUID_FXSR | CPUID_SSE | CPUID_SSE2;
	const u32_t sse_ecx = CPUID2_SSE3 | CPUID2_SSSE3 | CPUID2_SSE41 |
	    CPUID2_SSE42;

	if (!leaf1(&a, &b, &c, &d))
		return 0;

	switch (feature) {
	case _CPUF_I386_FPU: return d & CPUID_FPU;
	case _CPUF_I386_PSE: return d & CPUID_PSE;
	case _CPUF_I386_PAE: return d & CPUID_PAE;
	case _CPUF_I386_PGE: return d & CPUID_PGE;
	case _CPUF_I386_APIC_ON_CHIP: return d & CPUID_APIC;
	case _CPUF_I386_TSC: return d & CPUID_TSC;
	case _CPUF_I386_FXSR: return d & CPUID_FXSR;
	case _CPUF_I386_SSE: return d & CPUID_SSE;
	case _CPUF_I386_SSE2: return d & CPUID_SSE2;
	case _CPUF_I386_SSE3: return c & CPUID2_SSE3;
	case _CPUF_I386_SSSE3: return c & CPUID2_SSSE3;
	case _CPUF_I386_SSE4_1: return c & CPUID2_SSE41;
	case _CPUF_I386_SSE4_2: return c & CPUID2_SSE42;
	case _CPUF_I386_SSE1234_12:
		return (d & sse_edx) == sse_edx && (c & sse_ecx) == sse_ecx;
	case _CPUF_I386_HTT: return d & CPUID_HTT;
	case _CPUF_I386_HTT_MAX_NUM: return (b >> 16) & 255U;
	/* These are legacy MINIX i386 entry selectors, not just CPU identity.
	 * Do not advertise either unimplemented native amd64 entry path.
	 * The old MTRR query also has no implementation in i386 libc. */
	case _CPUF_I386_SYSENTER:
	case _CPUF_I386_SYSCALL:
	case _CPUF_I386_MTRR:
	default: return 0;
	}
}

/* Fixed 32-bit halves, irrespective of the machine's native long size. */
void
read_tsc(u32_t *hi, u32_t *lo)
{
	u32_t h, l;

	__asm__ volatile ("rdtsc" : "=a"(l), "=d"(h));
	*hi = h;
	*lo = l;
}
