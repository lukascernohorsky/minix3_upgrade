/*
 * MINIX Multiboot 1 path for the native NetBSD EFI boot monitor.
 * Do not use the BIOS load-at-address routines before reserving pages.
 */
#include "efiboot.h"
#include "bootmod.h"
#include "minix_mb1.h"
#include "minix_elf.h"
#include <sys/stat.h>

#define MX_MODULES 12
#define MX_MAP_BYTES (128 * 1024)
#define MX_MAP_RECORDS 2048
#define MX_CMD_BYTES 1024
#define MX_NAME_BYTES 256
#define MX_MAX_ALLOCS (MX_MODULES + 3)

static const char *const module_names[MX_MODULES] = {
	"mod01_ds", "mod02_rs", "mod03_pm", "mod04_sched",
	"mod05_vfs", "mod06_memory", "mod07_tty", "mod08_mib",
	"mod09_vm", "mod10_pfs", "mod11_mfs", "mod12_init"
};

struct mx_allocation {
	EFI_PHYSICAL_ADDRESS addr;
	UINTN pages;
};
struct mx_context {
	struct mx_allocation allocations[MX_MAX_ALLOCS];
	unsigned int count;
};
struct mx_bootdata {
	struct mb1_info32 info;
	struct mb1_module32 modules[MX_MODULES];
	struct mb1_mmap32 map[MX_MAP_RECORDS];
	char cmdline[MX_CMD_BYTES];
	char names[MX_MODULES][MX_NAME_BYTES];
};

static int
reserve(struct mx_context *ctx, int fixed, uint32_t base, size_t length,
    void **out)
{
	EFI_PHYSICAL_ADDRESS addr = fixed ? base : 0xffffffffULL;
	EFI_STATUS status;
	UINTN pages;
	if (!length || length > MX_ELF_MAX_SPAN || ctx->count >= MX_MAX_ALLOCS)
		return -1;
	pages = EFI_SIZE_TO_PAGES(length);
	status = uefi_call_wrapper(BS->AllocatePages, 4,
	    fixed ? AllocateAddress : AllocateMaxAddress, EfiLoaderData,
	    pages, &addr);
	if (EFI_ERROR(status))
		return -1;
	if (addr == 0 || addr + (uint64_t)pages * EFI_PAGE_SIZE >= MB1_LIMIT ||
	    (fixed && addr != base)) {
		uefi_call_wrapper(BS->FreePages, 2, addr, pages);
		return -1;
	}
	ctx->allocations[ctx->count].addr = addr;
	ctx->allocations[ctx->count++].pages = pages;
	*out = (void *)(uintptr_t)addr;
	memset(*out, 0, pages * EFI_PAGE_SIZE);
	return 0;
}

static void
release(struct mx_context *ctx)
{
	while (ctx->count) {
		const struct mx_allocation *a = &ctx->allocations[--ctx->count];
		uefi_call_wrapper(BS->FreePages, 2, a->addr, a->pages);
	}
}

static int
read_at(int fd, uint32_t offset, void *buf, size_t length)
{
	size_t done = 0;
	ssize_t n;
	if (lseek(fd, offset, SEEK_SET) == -1)
		return -1;
	while (done < length) {
		n = read(fd, (char *)buf + done, length - done);
		if (n <= 0 || (size_t)n > length - done)
			return -1;
		done += (size_t)n;
	}
	return 0;
}

static int
load_kernel(struct mx_context *ctx, const char *path, uint32_t *entry)
{
	struct mx_elf32_ehdr h;
	struct mx_elf32_phdr ph[MX_ELF_MAX_PH];
	struct mx_elf_plan plan;
	struct stat st;
	void *region;
	unsigned int i;
	int fd, result = -1;
	fd = open(path, 0);
	if (fd < 0)
		return -1;
	if (fstat(fd, &st) < 0 || st.st_size < 0 ||
	    read_at(fd, 0, &h, sizeof(h)) < 0 ||
	    !mx_elf_header_ok(&h, st.st_size) ||
	    read_at(fd, h.phoff, ph, h.phnum * sizeof(ph[0])) < 0 ||
	    mx_elf_plan(&h, ph, st.st_size, &plan) < 0 ||
	    reserve(ctx, 1, plan.base, plan.end - plan.base, &region) < 0)
		goto out;
	for (i = 0; i < h.phnum; i++) {
		if (ph[i].type != MX_PT_LOAD || !ph[i].filesz)
			continue;
		if (read_at(fd, ph[i].offset,
		    (char *)region + (ph[i].paddr - plan.base), ph[i].filesz) < 0)
			goto out;
	}
	*entry = plan.entry;
	result = 0;
out:
	close(fd);
	return result;
}

