#include "kernel/kernel.h"

/*
 * The native AMD64 ABI has no legacy i386 user-mapped data layout.
 * Keep the public clock, stack and information records on their own
 * page. In particular, never put the boot memory map, kernel log or
 * machine data on the page intended for the read-only user mapping.
 *
 * The linker bounds the native section to one page. This only provides
 * layout isolation; publication still requires an admitted mapping.
 * Keep the historical other-architecture layout unchanged.
 */
#if defined(__x86_64__) && defined(__LP64__)
#define LEGACY_USERMAPPED
#else
#define LEGACY_USERMAPPED __section(".usermapped")
#endif

/* This is the user-visible struct that has pointers to other bits of data. */
struct minix_kerninfo minix_kerninfo __section(".usermapped");

/* Kernel information structures. */
struct kinfo kinfo LEGACY_USERMAPPED;
struct machine machine LEGACY_USERMAPPED;
struct kmessages kmessages LEGACY_USERMAPPED;
struct loadinfo loadinfo LEGACY_USERMAPPED;
struct kuserinfo kuserinfo __section(".usermapped");
struct arm_frclock arm_frclock LEGACY_USERMAPPED;
struct kclockinfo kclockinfo __section(".usermapped");
