/* SPDX-License-Identifier: BSD-2-Clause */
#include "minix_efi_boot.h"
#include "minix_efi_launch.h"

static const char *const names[] = {
	"mod01_ds", "mod02_rs", "mod03_pm", "mod04_sched",
	"mod05_vfs", "mod06_memory", "mod07_tty", "mod08_mib",
	"mod09_vm", "mod10_pfs", "mod11_mfs", "mod12_init"
};
#define NMODS (sizeof(names) / sizeof(names[0]))
#define PATH_BYTES 512
_Static_assert(NMODS <= MINIX_MB1_MAX_MODULES, "too many boot modules");

EFI_STATUS
minix_efi_boot(EFI_BOOT_SERVICES *bs, EFI_HANDLE ih,
    const struct minix_boot_files *files, const char *kernel, const char *args)
{
	struct minix_image_reader reader;
	struct minix_image kern, loaded[NMODS];
	struct minix_mb1_module mods[NMODS];
	char path[PATH_BYTES];
	UINTN i, n, prefix = 0, count = 0, j;
	EFI_STATUS status;

	if (!bs || !files || !files->open || !files->close || !kernel || !args)
		return EFI_INVALID_PARAMETER;
	for (n = 0; n < sizeof(path) && kernel[n] != 0; n++) {
		if (kernel[n] == '/' || kernel[n] == ':')
			prefix = n + 1;
		path[n] = kernel[n];
	}
	if (n == sizeof(path) || prefix == n || n == 0)
		return EFI_INVALID_PARAMETER;
	path[n] = 0;
	for (i = 0; i < NMODS; i++) {
		for (j = 0; names[i][j]; j++)
			;
		if (j >= sizeof(path) - prefix)
			return EFI_INVALID_PARAMETER;
	}
	if (files->progress)
		files->progress(files->cookie, path, 0);
	status = files->open(files->cookie, path, &reader);
	if (EFI_ERROR(status))
		return status;
	status = minix_efi_load_kernel(bs, &reader, &kern);
	files->close(files->cookie, &reader);
	if (EFI_ERROR(status))
		return status;

	for (i = 0; i < NMODS; i++) {
		for (j = 0; names[i][j]; j++)
			path[prefix + j] = names[i][j];
		path[prefix + j] = 0;
		if (files->progress)
			files->progress(files->cookie, path, i + 1);
		status = files->open(files->cookie, path, &reader);
		if (EFI_ERROR(status))
			goto out;
		status = minix_efi_load_module(bs, &reader, &loaded[i], &mods[i]);
		files->close(files->cookie, &reader);
		if (EFI_ERROR(status))
			goto out;
		count++;
	}
	if (files->progress)
		files->progress(files->cookie, "Multiboot", NMODS + 1);
	status = minix_efi_launch(bs, ih, kern.entry, args, mods, NMODS);
out:
	while (count != 0)
		minix_efi_free_image(bs, &loaded[--count]);
	minix_efi_free_image(bs, &kern);
	return status;
}
