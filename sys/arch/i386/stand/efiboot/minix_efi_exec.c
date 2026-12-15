/* SPDX-License-Identifier: BSD-2-Clause */
#include "efiboot.h"
#include "minix_efi_boot.h"

static int
read_at(void *cookie, UINT64 offset, void *buf, UINTN size)
{
	int fd = *(int *)cookie;
	if (lseek(fd, (off_t)offset, SEEK_SET) != (off_t)offset)
		return -1;
	return read(fd, buf, size) != (ssize_t)size;
}

static EFI_STATUS
open_image(void *cookie, const char *path, struct minix_image_reader *r)
{
	int *fd = cookie;
	struct stat st;
	*fd = open(path, 0);
	if (*fd == -1)
		return EFI_NOT_FOUND;
	if (fstat(*fd, &st) == -1 || st.st_size <= 0) {
		close(*fd);
		*fd = -1;
		return EFI_LOAD_ERROR;
	}
	r->cookie = fd;
	r->size = st.st_size;
	r->read = read_at;
	return EFI_SUCCESS;
}

static void
close_image(void *cookie, struct minix_image_reader *r)
{
	int *fd = cookie;
	(void)r;
	close(*fd);
	*fd = -1;
}

static void
progress(void *cookie, const char *path, UINTN index)
{
	(void)cookie;
	(void)index;
	printf("Loading %s\n", path);
}

int
minix_efi_exec(const char *file, const char *args)
{
	int fd = -1;
	struct minix_boot_files files = {&fd, open_image, close_image, progress};
	EFI_STATUS status = minix_efi_boot(BS, IH, &files, file, args);
	printf("MINIX EFI boot failed: 0x%jx\n", (uintmax_t)status);
	errno = EIO;
	return -1;
}
