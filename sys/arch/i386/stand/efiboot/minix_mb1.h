/* SPDX-License-Identifier: BSD-2-Clause */
#ifndef MINIX_MB1_H
#define MINIX_MB1_H

#include <efi.h>

/* i386 wire ABI: never use native pointers or unsigned long here. */
#define MINIX_MB1_MAX_MODULES 19
#define MINIX_MB1_MAX_MAP 256
#define MINIX_MB1_CMDLINE_SIZE 1024
#define MINIX_MB1_LIMIT 0xfffff000ULL

#define MINIX_MB1_MEMORY 0x01U
#define MINIX_MB1_CMDLINE 0x04U
#define MINIX_MB1_MODULES 0x08U
#define MINIX_MB1_MMAP 0x40U

struct minix_mb1_info {
	UINT32 flags, mem_lower, mem_upper, boot_device;
	UINT32 cmdline, mods_count, mods_addr;
	UINT32 syms[4];
	UINT32 mmap_length, mmap_addr;
	/* Zero all unsupported fields, including the framebuffer extension.
	 * MINIX copies its entire native i386 multiboot_info at entry. */
	UINT32 unused[19];
};

struct minix_mb1_module {
	UINT32 start, end, string, reserved;
};

struct minix_mb1_map {
	UINT32 size;
	UINT64 base, length;
	UINT32 type;
} __attribute__((packed));

struct minix_mb1_handoff {
	struct minix_mb1_info info;
	struct minix_mb1_module modules[MINIX_MB1_MAX_MODULES];
	char cmdline[MINIX_MB1_CMDLINE_SIZE];
	struct minix_mb1_map map[MINIX_MB1_MAX_MAP];
};

_Static_assert(sizeof(struct minix_mb1_info) == 128, "MBI storage");
_Static_assert(__builtin_offsetof(struct minix_mb1_info, mmap_length) == 44,
    "MBI mmap length offset");
_Static_assert(__builtin_offsetof(struct minix_mb1_info, mods_addr) == 24,
    "MBI module pointer offset");
_Static_assert(sizeof(struct minix_mb1_module) == 16, "module ABI");
_Static_assert(sizeof(struct minix_mb1_map) == 24, "memory map ABI");

/* Physical base describes the destination of the complete handoff object.
 * All functions return 0 on success, -1 on invalid input or capacity.
 * No allocation, I/O, or firmware calls: safe after ExitBootServices. */
int minix_mb1_init(struct minix_mb1_handoff *, UINT64, const char *,
    const struct minix_mb1_module *, UINTN);
int minix_mb1_convert_map(struct minix_mb1_handoff *, const void *,
    UINTN, UINTN);

#endif