static int
load_modules(struct mx_context *ctx, struct mx_bootdata *data)
{
	boot_module_t *bm;
	struct stat st;
	unsigned int i = 0;
	const char *name;
	void *payload;
	int fd, error;

	if (!boot_modules_enabled)
		return -1;
	for (bm = boot_modules; bm; bm = bm->bm_next, i++) {
		name = strrchr(bm->bm_path, '/');
		name = name ? name + 1 : bm->bm_path;
		if (i >= MX_MODULES || bm->bm_type != BM_TYPE_KMOD ||
		    strcmp(name, module_names[i]) ||
		    strlen(bm->bm_path) >= MX_NAME_BYTES)
			return -1;
		fd = open(bm->bm_path, 0);
		if (fd < 0)
			return -1;
		error = fstat(fd, &st) < 0 || st.st_size <= 0 ||
		    (uint64_t)st.st_size > MX_ELF_FILE_LIMIT ||
		    reserve(ctx, 0, 0, (size_t)st.st_size, &payload) < 0 ||
		    read_at(fd, 0, payload, (size_t)st.st_size) < 0;
		close(fd);
		if (error)
			return -1;
		strlcpy(data->names[i], bm->bm_path, MX_NAME_BYTES);
		if (mb1_module_init(&data->modules[i], (uintptr_t)payload,
		    (uint64_t)(uintptr_t)payload + st.st_size,
		    (uintptr_t)data->names[i]) < 0)
			return -1;
	}
	if (i != MX_MODULES)
		return -1;
	data->info.mods_count = i;
	data->info.mods_addr = (uint32_t)(uintptr_t)data->modules;
	data->info.flags |= MB1_MODULES;
	return 0;
}

static int
convert_map(struct mx_bootdata *data, const void *buf, UINTN bytes, UINTN stride)
{
	const EFI_MEMORY_DESCRIPTOR *md;
	UINTN offset;
	unsigned int count = 0;
	int result;
	if (stride < sizeof(*md) || stride % sizeof(uint64_t) ||
	    !bytes || bytes % stride)
		return -1;
	for (offset = 0; offset < bytes; offset += stride) {
		if (count == MX_MAP_RECORDS)
			return -1;
		md = (const void *)((const char *)buf + offset);
		result = mb1_convert_range(&data->map[count], md->Type,
		    md->PhysicalStart, md->NumberOfPages, md->Attribute);
		if (result < 0)
			return -1;
		count += result;
	}
	if (!count)
		return -1;
	data->info.mmap_addr = (uint32_t)(uintptr_t)data->map;
	data->info.mmap_length = count * sizeof(data->map[0]);
	data->info.flags |= MB1_MMAP;
	return 0;
}

/* Once ExitBootServices has been attempted, only memory-map services
 * may be used for recovery. Never return to the EFI console in that case. */
static void __attribute__((__noreturn__))
stop(void)
{
	for (;;)
		__asm volatile ("cli; hlt");
}

int
exec_multiboot(const char *file, char *args)
{
	struct mx_context ctx = {0};
	struct mx_bootdata *data;
	void *storage, *mapbuf;
	uint32_t entry, version;
	UINTN bytes, key, stride;
	EFI_STATUS status;
	int attempt;
	int exited_attempt = 0;
	const char *reason = "cannot reserve boot metadata";

	if (reserve(&ctx, 0, 0, sizeof(*data), &storage) < 0 ||
	    reserve(&ctx, 0, 0, MX_MAP_BYTES, &mapbuf) < 0)
		goto fail;
	data = storage;
	reason = "invalid MINIX command line";
	if (args == NULL)
		args = "";
	if (strlen(args) >= MX_CMD_BYTES)
		goto fail;
	/* pre_init reads a full 1024 bytes regardless of string length. */
	strlcpy(data->cmdline, args, sizeof(data->cmdline));
	data->info.cmdline = (uint32_t)(uintptr_t)data->cmdline;
	data->info.flags = MB1_CMDLINE;

	reason = "ELF32 kernel load or fixed-address reservation failed";
	if (load_kernel(&ctx, file, &entry) < 0)
		goto fail;
	reason = "missing, misordered or unreadable MINIX boot modules";
	if (load_modules(&ctx, data) < 0)
		goto fail;
	printf("MINIX EFI: kernel entry 0x%x, %u modules; exiting boot services\n",
	    entry, data->info.mods_count);
	/* All allocations and file I/O must precede the final map/key. */
	for (attempt = 0; attempt < 3; attempt++) {
		bytes = MX_MAP_BYTES;
		status = uefi_call_wrapper(BS->GetMemoryMap, 5,
		    &bytes, mapbuf, &key, &stride, &version);
		reason = "invalid or oversized EFI memory map";
		if (EFI_ERROR(status) || bytes > MX_MAP_BYTES ||
		    convert_map(data, mapbuf, bytes, stride) < 0)
			goto fail;
		exited_attempt = 1;
		status = uefi_call_wrapper(BS->ExitBootServices, 2, IH, key);
		if (!EFI_ERROR(status)) {
			efi_cleanuped = true;
			multiboot(entry, (uintptr_t)&data->info, 0, MB1_MAGIC);
			stop();
		}
		if (status != EFI_INVALID_PARAMETER)
			stop();
	}
	stop();
fail:
	if (exited_attempt)
		stop();
	printf("MINIX EFI: %s\n", reason);
	release(&ctx);
	errno = EIO;
	return -1;
}
