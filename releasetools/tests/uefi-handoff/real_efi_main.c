/* SPDX-License-Identifier: BSD-2-Clause
 * Integration test ONLY. The production loader reads through libsa.
 */
#include <efi.h>
#include "minix_efi_boot.h"

static EFI_GUID loaded_guid = EFI_LOADED_IMAGE_PROTOCOL_GUID;
static EFI_GUID fs_guid = EFI_SIMPLE_FILE_SYSTEM_PROTOCOL_GUID;
static void *volatile reloc_anchor = &fs_guid;

static void
emit(unsigned char ch)
{
	__asm__ volatile ("outb %0, %w1" : : "a"(ch), "Nd"(0xe9));
}

static int
read_at(void *cookie, UINT64 off, void *buf, UINTN size)
{
	EFI_FILE_HANDLE f = cookie;
	UINTN actual = size;
	return EFI_ERROR(f->SetPosition(f, off)) ||
	    EFI_ERROR(f->Read(f, &actual, buf)) || actual != size;
}

static EFI_STATUS
open_image(void *cookie, const char *path, struct minix_image_reader *r)
{
	EFI_SIMPLE_FILE_SYSTEM_PROTOCOL *fs = cookie;
	EFI_FILE_HANDLE root, f;
	CHAR16 name[512];
	UINT64 size;
	UINTN i;
	EFI_STATUS status;

	for (i = 0; i < 511 && path[i]; i++)
		name[i] = path[i] == '/' ? '\\' : (unsigned char)path[i];
	if (path[i])
		return EFI_INVALID_PARAMETER;
	name[i] = 0;
	status = fs->OpenVolume(fs, &root);
	if (EFI_ERROR(status))
		return status;
	status = root->Open(root, &f, name, EFI_FILE_MODE_READ, 0);
	root->Close(root);
	if (EFI_ERROR(status))
		return status;
	status = f->SetPosition(f, ~(UINT64)0);
	if (!EFI_ERROR(status))
		status = f->GetPosition(f, &size);
	if (EFI_ERROR(status)) {
		f->Close(f);
		return status;
	}
	r->cookie = f;
	r->size = size;
	r->read = read_at;
	return EFI_SUCCESS;
}

static void
close_image(void *cookie, struct minix_image_reader *r)
{
	EFI_FILE_HANDLE f = r->cookie;
	(void)cookie;
	f->Close(f);
}

static void
progress(void *cookie, const char *path, UINTN index)
{
	(void)cookie;
	(void)path;
	emit(index == 0 ? 'K' : index == 13 ? 'J' : 'm');
}

EFI_STATUS EFIAPI
efi_main(EFI_HANDLE ih, EFI_SYSTEM_TABLE *st)
{
	EFI_BOOT_SERVICES *bs = st->BootServices;
	EFI_LOADED_IMAGE_PROTOCOL *li;
	EFI_SIMPLE_FILE_SYSTEM_PROTOCOL *fs;
	struct minix_boot_files files;
	EFI_STATUS status;
	const char hex[] = "0123456789abcdef";
	int shift;

	emit('E');
	if (reloc_anchor != &fs_guid)
		return EFI_LOAD_ERROR;
	status = bs->HandleProtocol(ih, &loaded_guid, (void **)&li);
	if (!EFI_ERROR(status))
		status = bs->HandleProtocol(li->DeviceHandle, &fs_guid, (void **)&fs);
	if (!EFI_ERROR(status)) {
		files = (struct minix_boot_files){fs, open_image, close_image, progress};
		status = minix_efi_boot(bs, ih, &files, "/MINIX/kernel",
		    "rootdevname=c0d0p0 cttyline=0 cttybaud=115200 console=tty01 novga=1");
	}
	emit('F');
	for (shift = 60; shift >= 0; shift -= 4)
		emit(hex[((UINT64)status >> shift) & 15]);
	__asm__ volatile ("outl %0, %w1" : : "a"(0x11U), "Nd"(0xf4));
	return status;
}
