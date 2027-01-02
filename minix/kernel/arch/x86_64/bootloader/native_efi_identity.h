#ifndef MINIX_AMD64_NATIVE_EFI_IDENTITY_H
#define MINIX_AMD64_NATIVE_EFI_IDENTITY_H
#include <stddef.h>
#include <stdint.h>
/* A bounded path supplied by firmware's Device Path Utilities protocol.
 * Return exact NUL-separated root selector and ahci parameter length,
 * including the final empty field; no output on refusal. */
int amd64_efi_sata_identity(const uint8_t *, size_t, char *, size_t);
#endif
